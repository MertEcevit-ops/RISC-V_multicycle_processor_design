// M extension. Multiplication: 3 clocks in DSP blocks. Division: one bit per clock, 34 clocks.
module muldiv (
    input  logic        clk, rst_n,
    input  logic        start,
    input  logic [2:0]  f3,              // stays the same until done, like a and b
    input  logic [31:0] a, b,
    output logic        done,            // one clock, y is valid from then on
    output logic [31:0] y
);
    // ---- multiplication ------------------------------------------------------------------------
    logic signed [32:0] ma, mb;
    logic signed [65:0] product, product_q;
    logic [1:0]         mul_wait;
    always_ff @(posedge clk) begin
        ma        <= {a[31] && (f3 == 1 || f3 == 2), a};
        mb        <= {b[31] && f3 == 1, b};
        product   <= ma * mb;
        product_q <= product;
    end

    // ---- division of the absolute values, signs at the end -------------------------------------
    logic        is_signed, negate_q, negate_r;
    logic [31:0] quotient, divisor;      // the dividend leaves "quotient" at the top while the result enters below
    logic [32:0] rest, difference;
    logic [5:0]  steps;
    assign is_signed  = !f3[0];
    assign difference = {rest[31:0], quotient[31]} - {1'b0, divisor};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mul_wait <= '0;
            steps    <= '0;
            done     <= 1'b0;
        end else begin
            mul_wait <= {mul_wait[0], start && !f3[2]};
            steps    <= start && f3[2] ? 6'd33 : steps == 0 ? 6'd0 : steps - 1;
            done     <= mul_wait[1] || steps == 1;
        end
        if (start) begin
            quotient <= is_signed && a[31] ? -a : a;
            divisor  <= is_signed && b[31] ? -b : b;
            rest     <= '0;
            negate_q <= is_signed && a[31] != b[31] && b != 0;
            negate_r <= is_signed && a[31];
        end else if (steps > 1) begin
            quotient <= {quotient[30:0], !difference[32]};
            rest     <= difference[32] ? {rest[31:0], quotient[31]} : difference;
        end
    end

    logic [31:0] magnitude;
    logic        negate;
    assign magnitude = f3[1] ? rest[31:0] : quotient;
    assign negate    = f3[1] ? negate_r : negate_q;
    always_comb
        if (f3[2]) y = negate ? -magnitude : magnitude;
        else       y = f3 == 0 ? product_q[31:0] : product_q[63:32];
endmodule
