#!/usr/bin/env python3
"""Writes a random RV32IMAFDC_Zba_Zbb_Zbs program in assembler, for the comparison with Spike.
random_program.py SEED [--irq]      --irq: nothing that an interrupt may change: LR/SC, mstatus, mscratch"""
import random, sys
r = random.Random(int(sys.argv[1])); irq = "--irq" in sys.argv
# x1 link, x2 and x3 point into the data, x4 loop counter, x31 belongs to the trap handler
X = [f"x{i}" for i in range(5, 31)]; NEAR = [f"x{i}" for i in range(8, 16)]
F = [f"f{i}" for i in range(32)]
SYSTEM = [] if irq else ["mstatus", "mscratch"]
RM = ["rne", "rtz", "rdn", "rup", "rmm", "dyn"]
def x(): return r.choice(NEAR if r.random() < .5 else X + ["x0"])
def f(): return r.choice(F[8:16] if r.random() < .5 else F)
def imm(): return r.choice([0, 1, -1, 2047, -2048, r.randint(-2048, 2047), r.randint(-32, 31)])
out = []; label = 0
def e(s): out.append("    " + s)

def integer():
    k = r.random()
    if k < .35: e(f"{r.choice('add sub sll slt sltu xor srl sra or and'.split())} {x()}, {x()}, {x()}")
    elif k < .55: e(f"{r.choice('addi slti sltiu xori ori andi'.split())} {x()}, {x()}, {imm()}")
    elif k < .65: e(f"{r.choice('slli srli srai rori bclri bexti binvi bseti'.split())} {x()}, {x()}, {r.randrange(32)}")
    elif k < .72: e(f"{r.choice(['lui', 'auipc'])} {x()}, {r.choice([0, 1, 31, 0xfffff, r.randrange(1 << 20)])}")
    elif k < .85: e(f"{r.choice('sh1add sh2add sh3add andn orn xnor min minu max maxu rol ror bclr bext binv bset'.split())} {x()}, {x()}, {x()}")
    elif k < .92: e(f"{r.choice('clz ctz cpop sext.b sext.h zext.h orc.b rev8'.split())} {x()}, {x()}")
    else:
        d = r.choice(NEAR)      # two operand forms, which the assembler makes 16 bit long
        e(f"{r.choice('add sub xor or and'.split())} {d}, {d}, {r.choice(NEAR)}")
def muldiv():
    if r.random() < .15: e(f"li {r.choice(NEAR)}, {r.choice([0, 1, -1, -2**31, 2**31 - 1])}")
    e(f"{r.choice('mul mulh mulhsu mulhu div divu rem remu'.split())} {x()}, {x()}, {x()}")
def memory():
    base = r.choice(["x2", "x3"])
    kind, size = r.choice([("lb", 1), ("lbu", 1), ("lh", 2), ("lhu", 2), ("lw", 4), ("sb", 1), ("sh", 2), ("sw", 4),
                           ("flw", 4), ("fsw", 4), ("fld", 8), ("fsd", 8), ("lw", 4), ("sw", 4)])
    offset = r.randrange(0, 256 if r.random() < .6 else 2040, size)
    if r.random() < .03: offset += 1        # traps, except for bytes
    e(f"{kind} {f() if kind[0] == 'f' else x()}, {offset}({base})")
def atomic():
    p = r.choice(X); e(f"addi {p}, x2, {r.randrange(0, 256, 4) + (r.random() < .04)}")
    order = r.choice(["", ".aq", ".rl", ".aqrl"])
    if irq or r.random() < .7:
        e(f"amo{r.choice('swap add xor and or min max minu maxu'.split())}.w{order} {x()}, {x()}, ({p})")
    else:
        d = r.choice([n for n in X if n != p])
        if r.random() < .8: e(f"lr.w{order} {d}, ({p})")
        if r.random() < .2: e(f"addi {p}, {p}, 4")
        e(f"sc.w{order} {x()}, {x()}, ({p})")
def floating():
    t = r.choice("sd"); rm = r.choice(RM); k = r.random()
    if k < .35: e(f"f{r.choice('add sub mul'.split())}.{t} {f()}, {f()}, {f()}, {rm}")
    elif k < .40: e(f"fdiv.{t} {f()}, {f()}, {f()}, {rm}")
    elif k < .43: e(f"fsqrt.{t} {f()}, {f()}, {rm}")
    elif k < .58: e(f"f{r.choice('madd msub nmadd nmsub'.split())}.{t} {f()}, {f()}, {f()}, {f()}, {rm}")
    elif k < .68: e(f"f{r.choice('sgnj sgnjn sgnjx min max'.split())}.{t} {f()}, {f()}, {f()}")
    elif k < .75: e(f"f{r.choice('eq lt le'.split())}.{t} {x()}, {f()}, {f()}")
    elif k < .78: e(f"fclass.{t} {x()}, {f()}")
    elif k < .84: e(f"fcvt.{r.choice(['w', 'wu'])}.{t} {x()}, {f()}, {rm}")
    elif k < .91: e(f"fcvt.{t}.{r.choice(['w', 'wu'])} {f()}, {x()}" + (f", {rm}" if t == "s" else ""))
    elif k < .95: e(r.choice([f"fcvt.s.d {f()}, {f()}, {rm}", f"fcvt.d.s {f()}, {f()}"]))
    else: e(r.choice([f"fmv.x.w {x()}, {f()}", f"fmv.w.x {f()}, {x()}"]))
