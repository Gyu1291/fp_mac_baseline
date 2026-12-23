SHELL := /bin/bash
XRT ?= /opt/xilinx/xrt
PLATFORM ?= /opt/xilinx/platforms/xilinx_u55c_gen3x16_xdma_3_202210_1/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm
RTL := $(wildcard rtl/*.sv rtl/*.svh rtl/ibex/*.sv rtl/ibex/prim/*.sv rtl/ibex/inc/*) fpga/files.tcl
DEVICE ?= 0
M ?= 2048
N ?= 2048
K ?= 1024
SEED ?= 2026
THREADS ?= 16
.DELETE_ON_ERROR:
.PHONY: all fw host test test-ibex test-ibex64 test-ibex128 test-host test-long synth package check estimate
all: test
fw:
	python3 fw/build_fw.py
test-ibex: test-ibex64 test-ibex128
test-ibex64:
	bash scripts/test_ibex.sh 64 2 3
test-ibex128:
	bash scripts/test_ibex.sh 128 2 3
host: build/run
build/run: host/run.cpp model/ieee.hpp
	mkdir -p build
	$(CXX) -std=c++17 -O2 -Wall -Wextra -fopenmp -I$(XRT)/include $< \
	  -L$(XRT)/lib -lxrt_coreutil -pthread -lquadmath -Wl,-rpath,$(XRT)/lib -o $@

test: test64 test128
.PHONY: test64 test128
test64: fw
	bash scripts/test_fma.sh 64
	bash scripts/test_array.sh 64 2 9 1 2
	bash scripts/test_array.sh 64 8 17 11 1
	bash scripts/test_array.sh 64 2 9 23 2 kernel
	bash scripts/test_ibex.sh 64 2 3
test128: fw
	bash scripts/test_fma.sh 128
	bash scripts/test_array.sh 128 2 5 17 2
	bash scripts/test_array.sh 128 5 9 11 1
	bash scripts/test_array.sh 128 2 5 13 2 kernel
	bash scripts/test_ibex.sh 128 2 3
test-long:
	bash scripts/test_array.sh 64 8 17 1024 1
	bash scripts/test_array.sh 128 5 9 1024 1
test-host: build/run
	VECTORS=host bash scripts/test_array.sh 64 8 17 19 2 kernel
	VECTORS=host bash scripts/test_array.sh 128 5 9 19 2 kernel
estimate:
	python3 scripts/estimate.py --m $(M) --n $(N) --k $(K)

synth: synth64 synth128
package: package64 package128
check: check64 check128
define TARGET
.PHONY: pe$(1) synth$(1) kernel$(1) package$(1) check$(1) hardware$(1) input$(1) bench$(1)
pe$(1):
	bash scripts/synth.sh $(1) fp_fma
synth$(1):
	bash scripts/synth.sh $(1) fp_mac_array
kernel$(1):
	bash scripts/synth.sh $(1) fp_mac_kernel
package$(1): build/hw$(1)/fp$(1)_mac_kernel.xo
build/hw$(1)/fp$(1)_mac_kernel.xo: $$(RTL) fpga/package.tcl scripts/target.py
	python3 scripts/target.py $(1)
	cd build/hw$(1) && vivado -mode batch -source ../../fpga/package.tcl -tclargs $(1) >package.log 2>&1 || { tail -n 25 build/hw$(1)/package.log; exit 1; }
	test -s $$@
check$(1): package$(1)
	mkdir -p build/check$(1)
	cd build/check$(1) && v++ --link --target hw --to_step system_link --platform "$$(abspath $$(PLATFORM))" \
	  --config ../hw$(1)/link.cfg --output check.xclbin ../hw$(1)/fp$(1)_mac_kernel.xo >check.log 2>&1 || { tail -n 25 build/check$(1)/check.log; exit 1; }
hardware$(1): build/hw$(1)/fp$(1)_mac_kernel.xclbin
build/hw$(1)/fp$(1)_mac_kernel.xclbin: build/hw$(1)/fp$(1)_mac_kernel.xo
	cd build/hw$(1) && v++ --link --target hw --platform "$$(abspath $$(PLATFORM))" \
	  --save-temps --report_level 1 --config link.cfg --temp_dir _x --log_dir logs \
	  --report_dir reports --output fp$(1)_mac_kernel.xclbin fp$(1)_mac_kernel.xo
input$(1):
	mkdir -p build
	python3 host/prepare.py build/input$(1).bin --format $(1) --m $$(M) --n $$(N) --k $$(K) --seed $$(SEED)
bench$(1): build/run input$(1)
	OMP_NUM_THREADS=$$(THREADS) build/run build/hw$(1)/fp$(1)_mac_kernel.xclbin build/input$(1).bin $$(DEVICE)
endef
$(foreach f,64 128,$(eval $(call TARGET,$(f))))

.PHONY: report
report:
	@python3 scripts/report.py
