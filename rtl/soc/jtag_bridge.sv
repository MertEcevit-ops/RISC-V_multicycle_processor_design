// Program loader and console over the JTAG user register of the FPGA, so one USB cable is enough.
//
// A scan has 36 bits, {command, data}:
//   0 nothing   1 set address   2 write word, address + 4   3 data[0]: hold the SoC in reset
//   4 data[7:0]: a character for the UART input              5 read word, address + 4
// The bits that come out were prepared after the scan before:
//   {4'hB, word} after command 5, otherwise {4'hA, held, 22'b0, valid, character of the UART output}
// Memory can be reached only while the SoC is held.
//
// Clocks: a command stands still in the TCK domain when its toggle arrives, and the answer is ready a
// few clk cycles later, long before the next capture (TCK is at most 1/8 of clk).
module jtag_bridge (
    input  logic        tck, sel, capture, shift, update, tdi,
    output logic        tdo,

    input  logic        clk, rst_n,
    output logic        hold,
    output logic        mem_valid, mem_we,
    output logic [31:0] mem_addr, mem_wdata,
    input  logic [31:0] mem_rdata,

    input  logic        out_valid,       // a character the program sends
    input  logic [7:0]  out_char,
    output logic        in_valid,        // a character for the program
    output logic [7:0]  in_char
);
    // ---- TCK ----
    logic [35:0] sr, command, answer;
    logic        toggle;                 // any start value will do
    assign tdo = sr[0];
    always_ff @(posedge tck) if (sel) begin
        if (capture)     sr <= answer;
        else if (shift)  sr <= {tdi, sr[35:1]};
        if (update) begin command <= sr; toggle <= !toggle; end
    end

    // ---- clk ----
    (* ASYNC_REG = "TRUE" *) logic [1:0] meta;
    logic       last, go, reading, ready;
    logic       empty, full;
    logic [7:0] char_out;
    logic [3:0] op;
    assign op = command[35:32];
    assign go = meta[1] != last;

    fifo #(.DEPTH(1024)) u_out (.clk, .rst_n(rst_n && !hold), .push(out_valid), .pop(go && op != 5),
                                .din(out_char), .dout(char_out), .empty, .full);

    assign mem_valid = go && (op == 2 || op == 5) && hold;
    assign mem_we    = op == 2;
    assign mem_wdata = command[31:0];
    assign in_valid  = go && op == 4;
    assign in_char   = command[7:0];

    always_ff @(posedge clk) begin
        meta <= {meta[0], toggle};
        last <= meta[1];
        ready   <= go;
        reading <= op == 5;
        if (!rst_n) begin
            hold <= 1'b0; mem_addr <= '0; answer <= {4'hA, 32'b0};
        end else begin
            if (go && op == 1) mem_addr <= command[31:0];
            if (mem_valid)     mem_addr <= mem_addr + 4;
            if (go && op == 3) hold <= command[0];
            if (go && op != 5)    answer <= {4'hA, hold, 22'b0, !empty, char_out};
            if (ready && reading) answer <= {4'hB, mem_rdata};
        end
    end
endmodule
