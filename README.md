# Native FP64 and FP128 GEMM on the Alveo U55C

This is a standalone SystemVerilog baseline for comparing native floating-point MACs with the three-CU Ozaki Scheme II design. A build selects one precision. Both targets compute **C = A × B** using a fused multiply-add for each K step. There is no dependency on the Ozaki source tree.

## Design points

The resource budget is **6,582 DSP48E2s** across the three Ozaki kernels, including their conversion and reconstruction logic. The comparison uses a **175 MHz target** close to Ozaki's measured 174.5 MHz. Each native build requests three identical compute units (CUs), one per SLR.

| Target | MACs per CU | Tile per CU | MACs total | DSPs per MAC | DSPs across 3 arrays | Difference | Arithmetic peak at 175 MHz |
|---|---:|---:|---:|---:|---:|---:|---:|
| FP64 | 8 × 17 | 32 × 68 | 408 | 16 | 6,528 | −0.82% | 142.80 GFLOPS |
| FP128 | 5 × 9 | 20 × 36 | 135 | 49 | 6,615 | +0.50% | 47.25 GFLOPS |

Vivado 2022.2 out-of-context synthesis for one **full-size streaming array** on `xcu55c-fsvh2892-2L-e` produced the following results. This scope includes input and output staging. The AXI masters, platform shell and physical routing are outside this measurement.

| Array | DSP48E2 | LUTs including SRLs | Flip-flops | Setup slack at 5.714 ns |
|---|---:|---:|---:|---:|
| FP64 | 2,176 | 264,656 | 370,408 | +3.516 ns |
| FP128 | 2,205 | 201,920 | 267,906 | +3.276 ns |

The synthesis estimates exclude the platform clock tree and routed clock skew. The Vitis system_link check verifies the connectivity graph. Physical SLR assignments and the final kernel clock remain unverified.

The [verification summary](reports/verification.json) records the evidence for these two design points. Replicating the arrays scales the LUT count to approximately 794k for FP64 and 606k for FP128 before integration. Matching DSP usage leaves a substantial difference in logic area and routing demand.

Peak counts two floating-point operations per active MAC per cycle. With M = N = 2,048 and K = 1,024, edge padding, the busiest CU's tile count and the serialized output drain limit useful throughput to **at most 131.45 GFLOPS FP64 and 45.33 GFLOPS FP128** at the target clock. These upper bounds assume ideal memory service and omit pipeline fill, response waits and launch latency. Run `make estimate` to reproduce them. Actual clock rate and throughput require a routed xclbin and a board run.

## Numerical behavior

For every element, start with +0 and evaluate `acc = fma(A[i,k], B[k,j], acc)` in increasing K order. The multiplier keeps the complete 106-bit or 226-bit product until addition. Each FMA rounds once to binary64 or binary128 using round-to-nearest, ties-to-even. The datapath handles subnormals, signed zero, infinities and canonical quiet NaNs. It exports no exception flags.

The Ozaki implementation rounds the completed exact dot product once for supported inputs. Its output can differ from this sequential FMA baseline. Verification here uses `std::fma` and GNU `fmaq` in the same accumulation order as the RTL.

## Reproduce without a board

Use GNU Make, Python 3.9+, a C++17 compiler with libquadmath, and Vivado/Vitis 2022.2 on Linux. Source the tool environment so `vivado`, `xvlog`, `xelab`, `xsim` and `v++` are on PATH. The host runner uses OpenMP and XRT (default `/opt/xilinx/xrt`). Override `PLATFORM` with a U55C xpfm path or `XRT` with the XRT install directory as needed.

| Command | What it runs |
|---|---|
| `make -j2 test` | Both precisions, FMA edge/random vectors, stalled arrays and AXI memory models |
| `make test-long` | K = 1,024 on each production-size array, with input and output stalls |
| `make test-host` | Compile the XRT runner and check its packing against both full-size RTL kernels using padded dimensions |
| `make synth64`, `make synth128` | One production-size array per target, DSP count assertion and synthesis timing |
| `make pe64`, `make pe128` | Individual FMA synthesis |
| `make kernel64`, `make kernel128` | Optional out-of-context synthesis including one AXI wrapper |
| `make package` | Two independent RTL kernel packages under `build/hw64` and `build/hw128` |
| `make check` | Vitis system_link for each target, stopping before physical implementation |
| `make report` | Verify the local reports, HBM connections, packaged RTL and simulation logs after the steps above |

