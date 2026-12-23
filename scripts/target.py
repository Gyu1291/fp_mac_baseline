#!/usr/bin/env python3
"""Generate a fixed-width kernel top, XML descriptor and U55C connectivity."""
from pathlib import Path
import argparse
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("bits", type=int, choices=(64, 128))
bits = parser.parse_args().bits
top = f"fp{bits}_mac_kernel"
out = root / "build" / f"hw{bits}"
out.mkdir(parents=True, exist_ok=True)
source = (root / "rtl/fp_mac_kernel.sv").read_text()
ports = source.splitlines()[2:source.splitlines().index(");")]
ports = [p.replace(" logic ", " wire ") for p in ports]
names = [p.rstrip(",").split()[-1] for p in ports]
connections = ",\n".join(f"    .{name}({name})" for name in names)
(out / f"{top}.v").write_text(
    "\n".join(["`timescale 1ns/1ps", f"module {top}(", *ports, ");",
               f" fp_mac_kernel #(.F({bits})) impl(", connections, " );", "endmodule", ""]))
args = [("matrix_a", 16, "m_axi_gmem"), ("matrix_b", 28, "m_axi_gmem_b"),
        ("matrix_c", 40, "m_axi_out"), ("tile_rows", 52, ""),
        ("tile_cols", 60, ""), ("k_count", 68, "")]
xml = ET.Element("root", versionMajor="1", versionMinor="6")
kernel = ET.SubElement(xml, "kernel", name=top, language="ip_c",
    vlnv=f"baseline.org:rtl:{top}:1.0", attributes="", preferredWorkGroupSizeMultiple="0",
    workGroupSize="1", interrupt="false", hwControlProtocol="ap_ctrl_hs")
p = ET.SubElement(kernel, "ports")
for name in [arg[2] for arg in args if arg[2]] + ["s_axi_control"]:
    master = name.startswith("m_")
    ET.SubElement(p, "port", name=name, mode="master" if master else "slave",
        range="0xFFFFFFFFFFFFFFFF" if master else "0x1000", dataWidth="512" if master else "32",
        portType="addressable", base="0x0")
a = ET.SubElement(kernel, "args")
registers = ["CTRL 0 32 -"]
for i, (name, addr, port) in enumerate(args):
    size = 8 if port else 4
    ET.SubElement(a, "arg", name=name, addressQualifier="1" if port else "0", id=str(i),
        port=port or "s_axi_control", size=hex(size), offset=hex(addr), hostOffset="0x0",
        hostSize=hex(size), type="uint64_t*" if port else "uint32_t")
    registers.append(f"{name} {addr} {size*8} {port or '-'}")
registers.extend(["status 72 32 -", "capabilities 76 32 -"])
(out / "registers.txt").write_text("\n".join(registers) + "\n")
ET.ElementTree(xml).write(out / "kernel.xml", encoding="UTF-8", xml_declaration=True)
cus = [f"{top}_{i}" for i in range(1, 4)]
cfg = ["kernel_frequency=200", "[connectivity]", f"nk={top}:3:" + ".".join(cus)]
for i, cu in enumerate(cus):
    cfg.append(f"slr={cu}:SLR{i}")
    for j, (name, _, _) in enumerate(args[:3]):
        cfg.append(f"sp={cu}.{name}:HBM[{8*i+j}]")
cfg += ["[vivado]", "param=general.maxThreads=16", "synth.jobs=8", "impl.jobs=1",
        "prop=run.impl_1.strategy=Performance_ExplorePostRoutePhysOpt"]
(out / "link.cfg").write_text("\n".join(cfg) + "\n")
