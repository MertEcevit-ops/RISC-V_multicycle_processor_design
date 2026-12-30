//   0x0 OUT     0x4 IN (after two flip-flops)
//   0x8 EDGE    an input rose; write 1 to clear       0xC IRQ_ENABLE  which EDGE bits interrupt
module gpio #(parameter int N_OUT = 4, N_IN = 8) (
    input  logic             clk, rst_n, sel,
    input  logic [3:0]       addr,
    input  logic [31:0]      wdata,
    input  logic             we,
    output logic [31:0]      rdata,
    output logic             irq,
    output logic [N_OUT-1:0] out,
    input  logic [N_IN-1:0]  in
);
    logic [N_IN-1:0] meta, now, last, rose, enable;
    assign irq = |(rose & enable);
    always_ff @(posedge clk) begin
        meta <= in; now <= meta; last <= now;
        if (!rst_n) begin
            out <= '0; rose <= '0; enable <= '0;
        end else begin
            rose <= (rose & ~(sel && we && addr == 8 ? wdata[N_IN-1:0] : '0)) | (now & ~last);
            if (sel && we && addr == 0)  out    <= wdata[N_OUT-1:0];
            if (sel && we && addr == 12) enable <= wdata[N_IN-1:0];
        end
        case (addr)
            0:       rdata <= 32'(out);
            4:       rdata <= 32'(now);
            8:       rdata <= 32'(rose);
            default: rdata <= 32'(enable);
        endcase
    end
endmodule