The FMA tests use Xilinx UNISIM DSP48E2 primitives. The larger array and AXI tests use a cycle-equivalent integer model for each DSP to reduce simulation time. The kernel tests insert AXI stalls, split reads at 4 KiB boundaries, test invalid K, replay multiple tiles and launch twice without resetting the device. The host test reads the original matrices for its oracle and compares every packed output beat, including padded lanes. See `build/fp_mac_array{64,128}/{util,timing}.rpt` for the full synthesis reports.

## Build and benchmark hardware

The default platform is `xilinx_u55c_gen3x16_xdma_3_202210_1`. Each hardware target runs a full Vitis link through bitstream generation. The following commands program the selected board only at the benchmark step.

```sh
make hardware64
make bench64 DEVICE=0 M=2048 N=2048 K=1024
make hardware128
make bench128 DEVICE=0 M=2048 N=2048 K=1024
```

The runner accepts a device index or PCIe BDF. The benchmark defaults to seed 2026 and uses the same random sign and significand sequence in [1, 2) magnitude as the Ozaki experiment. It partitions A by row tiles, prepares one B copy per active CU and keeps operands in HBM for the full run.

One warmup precedes five measured launches. Each sample spans dispatch of all active CUs, completion waits and status checks. **PCIe buffer transfers, input preparation, board programming and reference verification are outside the timer.** The final output is checked bit-for-bit against the CPU before reporting useful `2*M*N*K / median_seconds / 1e9` GFLOPS. Set `THREADS` to control CPU verification parallelism. Binary128 verification can take considerably longer than the benchmark.

The current host accepts positive dimensions up to 65,535 and checks the 256 MiB per-bank limit after padding. M and N can end in partial tiles. K is traversed in one kernel invocation. To reuse a prepared input, run `build/run path/to/kernel.xclbin build/input64.bin 0` with the matching precision.

## Implementation

- [fp_product.sv](rtl/fp_product.sv) splits 53-bit significands into four 14-bit limbs and 113-bit significands into seven 17-bit limbs. Equal-weight products accumulate along DSP48E2 cascades.
- [fp_fma.sv](rtl/fp_fma.sv) aligns the full product and C, sums signed magnitudes, normalizes and rounds. Standalone FMA latency is 25 cycles for FP64 and 28 for FP128. The feedback portion takes 16 cycles in both designs.
- [fp_mac_array.sv](rtl/fp_mac_array.sv) interleaves 16 independent output positions per PE in a 4 × 4 pattern. Each position returns to the same PE after 16 cycles. If an input is late, a complete idle round adds negative zero, preserving even the sign of a zero accumulator. There is no final partial-sum reduction.
- [fp_reader.sv](rtl/fp_reader.sv) walks HBM panels using up to eight ordered read bursts per port. A repeats across column tiles, B across row tiles. [fp_mac_kernel.sv](rtl/fp_mac_kernel.sv) provides AXI-Lite control, independent A/B reads and C writes. [target.py](scripts/target.py) produces fixed-width tops, XML descriptors and link configurations.

The CU bank triples for A, B and C are (0, 1, 2), (8, 9, 10) and (16, 17, 18). Each interface is 512 bits wide. A and B each pack four consecutive groups per K step, padded to a complete beat. A uses row groups and B uses column groups. The low lane comes first. C is ordered by tile row, tile column, slot, PE row, column word and lane. Each PE row is padded to a beat and `slot = 4 * row_group + col_group`. Addresses for A and B must be 64-byte aligned, and C must be 1 KiB aligned.

### Host interface

The XRT argument order is `matrix_a, matrix_b, matrix_c, tile_rows, tile_cols, k_count`. Tile counts are per CU. The three addresses are 64-bit values at offsets `0x10`, `0x1c` and `0x28`. The three scalar arguments occupy 32-bit registers at `0x34`, `0x3c` and `0x44`. Only values from 1 to 65,535 are valid. The control register at zero follows `ap_ctrl_hs`. Status at `0x48` reports A read, B read, C write and configuration errors in bits 0 through 3. The capability word at `0x4c` encodes ABI version 1, precision, PE rows and PE columns in descending byte order.

The input file contains the four ASCII bytes `FMA1`, then little-endian 32-bit unsigned values for precision, M, N and K. A and B follow in row-major order as little-endian IEEE bit patterns. The runner packs the HBM layouts and checks the kernel geometry before dispatch. `build/run --vectors input.bin` writes the packed operands and CPU reference as `a.hex`, `b.hex` and `c.hex` in the current directory for simulation.
