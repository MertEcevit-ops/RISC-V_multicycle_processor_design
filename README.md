# RISC-V multicycle processor and SoC

A small RV32I processor in SystemVerilog with timer, GPIO, UART, PWM and SPI, for the Digilent Zybo Z7-20.

- **Core** (`rtl/core`): RV32I, Zicsr, Zifencei, Zbb, machine mode with exceptions and three interrupts. Three clocks per
  instruction, four per load: `FETCH`, `DECODE`, `EXECUTE`, `MEMORY`. Misaligned loads and stores trap.
- **SoC** (`rtl/soc`): 128 KB block RAM and the peripherals below on a bus that always answers after one clock.
- **JTAG bridge**: loads programs and shows the console over the USB cable of the board, no serial adapter needed.
- **Firmware** (`sw`): a self test and a demo in C.
- **Zephyr** (`zephyr`): SoC, board, UART and GPIO driver as an out-of-tree module, a hello world and a shell. Both run on the board.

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
| `soc` | the real firmware, loaded over JTAG: UART in both directions, SPI, button interrupt, switch, PWM, timer |

## Zybo Z7-20

```
make bitstream      # Vivado, about 2 minutes
make program        # openFPGALoader, over the USB cable
```

Built with Vivado 2025.2: 100 MHz with 0.45 ns to spare, 2803 LUTs, 1343 flip-flops, 32 block RAMs. The configuration is lost at power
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
make shell          # the same with the Zephyr shell: led 1 on, inputs, kernel uptime, ... (Ctrl+] ends it)
```

```
*** Booting Zephyr OS build v4.4.0 ***
Hello World from Zephyr! (zybo_rv32, own RV32I core)
running for 1 s, uptime 1008 ms
```

`tools/zsoc.py FILE.bin` loads any other program for address 0x8000_0000. Zbb is switched off for Zephyr: with it the SDK links a library
that uses the divide instruction, which this core does not have.
