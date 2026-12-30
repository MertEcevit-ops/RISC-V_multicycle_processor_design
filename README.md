# RISC-V multicycle processor

A small RV32I processor in SystemVerilog.

- **Core** (`rtl/core`): RV32I, Zicsr, Zifencei, Zbb, machine mode with exceptions and three interrupts. Three clocks per
  instruction, four per load: `FETCH`, `DECODE`, `EXECUTE`, `MEMORY`. Misaligned loads and stores trap.

## Tests

```
make test RISCV_TESTS=path/to/riscv-tests
```

needs Verilator, a RISC-V GCC (`CROSS=` sets the prefix) and [riscv-tests](https://github.com/riscv-software-src/riscv-tests).

| test | what it checks |
|---|---|
| `trace` | 1939 instructions, compared line by line with a log of the Spike simulator |
| `isa` | 68 programs of riscv-tests: rv32ui, rv32uzbb, rv32mi. `tb/run_isa.sh` lists the ones left out and why |
