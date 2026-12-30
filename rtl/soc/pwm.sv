//   0x00 PERIOD in clocks     0x04 + 4*n  DUTY of channel n in clocks (0 = off, >= PERIOD = on)
// New values are used from the next period on, so a change never gives a wrong pulse.
module pwm #(parameter int N = 6) (
    input  logic         clk, rst_n, sel,
    input  logic [5:0]   addr,
    input  logic [31:0]  wdata,
    input  logic         we,
    output logic [31:0]  rdata,
    output logic [N-1:0] out
);
    logic [15:0] regs [N+1], live [N+1];
    logic [15:0] count;
    logic [$clog2(N+1)-1:0] index;
    logic        exists;
    assign index  = addr[2 +: $clog2(N+1)];
    assign exists = int'(addr[5:2]) <= N;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int i = 0; i <= N; i++) begin regs[i] <= '0; live[i] <= '0; end
            count <= '0; out <= '0;
        end else begin
            if (sel && we && exists) regs[index] <= wdata[15:0];
            if (count + 17'd1 >= 17'(live[0])) begin count <= '0; live <= regs; end
            else count <= count + 1;
            for (int i = 0; i < N; i++) out[i] <= count < live[i+1];
        end
        rdata <= exists ? 32'(regs[index]) : '0;
    end
endmodule
