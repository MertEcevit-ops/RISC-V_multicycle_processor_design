#!/usr/bin/env bash
# Runs the official riscv-tests on the core.   tb/run_isa.sh SIMULATOR RISCV_TESTS_DIR [RISC-V tool prefix]
set -uo pipefail
sim=$1 rt=$2 cross=${3:-riscv64-zephyr-elf-}; out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
# left out: ma_data and lh..sw-misaligned expect misaligned accesses in hardware, here they trap, as the standard allows;
# the others need what this core does not have: user mode, PMP, debug triggers, vectored interrupts;
# rv32ud/move is for 64 bit processors
skip=' move ma_data breakpoint illegal mcsr pmpaddr lh-misaligned lw-misaligned sh-misaligned sw-misaligned '
one() {
  t=$1; n=$(basename "$(dirname "$t")")-$(basename "$t" .S)
  "${cross}gcc" -march=rv32imafdc_zicsr_zifencei_zba_zbb_zbs -mabi=ilp32 -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles \
    -I"$rt/env/p" -I"$rt/isa/macros/scalar" -T"$rt/env/p/link.ld" "$t" -o "$out/$n.elf" 2>"$out/$n.err" || { echo "$n BUILD $(head -1 "$out/$n.err")"; return; }
  "${cross}objcopy" -O verilog --verilog-data-width=4 --change-addresses=-0x80000000 "$out/$n.elf" "$out/$n.hex"
  echo "$n $("$sim" +hex="$out/$n.hex" +tohost="$("${cross}nm" "$out/$n.elf" | awk '$3=="tohost"{print $1}')" | grep -aE 'PASS|FAIL' | head -1)"
}
export -f one; export rt cross out sim
for d in rv32ui rv32um rv32ua rv32uf rv32ud rv32uc rv32uzba rv32uzbb rv32uzbs rv32mi; do for t in "$rt/isa/$d"/*.S; do [[ $skip == *" $(basename "$t" .S) "* ]] || echo "$t"; done; done |
  xargs -P "$(nproc)" -I{} bash -c 'one {}' | sort > "$out/result"
cat "$out/result"; echo "$(grep -c PASS "$out/result") of $(wc -l < "$out/result") passed"
! grep -qv PASS "$out/result"
