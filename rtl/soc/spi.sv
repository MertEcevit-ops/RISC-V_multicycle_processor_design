// SPI master, 8 bits, most significant bit first.
//   0x0 DATA    write: start    read: the byte that came in
//   0x4 STATUS  bit 0: busy
//   0x8 CONFIG  [15:0] clocks per half SCK period, [16] CPOL, [17] CPHA
//   0xC SELECT  bit 0: 1 pulls CS low
module spi (
    input  logic        clk, rst_n, sel,
    input  logic [3:0]  addr,
    input  logic [31:0] wdata,
    input  logic        we,
    output logic [31:0] rdata,
    output logic        sck, mosi, cs_n,
    input  logic        miso
);
    logic [15:0] half, count;
    logic        cpol, cpha, busy, meta, din;
    logic [4:0]  edges;              // SCK edges still to come
    logic [7:0]  shift;
    logic        leading;
    assign leading = !edges[0];      // 16 edges: the even counts are the first edge of a bit
    always_ff @(posedge clk) begin
        meta <= miso; din <= meta;
        if (!rst_n) begin
            half <= 50; cpol <= 0; cpha <= 0; busy <= 0; cs_n <= 1; sck <= 0; mosi <= 0;
            edges <= '0; count <= '0; shift <= '0;
        end else begin
            if (!busy) begin
                sck <= cpol;
                if (sel && we) case (addr)
                    0: begin
                        shift <= wdata[7:0]; busy <= 1; edges <= 16; count <= half;
                        if (!cpha) mosi <= wdata[7];
                    end
                    8:  {cpha, cpol, half} <= {wdata[17:16], wdata[15:0] < 4 ? 16'd4 : wdata[15:0]};
                    12: cs_n <= !wdata[0];
                    default: ;
                endcase
            end else if (count > 1) count <= count - 1;
            else begin
                count <= half;
                if (edges == 0) busy <= 0;
                else begin
                    sck   <= !sck;
                    edges <= edges - 1;
                    if (leading == !cpha) shift <= {shift[6:0], din};       // sample
                    else if (cpha || edges != 1) mosi <= shift[7];          // next bit
                end
            end
        end
        case (addr)
            0:       rdata <= 32'(shift);
            4:       rdata <= 32'(busy);
            8:       rdata <= {14'b0, cpha, cpol, half};
            default: rdata <= 32'(!cs_n);
        endcase
    end
endmodule
