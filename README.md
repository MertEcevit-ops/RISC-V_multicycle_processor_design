# RISC-V multicycle processor and SoC

A small RV32I processor in SystemVerilog with timer, GPIO, UART, PWM and SPI.

- **Core** (`rtl/core`): RV32I, Zicsr, Zifencei, Zbb, machine mode with exceptions and three interrupts. Three clocks per
  instruction, four per load: `FETCH`, `DECODE`, `EXECUTE`, `MEMORY`. Misaligned loads and stores trap.
- **SoC** (`rtl/soc`): 64 KB block RAM and the peripherals below on a bus that always answers after one clock.
- **Firmware** (`sw`): a self test and a demo in C.

| address | unit | registers |
|---|---|---|
| `0x0200_0000` | timer (CLINT layout) | `MSIP`, `MTIMECMP` at 0x4000, `MTIME` at 0xBFF8 |
| `0x1000_0000` | GPIO | `OUT`, `IN`, `EDGE`, `IRQ_ENABLE` |
| `0x1000_1000` | UART, 16 byte buffers | `DATA`, `STATUS`, `DIVIDER`, `IRQ_ENABLE` |
| `0x1000_2000` | PWM, 6 channels | `PERIOD`, `DUTY0..5` |
| `0x1000_3000` | SPI master, 4 modes | `DATA`, `STATUS`, `CONFIG`, `SELECT` |
| `0x8000_0000` | RAM | |

The bits are described at the top of each file and in `sw/soc.h`. Peripheral registers take whole words only.

## Tests

```
make test RISCV_TESTS=path/to/riscv-tests
```

needs Verilator, a RISC-V GCC (`CROSS=` sets the prefix) and [riscv-tests](https://github.com/riscv-software-src/riscv-tests).

| test | what it checks |
|---|---|
| `trace` | 1939 instructions, compared line by line with a log of the Spike simulator |
| `isa` | 68 programs of riscv-tests: rv32ui, rv32uzbb, rv32mi. `tb/run_isa.sh` lists the ones left out and why |
| `spi` | 2000 random transfers in all four modes |
| `soc` | the real firmware: UART in both directions, SPI, button interrupt, switch, PWM, timer |
