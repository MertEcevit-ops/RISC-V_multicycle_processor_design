#!/usr/bin/env bash
# Random programs on the core and on Spike: every instruction, its address and its result have to be the same.
#   tb/run_random.sh SIMULATOR SPIKE [programs] [first seed] [RISC-V tool prefix]
# Spike goes round its last loop for a while, so its log is longer. Every third program runs with external interrupts at random moments; the trap handler is taken out of both logs then.
set -uo pipefail
sim=$1 spike=$2 n=${3:-100} first=${4:-1} cross=${5:-riscv64-zephyr-elf-}; out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
isa=rv32imafdc_zicsr_zifencei_zba_zbb_zbs
one() {
  s=$1; f=$out/$s; opt=; plus=; (( s % 3 == 0 )) && { opt=--irq; plus=+irq=$s; }
  python3 -I tb/random_program.py "$s" $opt > "$f.S"
  "${cross}gcc" -march=$isa -mabi=ilp32 -nostdlib -nostartfiles -T tb/random.ld -Wl,--no-relax -Wl,--no-warn-rwx-segments "$f.S" -o "$f.elf" 2> "$f.err" || { echo "$s BUILD $(head -1 "$f.err")"; return; }
  "${cross}objcopy" -O verilog --verilog-data-width=4 --change-addresses=-0x80000000 "$f.elf" "$f.hex"
  eval "$("${cross}nm" "$f.elf" | awk '$3=="tohost"||$3=="handler"||$3=="handler_end"{print $3"="$1}')"
  timeout 20 "$spike" --isa=$isa --priv=m -m0x80000000:0x40000 -l --log-commits --log="$f.spike" "$f.elf" > /dev/null 2>&1
  "$sim" +hex="$f.hex" +tohost="$tohost" +trace="$f.trace" +n=1000000 $plus > "$f.out"
  # Spike: "core 0: 3 0xPC (0xINSTR) x5 0x... mem ..."; only writes to x and f registers are compared
  awk -v from="0x$handler" -v to="0x$handler_end" -v cut="$opt" '
    FNR == 1 { file++ }
    file == 1 { if ($3 != 3 || $4 < "0x80000000") next; pc = $4; line = $4 " " $5; start = 6 }
    file == 2 { pc = $1; line = $1 " " $2; start = 3 }
    cut != "" && pc >= from && pc < to { next }
    { for (i = start; i < NF; i++) if ($i ~ /^[xf][0-9]+$/) line = line " " $i " " $(i+1)
      if (file == 1) a[++m] = line
      else if (a[++k] != line) { printf "DIFFERENT at %d: core %s | Spike %s\n", k, line, a[k]; bad = 1; exit } }
    END { if (!bad) { if (k < 100) print "SHORT", k, m; else print "same", k } }' "$f.spike" "$f.trace" > "$f.res"
  echo "$s $(cat "$f.res") $(grep -aoE 'PASS.*|FAIL.*' "$f.out") $plus"
}
export -f one; export sim spike cross out isa
seq "$first" $((first + n - 1)) | xargs -P "${JOBS:-$(nproc)}" -I{} bash -c 'one {}' | sort -n > "$out/result"
grep -vE '^[0-9]+ same .*PASS' "$out/result" | head -20
echo "$(grep -cE '^[0-9]+ same .*PASS' "$out/result") of $n programs same as Spike, $(awk '/same/{s+=$3} END{print s}' "$out/result") instructions"
! grep -qvE '^[0-9]+ same .*PASS' "$out/result"
