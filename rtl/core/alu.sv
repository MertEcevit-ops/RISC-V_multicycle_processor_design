module alu
    import cpu_pkg::*;
(
    input  logic [31:0] a, b,
    input  alu_op_t     op,
    output logic [31:0] y
);
    logic lt, ltu;
    assign lt  = $signed(a) < $signed(b);
    assign ltu = a < b;

    // one right shifter for all shifts and rotations: {high, low} >> amount
    logic [31:0] high, right;
    logic [4:0]  amount;
    logic        left;
    assign left   = op == ALU_SLL || op == ALU_ROL;
    assign amount = left ? ~b[4:0] : b[4:0];          // a << n  =  {a, x} >> (32 - n)
    always_comb begin
        case (op)
            ALU_SRA:          high = {32{a[31]}};
            ALU_ROR, ALU_ROL: high = a;
            ALU_SLL:          high = a;
            default:          high = '0;
        endcase
        if (left) right = 32'(({high, op == ALU_ROL ? a : 32'b0} >> 1) >> amount);
        else      right = 32'({high, a} >> amount);
    end

    // clz(a) = ctz(reversed a); the lowest set bit is isolated, then its position is coded
    logic [31:0] rev, lowest;
    logic [5:0]  zeros, ones;
    always_comb begin
        for (int i = 0; i < 32; i++) rev[i] = op == ALU_CLZ ? a[31 - i] : a[i];
        lowest = rev & (~rev + 1);
        zeros  = lowest == 0 ? 6'd32 : 6'd0;
        for (int i = 0; i < 32; i++) if (lowest[i]) zeros |= 6'(i);
        ones = '0;
        for (int i = 0; i < 32; i++) ones += 6'(a[i]);
    end

    logic [31:0] one;                                 // Zbs: the selected bit
    assign one = 32'b1 << b[4:0];

    always_comb begin
        case (op)
            ALU_ADD:   y = a + b;
            ALU_SUB:   y = a - b;
            ALU_SLT:   y = 32'(lt);
            ALU_SLTU:  y = 32'(ltu);
            ALU_XOR:   y = a ^ b;
            ALU_OR:    y = a | b;
            ALU_AND:   y = a & b;
            ALU_XNOR:  y = ~(a ^ b);
            ALU_ORN:   y = a | ~b;
            ALU_ANDN:  y = a & ~b;
            ALU_SLL, ALU_SRL, ALU_SRA, ALU_ROL, ALU_ROR: y = right;
            ALU_CLZ, ALU_CTZ: y = 32'(zeros);
            ALU_CPOP:  y = 32'(ones);
            ALU_MIN:   y = lt  ? a : b;
            ALU_MINU:  y = ltu ? a : b;
            ALU_MAX:   y = lt  ? b : a;
            ALU_MAXU:  y = ltu ? b : a;
            ALU_SEXTB: y = {{24{a[7]}}, a[7:0]};
            ALU_SEXTH: y = {{16{a[15]}}, a[15:0]};
            ALU_ZEXTH: y = {16'b0, a[15:0]};
            ALU_ORCB:  y = {{8{|a[31:24]}}, {8{|a[23:16]}}, {8{|a[15:8]}}, {8{|a[7:0]}}};
            ALU_B:     y = b;
            ALU_SH1ADD: y = {a[30:0], 1'b0} + b;
            ALU_SH2ADD: y = {a[29:0], 2'b0} + b;
            ALU_SH3ADD: y = {a[28:0], 3'b0} + b;
            ALU_BCLR:  y = a & ~one;
            ALU_BSET:  y = a | one;
            ALU_BINV:  y = a ^ one;
            ALU_BEXT:  y = 32'(a[b[4:0]]);
            ALU_REV8:  y = {a[7:0], a[15:8], a[23:16], a[31:24]};
            default:   y = '0;
        endcase
    end
endmodule
