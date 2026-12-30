# make test   all tests: Spike trace and riscv-tests
CROSS       ?= riscv64-zephyr-elf-
RISCV_TESTS ?= ../riscv-tests
B           := build

CORE := rtl/core/cpu_pkg.sv $(filter-out rtl/core/cpu_pkg.sv,$(wildcard rtl/core/*.sv))
SIM  := verilator --binary -O3 -CFLAGS -O2 --assert --timing -Wno-fatal -j 0

.PHONY: test trace isa lint clean
test: lint trace isa

lint:
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY --top core $(CORE)

$(B)/core/Vtb_core: $(CORE) tb/tb_core.sv
	@mkdir -p $(B)
	$(SIM) --top tb_core --Mdir $(B)/core $^ > $(B)/core.log

trace: $(B)/core/Vtb_core
	$< +hex=tb/spike_trace.hex +trace=$(B)/trace.log +n=$$(wc -l < tb/spike_trace.log) | head -1
	cmp $(B)/trace.log tb/spike_trace.log && echo "trace: same as Spike"

isa: $(B)/core/Vtb_core
	tb/run_isa.sh $< $(RISCV_TESTS) $(CROSS)

clean:
	rm -rf $(B)
