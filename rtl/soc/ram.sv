// Block RAM with byte enables; the content comes from the bitstream.
module ram #(
    parameter int WORDS    = 16384,
    parameter     INIT_FILE = ""
) (
    input  logic                     clk, valid,
    input  logic [$clog2(WORDS)-1:0] addr,
    input  logic [31:0]              wdata,
    input  logic [3:0]               wstrb,
    output logic [31:0]              rdata
);
    (* ram_style = "block" *) logic [31:0] mem [WORDS];
    initial if (INIT_FILE != "") $readmemh(INIT_FILE, mem);

    always_ff @(posedge clk) if (valid) begin
        rdata <= mem[addr];
        for (int i = 0; i < 4; i++) if (wstrb[i]) mem[addr][8*i +: 8] <= wdata[8*i +: 8];
    end
endmodule
