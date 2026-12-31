# RISC-V multicycle processor and SoC

An RV32IMAFDCB processor in SystemVerilog with timer, GPIO, UART, PWM and SPI, for the Digilent Zybo Z7-20.

- **Core** (`rtl/core`): RV32I with M, A, F, D, C and B (Zba, Zbb, Zbs), Zicsr, Zifencei, machine mode with exceptions and three
  interrupts. Misaligned loads and stores trap.
- **SoC** (`rtl/soc`): 128 KB block RAM and the peripherals below on a bus that always answers after one clock.
- **JTAG bridge**: loads programs and shows the console over the USB cable of the board, no serial adapter needed.
- **Firmware** (`sw`): a self test and a demo in C.
- **Zephyr** (`zephyr`): SoC, board, UART and GPIO driver as an out-of-tree module, a hello world and a shell. Both run on the board.

| instruction | clocks |
|---|---|
| simple instructions, stores | 2 |
| `lw`, `flw` / `fld` | 3 / 4 |
| jump, taken branch | 4 |
| multiplication / division | 5 / 36 |
| atomic operation | 5 |
| FP addition / multiplication, fused | about 16 / 21 |
| FP division, square root: single / double | about 39 / 67 |

A fetch unit reads ahead whenever the bus is free and expands the 16 bit instructions. One FPU serves both formats: singles are widened,
the result is rounded once. Subnormal operands work too and take up to 52 clocks more.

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
| `trace` | two programs, 6239 instructions, compared line by line with logs of the Spike simulator |
| `isa` | 118 programs of riscv-tests: rv32ui, um, ua, uf, ud, uc, uzba, uzbb, uzbs, mi. `tb/run_isa.sh` lists the ones left out and why |
| `spi` | 2000 random transfers in all four modes |
| `soc` | the real firmware, loaded over JTAG: UART in both directions, SPI, button interrupt, switch, PWM, timer |

With a build of [Spike](https://github.com/riscv-software-src/riscv-isa-sim) there are two more:

```
make random SPIKE=path/to/spike N=1000              # random programs, every instruction compared with Spike
make fpu SPIKE_SRC=path/to/riscv-isa-sim N=3000000  # random operations on the FPU alone, compared with SoftFloat
```

Every third random program is interrupted at random moments. The last full run was 1500 programs with 7.6 million instructions and 42 million
FPU operations in all rounding modes, results and flags, without a difference.

## Zybo Z7-20

```
make bitstream      # Vivado, about 4 minutes
make program        # openFPGALoader, over the USB cable
```

Built with Vivado 2025.2: 100 MHz with 0.14 ns to spare, 7805 LUTs, 3289 flip-flops, 13 DSP blocks, 32 block RAMs. The configuration is lost at power
off; put jumper JP5 on JTAG so that nothing else is booted.

LED 0 blinks about once per second, switches 1 to 3 light LEDs 1 to 3, both RGB LEDs fade, button 3 is the reset. The USB serial port of the
board is wired to the ARM side of the chip, so the UART pins (115200 baud) need a 3.3 V USB serial adapter on Pmod JE: JE2 to its RXD,
JE3 to its TXD, and ground. SPI is on Pmod JC in the usual order CS, MOSI, MISO, SCK.

## Zephyr

In a Zephyr environment (tested with 4.4), OpenOCD in the `PATH`:

```
make zephyr         # builds zephyr/app and zephyr/shell
make zephyr-sim     # boots it in the simulation
make program        # the FPGA, once after power on
make run            # loads the hello world over USB in less than a second and shows its output
make shell          # the same with the Zephyr shell: led 1 on, inputs, pi, kernel uptime, ... (Ctrl+] ends it)
```

```
*** Booting Zephyr OS build v4.4.0 ***
Hello World from Zephyr! (zybo_rv32, own RV32IMAFDCB core)
running for 1 s, uptime 1008 ms
```

`tools/zsoc.py FILE.bin` loads any other program for address 0x8000_0000.
