module fifo #(parameter int WIDTH = 8, DEPTH = 16) (
    input  logic             clk, rst_n, push, pop,
    input  logic [WIDTH-1:0] din,
    output logic [WIDTH-1:0] dout,
    output logic             empty, full
);
    localparam int A = $clog2(DEPTH);
    logic [WIDTH-1:0] mem [DEPTH];
    logic [A:0] wp, rp;
    assign empty = wp == rp;
    assign full  = wp == {~rp[A], rp[A-1:0]};
    assign dout  = mem[rp[A-1:0]];
    always_ff @(posedge clk) begin
        if (push && !full) mem[wp[A-1:0]] <= din;
        if (!rst_n) begin wp <= '0; rp <= '0; end
        else begin
            if (push && !full) wp <= wp + 1;
            if (pop && !empty) rp <= rp + 1;
        end
    end
endmodule
