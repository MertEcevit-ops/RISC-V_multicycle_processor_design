# make test        all tests: Spike trace, riscv-tests, the SoC with its firmware
# make bitstream   Zybo Z7-20, needs Vivado          make program   loads it over USB
CROSS       ?= riscv64-zephyr-elf-
RISCV_TESTS ?= ../riscv-tests
VIVADO      ?= vivado
B           := build

CORE := rtl/core/cpu_pkg.sv $(filter-out rtl/core/cpu_pkg.sv,$(wildcard rtl/core/*.sv))
SOC  := $(CORE) $(wildcard rtl/soc/*.sv)
SIM  := verilator --binary -O3 -CFLAGS -O2 --assert --timing -Wno-fatal -j 0

.PHONY: test trace isa soc spi lint bitstream program console clean
test: lint trace isa spi soc

lint:
	verilator --lint-only -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY --top soc $(SOC)

$(B)/core/Vtb_core: $(CORE) tb/tb_core.sv
	@mkdir -p $(B)
	$(SIM) --top tb_core --Mdir $(B)/core $^ > $(B)/core.log
$(B)/soc/Vtb_soc: $(SOC) tb/tb_soc.sv
	@mkdir -p $(B)
	$(SIM) --top tb_soc --Mdir $(B)/soc $^ > $(B)/soc.log

trace: $(B)/core/Vtb_core
	$< +hex=tb/spike_trace.hex +trace=$(B)/trace.log +n=$$(wc -l < tb/spike_trace.log) | head -1
	cmp $(B)/trace.log tb/spike_trace.log && echo "trace: same as Spike"

isa: $(B)/core/Vtb_core
	tb/run_isa.sh $< $(RISCV_TESTS) $(CROSS)

$(B)/spi/Vtb_spi: rtl/soc/spi.sv tb/tb_spi.sv
	@mkdir -p $(B)
	$(SIM) --top tb_spi --Mdir $(B)/spi $^ > $(B)/spi.log
spi: $(B)/spi/Vtb_spi
	$<

soc: $(B)/soc/Vtb_soc $(B)/firmware.hex
	$< +hex=$(B)/firmware.hex

$(B)/firmware.hex: sw/crt0.S sw/main.c sw/soc.h sw/link.ld
	@mkdir -p $(B)
	$(CROSS)gcc -march=rv32i_zicsr_zifencei_zbb -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -nostdlib -nostartfiles \
	  -T sw/link.ld sw/crt0.S sw/main.c -o $(B)/firmware.elf
	$(CROSS)size $(B)/firmware.elf
	$(CROSS)objcopy -O verilog --verilog-data-width=4 --change-addresses=-0x80000000 $(B)/firmware.elf $@

bitstream: $(B)/firmware.hex
	cd $(B) && $(VIVADO) -mode batch -nojournal -log vivado.log -source ../fpga/build.tcl
program:
	openFPGALoader -b zybo_z7_20 $(B)/zybo_z7_20.bit

# the console of the running program over the USB cable
console:
	tools/zsoc.py

clean:
	rm -rf $(B)
