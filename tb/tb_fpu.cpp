// The FPU against Berkeley SoftFloat (the copy inside Spike): every operation, format and rounding mode, with
// numbers chosen to hit the corners. Compares the result and all five flags.   Vfpu [rounds] [seed]
#include "Vfpu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <random>
extern "C" {
#include "softfloat.h"
#include "internals.h"
}
enum { ADD, MUL, FMA, DIV, SQRT, SGNJ, MINMAX, CMP, CLASS, TO_INT, FROM_INT, CVT, MV_X, MV_F, OPS };
static const char *names[] = {"add/sub", "mul", "fused", "div", "sqrt", "sgnj", "min/max", "compare", "class",
                              "to int", "from int", "s<->d", "mv.x", "mv.f"};
typedef uint64_t u64;
typedef uint32_t u32;
static std::mt19937_64 rng;
static u64 pick(int n) { return rng() % n; }

static u64 number(bool dbl) {              // special values, exponents near each other and near the limits, few or many ones
  int eb = dbl ? 11 : 8, mb = dbl ? 52 : 23;
  u64 emax = (1ull << eb) - 1, bias = emax / 2, e, m = rng() & ((1ull << mb) - 1);
  switch (pick(8)) {
    case 0: e = 0; break;
    case 1: e = emax; if (pick(2)) m = 0; break;
    case 2: e = pick(4); break;
    case 3: e = emax - 1 - pick(3); break;
    case 4: e = pick(emax + 1); break;
    case 5: e = bias + pick(70) - 3; break;
    default: e = bias + pick(7) - 3;
  }
  switch (pick(6)) {
    case 0: m = 0; break;
    case 1: m = (1ull << mb) - 1 - pick(3); break;
    case 2: m = pick(4); break;
    case 3: m = 1ull << pick(mb); break;
    case 4: m &= ~0ull << pick(mb); break;
    default: break;
  }
  u64 v = (pick(2) << (eb + mb)) | e << mb | m;
  if (!dbl) v |= pick(64) ? 0xFFFFFFFF00000000ull : rng() << 32;     // sometimes not boxed: counts as NaN
  return v;
}
static u32 single(u64 v) { return v >> 32 == 0xFFFFFFFF ? (u32)v : 0x7FC00000; }

