// The machine timer of the RISC-V standard with the usual CLINT addresses. mtime counts clocks.
//   0x0000 MSIP   0x4000/4 MTIMECMP   0xBFF8/C MTIME
module timer (
    input  logic        clk, rst_n, sel,
    input  logic [15:0] addr,
    input  logic [31:0] wdata,
    input  logic        we,
    output logic [31:0] rdata,
    output logic        irq_timer, irq_software
);
    logic [63:0] mtime, mtimecmp;
    always_ff @(posedge clk) begin
        irq_timer <= mtime >= mtimecmp;
        if (!rst_n) begin
            mtime <= '0; mtimecmp <= '1; irq_software <= 1'b0; irq_timer <= 1'b0;
        end else begin
            mtime <= mtime + 1;
            if (sel && we) case (addr)
                16'h0000: irq_software    <= wdata[0];
                16'h4000: mtimecmp[31:0]  <= wdata;
                16'h4004: mtimecmp[63:32] <= wdata;
                16'hBFF8: mtime           <= {mtime[63:32], wdata};
                16'hBFFC: mtime           <= {wdata, mtime[31:0]};
                default: ;
            endcase
        end
        case (addr)
            16'h0000: rdata <= 32'(irq_software);
            16'h4000: rdata <= mtimecmp[31:0];
            16'h4004: rdata <= mtimecmp[63:32];
            16'hBFF8: rdata <= mtime[31:0];
            16'hBFFC: rdata <= mtime[63:32];
            default:  rdata <= '0;
        endcase
    end
endmodule
