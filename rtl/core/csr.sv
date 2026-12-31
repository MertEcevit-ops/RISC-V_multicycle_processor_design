// Machine mode registers, traps and interrupts. There is no other privilege mode.
module csr
    import cpu_pkg::*;
(
    input  logic        clk, rst_n,

    input  logic        access,          // a CSR instruction is executed (one clock)
    input  logic [1:0]  op,              // 1 write, 2 set, 3 clear
    input  logic        write,           // it really writes
    input  logic [11:0] addr,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic        illegal,

    input  logic        trap, mret, retire,
    input  logic [31:0] trap_pc, trap_cause, trap_value,
    output logic [31:0] mtvec, mepc,

    input  logic        fp_dirty,        // a floating point register was written
    input  fflags_t     fp_flags,        // added to fflags
    output logic        fp_on,           // mstatus.FS is not "off"
    output logic [2:0]  frm,

    input  logic        irq_software, irq_timer, irq_external,
    output logic        irq,             // an interrupt is due
    output logic [31:0] irq_cause
);
    logic        mie, mpie;              // mstatus
    logic [1:0]  fs;                     // mstatus: 0 off, 1 initial, 2 clean, 3 dirty
    fflags_t     fflags;
    assign fp_on = fs != 0;
    logic [2:0]  enable, pending;        // external, timer, software
    logic [31:0] mscratch, mcause, mtval;
    logic [63:0] mcycle, minstret;

    assign pending   = {irq_external, irq_timer, irq_software};
    assign irq       = mie && |(enable & pending);
    assign irq_cause = enable[2] && pending[2] ? IRQ_EXTERNAL :
                       enable[0] && pending[0] ? IRQ_SOFTWARE : IRQ_TIMER;

    logic known;
    always_comb begin
        known = 1'b1;
        case (addr)
            12'h300: rdata = {fs == 3, 16'b0, fs, 2'b11, 3'b0, mpie, 3'b0, mie, 3'b0};
            12'h301: rdata = 32'h4000_112F;                                   // misa: RV32 IMAFDCB
            12'h001: begin rdata = 32'(fflags);        known = fp_on; end
            12'h002: begin rdata = 32'(frm);           known = fp_on; end
            12'h003: begin rdata = 32'({frm, fflags}); known = fp_on; end
            12'h304: rdata = {20'b0, enable[2],  3'b0, enable[1],  3'b0, enable[0],  3'b0};
            12'h344: rdata = {20'b0, pending[2], 3'b0, pending[1], 3'b0, pending[0], 3'b0};
            12'h305: rdata = mtvec;
            12'h340: rdata = mscratch;
            12'h341: rdata = mepc;
            12'h342: rdata = mcause;
            12'h343: rdata = mtval;
            12'hB00, 12'hC00: rdata = mcycle[31:0];
            12'hB80, 12'hC80: rdata = mcycle[63:32];
            12'hB02, 12'hC02: rdata = minstret[31:0];
            12'hB82, 12'hC82: rdata = minstret[63:32];
            12'h310, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: rdata = '0; // mstatush, IDs
            default: begin rdata = '0; known = 1'b0; end
        endcase
    end
    assign illegal = !known || (write && addr[11:10] == 2'b11);

    logic [31:0] next;
    logic        we;
    assign we   = access && write && !illegal;
    assign next = op == 1 ? wdata : op == 2 ? rdata | wdata : rdata & ~wdata;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mie <= 0; mpie <= 0; enable <= 0; fs <= 0; frm <= 0; fflags <= 0;
            mtvec <= 0; mepc <= 0; mscratch <= 0; mcause <= 0; mtval <= 0;
            mcycle <= 0; minstret <= 0;
        end else begin
            mcycle   <= mcycle + 1;
            minstret <= minstret + 64'(retire);
            fflags <= fflags | fp_flags;
            if (fp_dirty || fp_flags != 0) fs <= 2'd3;
            if (we) case (addr)
                12'h001: begin fflags <= next[4:0]; fs <= 2'd3; end
                12'h002: begin frm <= next[2:0];    fs <= 2'd3; end
                12'h003: begin {frm, fflags} <= next[7:0]; fs <= 2'd3; end
                12'h300: {fs, mpie, mie} <= {next[14:13], next[7], next[3]};
                12'h304: enable      <= {next[11], next[7], next[3]};
                12'h305: mtvec       <= {next[31:2], 2'b00};
                12'h340: mscratch    <= next;
                12'h341: mepc        <= {next[31:1], 1'b0};
                12'h342: mcause      <= next;
                12'h343: mtval       <= next;
                12'hB00: mcycle[31:0]    <= next;
                12'hB80: mcycle[63:32]   <= next;
                12'hB02: minstret        <= {minstret[63:32], next};
                12'hB82: minstret        <= {next, minstret[31:0]};
                default: ;
            endcase
            if (trap) begin
                {mpie, mie} <= {mie, 1'b0};
                mepc   <= trap_pc;
                mcause <= trap_cause;
                mtval  <= trap_value;
            end
            if (mret) {mpie, mie} <= {1'b1, mpie};
        end
    end
endmodule
