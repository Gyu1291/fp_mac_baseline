#!/usr/bin/env python3
"""Compile and statically link RV32IM C firmware for the embedded Ibex CPU.

Uses clang (--target=riscv32 -march=rv32im) + a self-contained ELF32-RISC-V
relocator/linker so firmware builds require no external GNU RISC-V toolchain.
Generates .bin, .hex (32-bit words), and optional SystemVerilog BRAM init .svh.
"""
import argparse
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[1]

SHT_SYMTAB = 2
SHT_RELA   = 4
SHT_NOBITS = 8
SHF_ALLOC  = 0x2

R_RISCV_NONE         = 0
R_RISCV_32           = 1
R_RISCV_BRANCH       = 16
R_RISCV_JAL          = 17
R_RISCV_CALL         = 18
R_RISCV_CALL_PLT     = 19
R_RISCV_PCREL_HI20   = 23
R_RISCV_PCREL_LO12_I = 24
R_RISCV_PCREL_LO12_S = 25
R_RISCV_HI20         = 26
R_RISCV_LO12_I       = 27
R_RISCV_LO12_S       = 28
R_RISCV_ADD32        = 35
R_RISCV_SUB32        = 39
R_RISCV_ALIGN        = 43
R_RISCV_RELAX        = 51


def align_up(val: int, align: int) -> int:
    return val if align <= 1 else (val + align - 1) & ~(align - 1)


def split_hi_lo(val: int):
    lo = (val + 0x800) & 0xFFFFFFFF
    hi20 = (lo >> 12) & 0xFFFFF
    lo12 = val - ((hi20 if hi20 < 0x80000 else hi20 - 0x100000) << 12)
    return hi20, lo12 & 0xFFF


def patch_u_type(insn: int, hi20: int) -> int:
    return (insn & 0xFFF) | ((hi20 & 0xFFFFF) << 12)


def patch_i_type(insn: int, lo12: int) -> int:
    return (insn & 0xFFFFF) | ((lo12 & 0xFFF) << 20)


def patch_s_type(insn: int, lo12: int) -> int:
    return (insn & 0x01FFF07F) | (((lo12 >> 5) & 0x7F) << 25) | ((lo12 & 0x1F) << 7)


def patch_j_type(insn: int, offset: int) -> int:
    if offset < -(1 << 20) or offset >= (1 << 20) or (offset & 1):
        raise ValueError(f"JAL offset out of range: {offset}")
    enc = (((offset >> 20) & 1) << 31) | (((offset >> 1) & 0x3FF) << 21) | \
          (((offset >> 11) & 1) << 20) | (((offset >> 12) & 0xFF) << 12)
    return (insn & 0xFFF) | enc


def patch_b_type(insn: int, offset: int) -> int:
    if offset < -(1 << 12) or offset >= (1 << 12) or (offset & 1):
        raise ValueError(f"BRANCH offset out of range: {offset}")
    enc = (((offset >> 12) & 1) << 31) | (((offset >> 5) & 0x3F) << 25) | \
          (((offset >> 1) & 0xF) << 8) | (((offset >> 11) & 1) << 7)
    return (insn & 0x01FFF07F) | enc