int main(int argc, char **argv) {
  long rounds = argc > 1 ? atol(argv[1]) : 1000000, count[OPS] = {}, longest[OPS] = {};
  rng.seed(argc > 2 ? atoi(argv[2]) : 1);
  Vfpu d;
  auto clock = [&] { d.clk = 0; d.eval(); d.clk = 1; d.eval(); };
  d.rst_n = 0; clock(); d.rst_n = 1;
  for (long n = 0; n < rounds; n++) {
    int op = pick(OPS);
    bool to = pick(2), from = to, uns = pick(2), nc = 0, np = 0;
    int rm = pick(5), f3 = pick(op == MINMAX ? 2 : 3);
    if (op == CVT) from = !to;
    if (op == MV_X || op == MV_F) to = from = false;
    if (op == ADD) nc = pick(2);
    if (op == FMA) { nc = pick(2); np = pick(2); }
    u64 a = number(from), b = number(from), c = number(from);
    if (pick(8) == 0) b = a ^ (pick(2) << (from ? 63 : 31)) ^ pick(3);        // cancellation
    u32 x = pick(3) ? rng() >> (32 + pick(32)) : -(u32)pick(5);
    if (op == TO_INT && pick(2)) {                                            // around the limits of the integers
      int e = pick(36) - 2;
      a = from ? (a & 0x800FFFFFFFFFFFFFull) | (u64)(1023 + e) << 52 : (a & 0xFFFFFFFF807FFFFFull) | (u64)(127 + e) << 23;
    }
    if (op == FMA && pick(4) == 0) {                                          // the third operand close to the product
      softfloat_roundingMode = pick(4);
      if (from) c = f64_mul({a}, {b}).v ^ pick(3); else c = 0xFFFFFFFF00000000ull | (f32_mul({single(a)}, {single(b)}).v ^ pick(3));
      if (nc == np) c ^= from ? 1ull << 63 : 1ull << 31;
    }
    softfloat_exceptionFlags = 0; softfloat_roundingMode = rm;
    u64 y = 0;
    if (from) {
      float64_t A{a}, B{b}, C{c}; u64 s = 1ull << 63;
      switch (op) {
        case ADD: y = (nc ? f64_sub(A, B) : f64_add(A, B)).v; break;
        case MUL: y = f64_mul(A, B).v; break;
        case FMA: y = f64_mulAdd({a ^ (np ? s : 0)}, B, {c ^ (nc ? s : 0)}).v; break;
        case DIV: y = f64_div(A, B).v; break;
        case SQRT: y = f64_sqrt(A).v; break;
        case SGNJ: y = (a & ~s) | ((f3 == 0 ? b : f3 == 1 ? ~b : a ^ b) & s); break;
        case MINMAX: {
          bool less = f3 ? f64_lt_quiet(B, A) || (f64_eq(B, A) && (b & s)) : f64_lt_quiet(A, B) || (f64_eq(A, B) && (a & s));
          bool na = (a & ~s) > 0x7FF0000000000000ull, nb = (b & ~s) > 0x7FF0000000000000ull;
          y = na && nb ? 0x7FF8000000000000ull : less || nb ? a : b; break; }
        case CMP: y = f3 == 2 ? f64_eq(A, B) : f3 == 1 ? f64_lt(A, B) : f64_le(A, B); break;
        case CLASS: y = f64_classify(A); break;
        case TO_INT: y = uns ? (u32)f64_to_ui32(A, rm, true) : (u32)f64_to_i32(A, rm, true); break;
        case FROM_INT: y = (uns ? ui32_to_f64(x) : i32_to_f64((int32_t)x)).v; break;
        case CVT: y = f64_to_f32(A).v; break;
      }
    } else {
      u32 ua = single(a), ub = single(b), uc = single(c), s = 1u << 31;
      float32_t A{ua}, B{ub}, C{uc};
      switch (op) {
        case ADD: y = (nc ? f32_sub(A, B) : f32_add(A, B)).v; break;
        case MUL: y = f32_mul(A, B).v; break;
        case FMA: y = f32_mulAdd({ua ^ (np ? s : 0)}, B, {uc ^ (nc ? s : 0)}).v; break;
        case DIV: y = f32_div(A, B).v; break;
        case SQRT: y = f32_sqrt(A).v; break;
        case SGNJ: y = (ua & ~s) | ((f3 == 0 ? ub : f3 == 1 ? ~ub : ua ^ ub) & s); break;
        case MINMAX: {
          bool less = f3 ? f32_lt_quiet(B, A) || (f32_eq(B, A) && (ub & s)) : f32_lt_quiet(A, B) || (f32_eq(A, B) && (ua & s));
          bool na = (ua & ~s) > 0x7F800000u, nb = (ub & ~s) > 0x7F800000u;
          y = na && nb ? 0x7FC00000u : less || nb ? ua : ub; break; }
        case CMP: y = f3 == 2 ? f32_eq(A, B) : f3 == 1 ? f32_lt(A, B) : f32_le(A, B); break;
        case CLASS: y = f32_classify(A); break;
        case TO_INT: y = uns ? (u32)f32_to_ui32(A, rm, true) : (u32)f32_to_i32(A, rm, true); break;
        case FROM_INT: y = (uns ? ui32_to_f32(x) : i32_to_f32((int32_t)x)).v; break;
        case CVT: y = f32_to_f64(A).v; break;
        case MV_X: y = (u32)a; break;
        case MV_F: y = x; break;
      }
    }
    bool to_x = op == CMP || op == CLASS || op == TO_INT || op == MV_X;
    if (!to_x && !(op == CVT ? to : from)) y |= 0xFFFFFFFF00000000ull;

    d.op = op; d.to_double = to; d.from_double = from; d.rm = rm; d.f3 = f3; d.negate_c = nc; d.negate_product = np;
    d.is_unsigned = uns; d.a = a; d.b = b; d.c = c; d.integer_a = x; d.start = 1; clock(); d.start = 0;
    long clocks = 1;
    while (!d.done && clocks < 300) { clock(); clocks++; }
    count[op]++; if (clocks > longest[op]) longest[op] = clocks;
    if (!d.done || d.result != y || d.flags != softfloat_exceptionFlags) {
      printf("FAIL %s to_d %d from_d %d rm %d f3 %d nc %d np %d uns %d\n a %016lx b %016lx c %016lx x %08x\n got %016lx flags %02x, expected %016lx flags %02x\n",
             names[op], to, from, rm, f3, nc, np, uns, a, b, c, x, (u64)d.result, d.flags, y, (int)softfloat_exceptionFlags);
      return 1;
    }
  }
  for (int i = 0; i < OPS; i++) printf("  %-9s %9ld, at most %3ld clocks\n", names[i], count[i], longest[i]);
  printf("PASS %ld operations, same results and flags as SoftFloat\n", rounds);
}