def csr():
    k = r.random()
    if k < .4: e(f"csrr {x()}, {r.choice(['fflags', 'frm', 'fcsr', 'misa'] + SYSTEM)}")
    elif k < .6: e(f"csrrwi {x()}, frm, {r.choice([0, 1, 2, 3, 4, 4, 5])}")
    elif k < .75: e(f"{r.choice(['csrrw', 'csrrs', 'csrrc'])} {x()}, {r.choice(['fflags', 'fcsr'] + SYSTEM[1:])}, {x()}")
    elif k < .8: e("csrw fcsr, x0")
    elif k < .9: e("fence.i")
    elif k < .94: e("li x5, 0x6000"); e("csrc mstatus, x5"); e(f"fadd.s f1, f2, f3"); e("fcsr_off%d: csrr x6, fcsr" % len(out)); e("li x5, 0x2000"); e("csrs mstatus, x5")
    else: e(r.choice([".4byte 0xffffffff", ".2byte 0", "ecall", "ebreak", "c.ebreak", "csrr x7, 0x7c0", "csrw cycle, x0", ".4byte 0x02001053 | 5 << 12"]))
def branch():
    global label
    label += 1
    k = r.random()
    if k < .75: e(f"{r.choice('beq bne blt bge bltu bgeu'.split())} {x()}, {r.choice([x(), 'x0'])}, L{label}")
    elif k < .85: e(f"j L{label}")
    elif k < .92: e(f"jal x1, L{label}")
    else: p = r.choice(X); e(f"la {p}, L{label}"); e(f"{r.choice(['jr', 'jalr'])} {p}")
    for _ in range(r.randrange(5)): one()
    out.append(f"L{label}:")
def one(): r.choices([integer, muldiv, memory, atomic, floating, csr], [40, 8, 22, 6, 30, 3])[0]()

for _ in range(40):
    n = label = label + 1
    e(f"li x4, {r.randint(1, 4)}"); out.append(f"loop{n}:")
    for _ in range(r.randint(10, 60)): branch() if r.random() < .15 else one()
    e("addi x4, x4, -1"); e(f"beqz x4, end{n}"); e(f"j loop{n}"); out.append(f"end{n}:")

def word():
    special = [0, 1, 0xffffffff, 0x80000000, 0x7fffffff, 0x3f800000, 0xbf800000, 0x7f800000, 0xff800000, 0x7fc00000, 0x7f800001, 0x00800000,
               0x007fffff, 0x4b000000, 0x4f000000, 0x3ff00000, 0x7ff00000, 0x7ff80000, 0x00100000, 0x41e00000, 0x000fffff]
    return r.choice(special) if r.random() < .6 else r.getrandbits(32)
nl = "\n"
print(f"""    .option norelax
    .section .text.init, "ax"
    .globl _start
_start:
    la x31, handler
    csrw mtvec, x31
    li x31, 0x2000
    csrs mstatus, x31
    csrw fcsr, x0
    la x2, data
    la x3, data + 1024
{nl.join(f"    fld f{i}, {8 * i}(x2)" for i in range(32))}
{nl.join(f"    lw x{i}, {4 * i + 256}(x2)" for i in range(5, 31))}
    csrw mscratch, x0
{"    li x31, 0x800; csrs mie, x31; csrsi mstatus, 8" if irq else ""}
{nl.join(out)}
    csrw mie, x0
    li x5, 1
    la x6, tohost
    sw x5, 0(x6)
stop: j stop

# steps over the instruction, whatever its length; an interrupt only returns
    .balign 4
handler:
    csrw mscratch, x30
    csrr x31, mcause
    bltz x31, 2f
    csrr x31, mepc
    lhu x30, 0(x31)
    not x30, x30
    andi x30, x30, 3
    addi x31, x31, 2
    bnez x30, 1f
    addi x31, x31, 2
1:  csrw mepc, x31
    csrr x31, mtval
2:  csrr x30, mscratch
    mret
handler_end:

    .data
    .balign 64
    .globl tohost
tohost: .dword 0
    .globl fromhost
fromhost: .dword 0
    .balign 64
data:
{nl.join(f"    .word {word():#x}" for _ in range(1024))}
""")
