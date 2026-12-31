// F and D extensions. One data path for both formats: single precision numbers are widened on the way in,
// every operation is calculated exactly (or with a sticky bit for the rest) and rounded once at the end.
//
//   start      operands are unpacked
//   PREPARE    subnormal operands are normalized, one bit per clock; special cases and simple operations end here
//   MULTIPLY, DIVIDE (also the square root)
//   ALIGN .. ABSOLUTE      product + third operand; an addition is a * 1 + c
//   LEADING .. PACK        normalize, shift again for a subnormal result, round
//
// Fixed point numbers in x and y have 112 bits; "exponent" is the weight of bit 111 as a power of two.
module fpu
    import cpu_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        start,           // all inputs below stay the same until done
    input  fpu_op_t     op,
    input  logic        to_double, from_double,
    input  logic [2:0]  rm,              // resolved rounding mode: 0 even, 1 zero, 2 down, 3 up, 4 away
    input  logic [2:0]  f3,              // selects within SGNJ, MINMAX, CMP
    input  logic        negate_c,        // FPU_ADD: subtract; FPU_FMA: subtract the third operand
    input  logic        negate_product,
    input  logic        is_unsigned,
    input  logic [63:0] a, b, c,         // register contents
    input  logic [31:0] integer_a,
    output logic        done,            // one clock; result and flags are valid
    output logic [63:0] result,          // integer results in the low half
    output fflags_t     flags
);
    typedef logic signed [13:0] exp_t;
    typedef struct packed {
        logic        sign, zero, inf, nan, snan;
        exp_t        exponent;
        logic [52:0] mantissa;           // bit 52 = 1.0
    } number_t;
    // far below every real exponent, also in a product
    localparam exp_t ZERO_EXPONENT = -14'sd3500;
    localparam number_t ZERO = '{zero: 1'b1, exponent: ZERO_EXPONENT, default: '0};
    localparam number_t ONE  = '{mantissa: {1'b1, 52'b0}, default: '0};
    localparam logic [63:0] NAN_D = 64'h7FF8_0000_0000_0000, NAN_S = 64'hFFFF_FFFF_7FC0_0000;

    // a single that is not boxed (upper half all ones) counts as NaN
    function automatic logic [63:0] unbox(logic [63:0] v, logic is_double);
        return is_double || &v[63:32] ? v : NAN_S;
    endfunction

    function automatic number_t unpack(logic [63:0] v, logic is_double);
        logic [10:0] e;
        logic [51:0] m;
        logic        top;
        unpack = '0;
        e   = is_double ? v[62:52] : {3'b0, v[30:23]};
        m   = is_double ? v[51:0]  : {v[22:0], 29'b0};
        top = is_double ? &v[62:52] : &v[30:23];
        unpack.sign     = is_double ? v[63] : v[31];
        unpack.zero     = e == 0 && m == 0;
        unpack.inf      = top && m == 0;
        unpack.nan      = top && m != 0;
        unpack.snan     = top && m != 0 && !m[51];
        unpack.mantissa = {e != 0, m};
        unpack.exponent = unpack.zero ? ZERO_EXPONENT : (e == 0 ? 14'sd1 : exp_t'({3'b0, e})) - (is_double ? 14'sd1023 : 14'sd127);
    endfunction

    typedef enum logic [4:0] {IDLE, PREPARE, MULTIPLY, DIVIDE, DIVIDED, COMPARE, ALIGN, SHIFT_16, SHIFT_1, ADD, ABSOLUTE,
                              LEADING, NORMALIZE, TINY, ROUND, INCREMENT, PACK, INT_ROUND, INT_INCREMENT, INT_PACK} state_t;
    state_t      state, after_shift;
    number_t     na, nb, nc;
    logic [63:0] ra, rb;
    assign ra = unbox(a, from_double);
    assign rb = unbox(b, from_double);

    // ---- special cases and simple operations ---------------------------------------------------
    logic        sp, special;            // sign of the product (or quotient); the result is known in PREPARE
    logic        bigger_a, smaller_a, equal, invalid, by_zero;
    logic [62:0] mag_a, mag_b;
    logic        sign_a, sign_b;
    logic [63:0] simple;
    logic [2:0]  kind;                   // of a special result
    localparam logic [2:0] K_NAN = 0, K_INF = 1, K_ZERO = 2, K_VALUE = 3;
    logic        kind_sign;
    assign mag_a  = from_double ? ra[62:0] : {32'b0, ra[30:0]};
    assign mag_b  = from_double ? rb[62:0] : {32'b0, rb[30:0]};
    assign sign_a = from_double ? ra[63] : ra[31];
    assign sign_b = from_double ? rb[63] : rb[31];
    assign equal  = (mag_a == mag_b && sign_a == sign_b) || (mag_a == 0 && mag_b == 0);
    always_comb begin                    // order with -0 < +0
        smaller_a = sign_a != sign_b ? sign_a : sign_a ? mag_a > mag_b : mag_a < mag_b;
        bigger_a  = !smaller_a;
    end
    function automatic logic [63:0] with_sign(logic [63:0] v, logic s, logic is_double);
        return is_double ? {s, v[62:0]} : {v[63:32], s, v[30:0]};
    endfunction

    assign sp = na.sign ^ nb.sign ^ negate_product;
    always_comb begin
        special   = 1'b1;
        kind      = K_VALUE;
        kind_sign = 1'b0;
        invalid   = na.snan || nb.snan || nc.snan;
        by_zero   = 1'b0;
        simple    = '0;
        case (op)
            FPU_ADD, FPU_MUL, FPU_FMA: begin
                if ((na.inf && nb.zero) || (na.zero && nb.inf))          begin kind = K_NAN; invalid = 1'b1; end
                else if (na.nan || nb.nan || nc.nan)                     kind = K_NAN;
                else if ((na.inf || nb.inf) && nc.inf && sp != nc.sign)  begin kind = K_NAN; invalid = 1'b1; end
                else if (na.inf || nb.inf)                               begin kind = K_INF; kind_sign = sp; end
                else if (nc.inf)                                         begin kind = K_INF; kind_sign = nc.sign; end
                else special = 1'b0;
            end
            FPU_DIV: begin
                kind_sign = sp;
                if (na.nan || nb.nan)                                    kind = K_NAN;
                else if ((na.inf && nb.inf) || (na.zero && nb.zero))     begin kind = K_NAN; invalid = 1'b1; end
                else if (na.inf)                                         kind = K_INF;
                else if (nb.zero)                                        begin kind = K_INF; by_zero = 1'b1; end
                else if (na.zero || nb.inf)                              kind = K_ZERO;
                else special = 1'b0;
            end
            FPU_SQRT: begin
                kind_sign = na.sign;
                if (na.nan)                                              kind = K_NAN;
                else if (na.zero)                                        kind = K_ZERO;
                else if (na.sign)                                        begin kind = K_NAN; invalid = 1'b1; end
                else if (na.inf)                                         kind = K_INF;
                else special = 1'b0;
            end
            FPU_CVT: begin
                kind_sign = na.sign;
                if (na.nan)       kind = K_NAN;
                else if (na.inf)  kind = K_INF;
                else if (na.zero) kind = K_ZERO;
                else special = 1'b0;
            end
            FPU_SGNJ: begin invalid = 1'b0; simple = with_sign(ra, f3[1] ? sign_a ^ sign_b : f3[0] ^ sign_b, from_double); end
            FPU_MINMAX:
                if (na.nan && nb.nan)                        kind = K_NAN;
                else if (nb.nan)                             simple = ra;
                else if (na.nan)                             simple = rb;
                else                                         simple = (f3[0] ? bigger_a : smaller_a) ? ra : rb;
            FPU_CMP: begin
                invalid = na.snan || nb.snan || (f3 != 2 && (na.nan || nb.nan));      // feq is quiet
                if (!na.nan && !nb.nan)
                    simple = 64'(f3 == 2 ? equal : f3 == 1 ? smaller_a && !equal : smaller_a || equal);
            end
            FPU_CLASS: begin
                invalid = 1'b0;
                if (na.nan)       simple[na.snan ? 8 : 9] = 1'b1;
                else if (na.inf)  simple[na.sign ? 0 : 7] = 1'b1;
                else if (na.zero) simple[na.sign ? 3 : 4] = 1'b1;
                else if (from_double ? ra[62:52] == 0 : ra[30:23] == 0) simple[na.sign ? 2 : 5] = 1'b1;
                else              simple[na.sign ? 1 : 6] = 1'b1;
            end
            FPU_MV_X: begin invalid = 1'b0; simple = {32'b0, a[31:0]}; end
            FPU_MV_F: begin invalid = 1'b0; simple = {32'hFFFF_FFFF, integer_a}; end
            default: special = 1'b0;     // integer conversions
        endcase
    end

    logic subnormal;                     // an operand still has to be normalized
    assign subnormal = (!na.mantissa[52] && !na.zero) || (!nb.mantissa[52] && !nb.zero) || (!nc.mantissa[52] && !nc.zero);
    function automatic number_t shift_up(number_t n);
        shift_up = n;
        if (!n.mantissa[52] && !n.zero) begin
            shift_up.mantissa = n.mantissa << 1;
            shift_up.exponent = n.exponent - 14'sd1;
        end
    endfunction

    // ---- multiplier: five registers for the synthesis to spread over the DSP blocks ------------
    logic [105:0] product [5];
    always_ff @(posedge clk) begin
        product[0] <= na.mantissa * nb.mantissa;
        for (int i = 1; i < 5; i++) product[i] <= product[i-1];
    end

    // ---- division and square root: one bit per clock -------------------------------------------
    logic [57:0] rest, minuend, subtrahend, difference;
    logic [55:0] root;                   // or quotient
    logic [53:0] radicand;
    logic        is_sqrt, fits;
    logic [5:0]  steps;
    assign is_sqrt    = op == FPU_SQRT;
    assign minuend    = is_sqrt ? {rest[55:0], radicand[53:52]} : rest;
    assign subtrahend = is_sqrt ? {root, 2'b01} : 58'(nb.mantissa);
    assign fits       = minuend >= subtrahend;
    assign difference = fits ? minuend - subtrahend : minuend;

    // ---- the rest of the data path -------------------------------------------------------------
    logic [111:0] x, y;
    exp_t         exponent, distance, exponent_product, below;
    logic [6:0]   amount;
    logic         sign, zero_sign, negative, tiny, denormal, inexact, up, too_big;
    logic [52:0]  kept;
    logic [53:0]  rounded;
    exp_t         min_exponent, bias;
    assign min_exponent = to_double ? -14'sd1022 : -14'sd126;
    assign bias         = to_double ? 14'sd1023 : 14'sd127;
    assign below        = min_exponent - exponent;

    logic [111:0] coarse, fine;          // right shift, lost bits are collected in bit 0
    logic         lost_16, lost_1;
    always_comb begin
        coarse  = y >> {amount[6:4], 4'b0};
        fine    = y >> amount[3:0];
        lost_16 = 1'b0;
        for (int i = 0; i < 7; i++) if (amount[6:4] > 3'(i)) lost_16 |= |y[16*i +: 16];
        lost_1  = 1'b0;
        for (int i = 0; i < 15; i++) if (amount[3:0] > 4'(i)) lost_1 |= y[i];
    end

    function automatic logic [6:0] limit(exp_t n);       // shift amounts from 0 to 127
        return n > 14'sd127 ? 7'd127 : n[6:0];
    endfunction
    function automatic logic round_up(logic [2:0] mode, logic s, odd, guard, sticky);
        case (mode)
            0:       return guard && (sticky || odd);
            1:       return 1'b0;
            2:       return s && (guard || sticky);
            3:       return !s && (guard || sticky);
            default: return guard;
        endcase
    endfunction

    logic [6:0] leading;                 // zeros at the top of y
    always_comb begin
        leading = 7'd112;
        for (int i = 0; i < 112; i++) if (y[i]) leading = 7'(111 - i);
    end

    logic [52:0] keep;                   // the part of y that fits into the result
    logic        guard, sticky, keep_up;
    assign keep    = to_double ? y[111:59] : {29'b0, y[111:88]};
    assign guard   = to_double ? y[58] : y[87];
    assign sticky  = |y[57:0] || (!to_double && |y[86:58]);
    assign keep_up = round_up(rm, sign, keep[0], guard, sticky);

    logic         carry, hidden, overflow, to_inf;
    exp_t         biased;
    assign carry    = to_double ? rounded[53] : rounded[24];
    assign hidden   = to_double ? rounded[52] : rounded[23];
    assign biased   = denormal ? exp_t'({13'b0, hidden}) : exponent + bias + exp_t'({13'b0, carry});
    assign overflow = biased >= (to_double ? 14'sd2047 : 14'sd255);
    assign to_inf   = rm == 0 || rm == 4 || (rm == 2 && sign) || (rm == 3 && !sign);

    function automatic logic [63:0] pack(logic is_double, s, logic [10:0] e, logic [51:0] m);
        return is_double ? {s, e, m} : {32'hFFFF_FFFF, s, e[7:0], m[22:0]};
    endfunction

    logic int_bad;
    assign int_bad = too_big || (is_unsigned ? (sign ? rounded[32:0] != 0 : rounded[32])
                                             : rounded[32:0] > {1'b0, !sign ? 32'h7FFF_FFFF : 32'h8000_0000});

    always_ff @(posedge clk) begin
        done <= 1'b0;
        case (state)
            IDLE: if (start) begin
                na <= unpack(ra, from_double);
                nb <= op == FPU_ADD ? ONE : op inside {FPU_SQRT, FPU_CVT, FPU_TO_INT} ? ZERO : unpack(rb, from_double);
                nc <= op == FPU_ADD ? unpack(rb, from_double) : op == FPU_FMA ? unpack(unbox(c, from_double), from_double) : ZERO;
                if (negate_c) nc.sign <= !(op == FPU_ADD ? sign_b : from_double ? c[63] : &c[63:32] && c[31]);
                state <= PREPARE;
            end

            PREPARE: begin
                flags     <= '0;
                sign      <= sp;
                zero_sign <= sp;
                denormal  <= 1'b0;
                tiny      <= 1'b0;
                too_big   <= 1'b0;
                steps     <= op == FPU_DIV || is_sqrt ? (to_double ? 6'd56 : 6'd28) : 6'd5;
                rest      <= is_sqrt ? '0 : 58'(na.mantissa);
                radicand  <= na.exponent[0] ? {na.mantissa, 1'b0} : {1'b0, na.mantissa};
                root      <= '0;
                exponent  <= na.exponent;
                if (op == FPU_MUL) nc.sign <= sp;                // adding a zero of the same sign changes nothing
                if (op == FPU_FROM_INT) begin
                    sign      <= !is_unsigned && integer_a[31];
                    zero_sign <= 1'b0;
                    y         <= {!is_unsigned && integer_a[31] ? -integer_a : integer_a, 80'b0};
                    exponent  <= 14'sd31;
                    state     <= LEADING;
                end else if (op == FPU_TO_INT) begin
                    sign        <= na.sign && !na.nan;
                    too_big     <= na.nan || na.inf || na.exponent > 14'sd31;
                    y           <= {na.mantissa, 59'b0};
                    amount      <= limit(14'sd31 - na.exponent);
                    after_shift <= INT_ROUND;
                    state       <= SHIFT_16;
                end else if (special) begin
                    flags.nv <= invalid;
                    flags.dz <= by_zero;
                    case (kind)
                        K_NAN:   result <= to_double ? NAN_D : NAN_S;
                        K_INF:   result <= pack(to_double, kind_sign, '1, '0);
                        K_ZERO:  result <= pack(to_double, kind_sign, '0, '0);
                        default: result <= simple;
                    endcase
                    done  <= 1'b1;
                    state <= IDLE;
                end else if (subnormal) begin
                    na <= shift_up(na);
                    nb <= shift_up(nb);
                    nc <= shift_up(nc);
                end else case (op)
                    FPU_CVT: begin sign <= na.sign; y <= {na.mantissa, 59'b0}; state <= TINY; end
                    FPU_DIV: begin exponent <= na.exponent - nb.exponent; state <= DIVIDE; end
                    FPU_SQRT: begin sign <= 1'b0; exponent <= na.exponent >>> 1; state <= DIVIDE; end
                    FPU_ADD: state <= COMPARE;
                    default: state <= MULTIPLY;
                endcase
            end

            MULTIPLY: begin
                steps <= steps - 1;
                if (steps == 1) state <= COMPARE;
            end

            DIVIDE: begin
                rest     <= is_sqrt ? difference : difference << 1;
                root     <= {root[54:0], fits};
                radicand <= radicand << 2;
                steps    <= steps - 1;
                if (steps == 1) state <= DIVIDED;
            end
            DIVIDED: begin
                y     <= {to_double ? root : {root[27:0], 28'b0}, 55'b0, rest != 0};
                state <= LEADING;
            end

            // product (1.0 = bit 109, below 4) and third operand
            COMPARE: begin
                exponent_product <= na.exponent + nb.exponent;
                distance         <= na.exponent + nb.exponent - nc.exponent;
                state            <= ALIGN;
            end
            ALIGN: begin
                x <= op == FPU_ADD ? {2'b0, na.mantissa, 57'b0} : {1'b0, product[4], 5'b0};
                y <= {2'b0, nc.mantissa, 57'b0};
                amount   <= limit(distance);
                exponent <= exponent_product + 14'sd2;
                if (distance < 0) begin
                    x <= {2'b0, nc.mantissa, 57'b0};
                    y <= op == FPU_ADD ? {2'b0, na.mantissa, 57'b0} : {1'b0, product[4], 5'b0};
                    amount   <= limit(-distance);
                    exponent <= nc.exponent + 14'sd2;
                    sign     <= nc.sign;
                end
                zero_sign   <= sp == nc.sign ? sp : rm == 2;
                after_shift <= ADD;
                state       <= SHIFT_16;
            end
            SHIFT_16: begin y <= {coarse[111:1], coarse[0] | lost_16}; state <= SHIFT_1; end
            SHIFT_1:  begin y <= {fine[111:1],   fine[0]   | lost_1};  state <= after_shift; end
            ADD: begin
                {negative, y} <= sp == nc.sign ? {1'b0, x} + {1'b0, y} : {1'b0, x} - {1'b0, y};
                state         <= ABSOLUTE;
            end
            ABSOLUTE: begin
                if (negative) begin y <= -y; sign <= !sign; end
                state <= LEADING;
            end

            LEADING: begin
                amount <= leading;
                state  <= NORMALIZE;
                if (y == 0) begin
                    result <= pack(to_double, zero_sign, '0, '0);
                    done   <= 1'b1;
                    state  <= IDLE;
                end
            end
            NORMALIZE: begin
                y        <= y << amount;
                exponent <= exponent - exp_t'({7'b0, amount});
                state    <= TINY;
            end
            TINY: begin                  // tiny: still below the smallest normal number after rounding
                denormal    <= below > 0;
                tiny        <= below > 0 && !(below == 1 && keep_up && (to_double ? &keep : &keep[23:0]));
                amount      <= limit(below);
                after_shift <= ROUND;
                state       <= below > 0 ? SHIFT_16 : ROUND;
            end
            ROUND: begin
                kept    <= keep;
                up      <= keep_up;
                inexact <= guard || sticky;
                state   <= INCREMENT;
            end
            INCREMENT: begin rounded <= {1'b0, kept} + 54'(up); state <= PACK; end
            PACK: begin
                flags  <= '{of: overflow, uf: tiny && inexact, nx: inexact || overflow, default: '0};
                result <= !overflow ? pack(to_double, sign, biased[10:0], rounded[51:0]) :
                          to_inf    ? pack(to_double, sign, '1, '0) :
                                      pack(to_double, sign, to_double ? 11'h7FE : 11'h0FE, '1);
                done   <= 1'b1;
                state  <= IDLE;
            end

            // the integer is in the 32 bits at the top
            INT_ROUND: begin
                kept    <= {21'b0, y[111:80]};
                up      <= round_up(rm, sign, y[80], y[79], |y[78:0]);
                inexact <= |y[79:0];
                state   <= INT_INCREMENT;
            end
            INT_INCREMENT: begin rounded <= {1'b0, kept} + 54'(up); state <= INT_PACK; end
            INT_PACK: begin
                flags  <= '{nv: int_bad, nx: inexact && !int_bad, default: '0};
                result <= {32'b0, !int_bad ? (sign ? -rounded[31:0] : rounded[31:0]) :
                                  is_unsigned ? {32{!sign}} : {sign, {31{!sign}}}};
                done   <= 1'b1;
                state  <= IDLE;
            end
            default: state <= IDLE;
        endcase
        if (!rst_n) begin
            state <= IDLE;
            done  <= 1'b0;
        end
    end
endmodule