def link_elf32_riscv(obj_path: Path, max_bytes: int = 16384) -> bytes:
    data = obj_path.read_bytes()
    if data[:4] != b"\x7fELF" or data[4] != 1 or data[5] != 1:
        raise ValueError("Expected little-endian ELF32 object")
    e_shoff, = struct.unpack_from("<I", data, 32)
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 46)

    sections = []
    for idx in range(e_shnum):
        fields = struct.unpack_from("<IIIIIIIIII", data, e_shoff + idx * e_shentsize)
        sections.append(dict(
            idx=idx, name_off=fields[0], sh_type=fields[1], flags=fields[2],
            addr=fields[3], offset=fields[4], size=fields[5], link=fields[6],
            info=fields[7], align=fields[8], entsize=fields[9],
        ))

    shstr = sections[e_shstrndx]
    shstr_bytes = data[shstr["offset"]:shstr["offset"] + shstr["size"]]
    for s in sections:
        end = shstr_bytes.index(b"\x00", s["name_off"])
        s["name"] = shstr_bytes[s["name_off"]:end].decode("ascii")

    symtab_sec = next(s for s in sections if s["sh_type"] == SHT_SYMTAB)
    strtab_sec = sections[symtab_sec["link"]]
    strtab = data[strtab_sec["offset"]:strtab_sec["offset"] + strtab_sec["size"]]
    symbols = []
    for i in range(symtab_sec["size"] // symtab_sec["entsize"]):
        st_name, st_value, st_size, st_info, _, st_shndx = struct.unpack_from(
            "<IIIBBH", data, symtab_sec["offset"] + i * symtab_sec["entsize"]
        )
        end = strtab.index(b"\x00", st_name)
        symbols.append(dict(
            name=strtab[st_name:end].decode("ascii"),
            value=st_value, size=st_size, info=st_info, shndx=st_shndx,
        ))

    alloc_secs = [s for s in sections if (s["flags"] & SHF_ALLOC) and s["size"] > 0]
    def order_key(s):
        n = s["name"]
        if n == ".text.vectors": return (0, n)
        if n == ".text.start":   return (1, n)
        if n.startswith(".text"): return (2, n)
        if n.startswith((".rodata", ".srodata")): return (3, n)
        if n.startswith((".data", ".sdata")): return (4, n)
        if n.startswith((".bss", ".sbss")): return (5, n)
        return (6, n)

    alloc_secs.sort(key=order_key)
    sec_vaddr = {}
    cur = 0
    for s in alloc_secs:
        if s["name"] == ".text.vectors":
            cur = 0
        elif s["name"] == ".text.start":
            if cur > 0x80:
                raise ValueError(f".text.vectors exceeds 0x80 bytes ({cur})")
            cur = 0x80
        else:
            cur = align_up(cur, max(4, s["align"]))
        sec_vaddr[s["idx"]] = cur
        cur += s["size"]

    total_size = align_up(cur, 4)
    if total_size > max_bytes:
        raise ValueError(f"Firmware image ({total_size} B) exceeds SRAM limit ({max_bytes} B)")

    img = bytearray(total_size)
    for off in range(0, min(0x80, total_size), 4):
        struct.pack_into("<I", img, off, 0x00000013)

    for s in alloc_secs:
        v = sec_vaddr[s["idx"]]
        if s["sh_type"] != SHT_NOBITS:
            img[v:v + s["size"]] = data[s["offset"]:s["offset"] + s["size"]]

    sym_addr = []
    for sym in symbols:
        if sym["shndx"] in sec_vaddr:
            sym_addr.append(sec_vaddr[sym["shndx"]] + sym["value"])
        elif sym["shndx"] == 0 and sym["name"]:
            sym_addr.append(None)
        else:
            sym_addr.append(sym["value"])

    pcrel_hi_map = {}
    rela_secs = [s for s in sections if s["sh_type"] == SHT_RELA and s["info"] in sec_vaddr]
    for rsec in rela_secs:
        base = sec_vaddr[rsec["info"]]
        for i in range(rsec["size"] // rsec["entsize"]):
            r_offset, r_info, r_addend = struct.unpack_from("<IIi", data, rsec["offset"] + i * 12)
            if (r_info & 0xFF) == R_RISCV_PCREL_HI20:
                target = sym_addr[r_info >> 8]
                if target is None:
                    raise ValueError(f"Undefined symbol: {symbols[r_info >> 8]['name']}")
                pc = base + r_offset
                pcrel_hi_map[pc] = (target + r_addend) - pc

    for rsec in rela_secs:
        base = sec_vaddr[rsec["info"]]
        for i in range(rsec["size"] // rsec["entsize"]):
            r_offset, r_info, r_addend = struct.unpack_from("<IIi", data, rsec["offset"] + i * 12)
            rtype = r_info & 0xFF
            sym_idx = r_info >> 8
            if rtype in (R_RISCV_NONE, R_RISCV_RELAX, R_RISCV_ALIGN):
                continue
            pc = base + r_offset
            target = sym_addr[sym_idx]
            if target is None:
                raise ValueError(f"Undefined symbol in relocation: {symbols[sym_idx]['name']}")
            S_A = target + r_addend
            insn, = struct.unpack_from("<I", img, pc)
            if rtype == R_RISCV_32:
                struct.pack_into("<I", img, pc, S_A & 0xFFFFFFFF)
            elif rtype == R_RISCV_JAL:
                struct.pack_into("<I", img, pc, patch_j_type(insn, S_A - pc))
            elif rtype == R_RISCV_BRANCH:
                struct.pack_into("<I", img, pc, patch_b_type(insn, S_A - pc))
            elif rtype in (R_RISCV_CALL, R_RISCV_CALL_PLT):
                hi20, lo12 = split_hi_lo(S_A - pc)
                insn2, = struct.unpack_from("<I", img, pc + 4)
                struct.pack_into("<I", img, pc, patch_u_type(insn, hi20))
                struct.pack_into("<I", img, pc + 4, patch_i_type(insn2, lo12))
            elif rtype == R_RISCV_HI20:
                hi20, _ = split_hi_lo(S_A)
                struct.pack_into("<I", img, pc, patch_u_type(insn, hi20))
            elif rtype == R_RISCV_LO12_I:
                _, lo12 = split_hi_lo(S_A)
                struct.pack_into("<I", img, pc, patch_i_type(insn, lo12))
            elif rtype == R_RISCV_LO12_S:
                _, lo12 = split_hi_lo(S_A)
                struct.pack_into("<I", img, pc, patch_s_type(insn, lo12))
            elif rtype == R_RISCV_PCREL_HI20:
                hi20, _ = split_hi_lo(S_A - pc)
                struct.pack_into("<I", img, pc, patch_u_type(insn, hi20))
            elif rtype == R_RISCV_PCREL_LO12_I:
                _, lo12 = split_hi_lo(pcrel_hi_map[target])
                struct.pack_into("<I", img, pc, patch_i_type(insn, lo12))
            elif rtype == R_RISCV_PCREL_LO12_S:
                _, lo12 = split_hi_lo(pcrel_hi_map[target])
                struct.pack_into("<I", img, pc, patch_s_type(insn, lo12))
            elif rtype == R_RISCV_ADD32:
                struct.pack_into("<I", img, pc, (insn + S_A) & 0xFFFFFFFF)
            elif rtype == R_RISCV_SUB32:
                struct.pack_into("<I", img, pc, (insn - S_A) & 0xFFFFFFFF)
            else:
                raise ValueError(f"Unsupported RISC-V relocation type {rtype} at 0x{pc:x}")

    return bytes(img)


def build_firmware(src: Path, out_dir: Path, svh_out: Path | None = None, sram_words: int = 4096):
    out_dir.mkdir(parents=True, exist_ok=True)
    stem = src.stem
    obj = out_dir / f"{stem}.o"
    subprocess.run([
        "clang", "--target=riscv32", "-march=rv32i", "-mabi=ilp32", "-O2",
        "-ffreestanding", "-fno-builtin", "-fno-pic", "-mno-relax",
        "-Wall", "-Wextra", "-I", str(src.parent), "-c", str(src), "-o", str(obj),
    ], check=True)
    image = link_elf32_riscv(obj, max_bytes=sram_words * 4)
    words = [struct.unpack_from("<I", image, i)[0] for i in range(0, len(image), 4)]
    (out_dir / f"{stem}.bin").write_bytes(image)
    (out_dir / f"{stem}.hex").write_text("\n".join(f"{w:08x}" for w in words) + "\n")
    if svh_out is not None:
        lines = [
            f"// Auto-generated by fw/build_fw.py from {src.name} ({len(image)} bytes, {len(words)} words).",
            "// Do not edit manually.",
        ] + [f"mem[{i}] = 32'h{w:08x};" for i, w in enumerate(words)]
        svh_out.write_text("\n".join(lines) + "\n")
    print(f"Built {src.name}: {len(image)} bytes ({len(words)} words) -> {out_dir / (stem + '.hex')}")
    if svh_out is not None:
        print(f"Updated BRAM init -> {svh_out}")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out-dir", type=Path, default=ROOT / "build/fw")
    p.add_argument("--sram-words", type=int, default=4096)
    p.add_argument("--src", type=Path)
    p.add_argument("--svh", type=Path)
    args = p.parse_args()
    if args.src:
        build_firmware(args.src.resolve(), args.out_dir.resolve(), args.svh, args.sram_words)
    else:
        build_firmware(ROOT / "fw/kernel_fw.c", args.out_dir.resolve(),
                       ROOT / "rtl/fp_ibex_fw_init.svh", args.sram_words)
        build_firmware(ROOT / "fw/custom_demo_fw.c", args.out_dir.resolve(),
                       None, args.sram_words)


if __name__ == "__main__":
    main()
