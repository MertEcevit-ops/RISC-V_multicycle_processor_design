// C extension: turns a 16 bit instruction of RV32FDC into the 32 bit instruction with the same meaning.
// Reserved codes become 0, which is an illegal instruction.
module expander (
    input  logic [15:0] c,
    output logic [31:0] y
);
    localparam logic [6:0] LOAD = 7'h03, LOAD_FP = 7'h07, OP_IMM = 7'h13, STORE = 7'h23, STORE_FP = 7'h27,
                           OP = 7'h33, LUI = 7'h37, BRANCH = 7'h63, JALR = 7'h67, JAL = 7'h6F;
    localparam logic [4:0] X0 = 0, RA = 1, SP = 2;

    logic [4:0]  rd, rs2, rd_, rs2_;     // names with _ : the three bit fields, x8 to x15
    logic [11:0] imm, addi4spn, addi16sp, lw, ld, lwsp, ldsp, swsp, sdsp;
    logic [20:0] j;
    logic [12:0] b;
    assign rd   = c[11:7];
    assign rs2  = c[6:2];
    assign rd_  = {2'b01, c[9:7]};
    assign rs2_ = {2'b01, c[4:2]};
    assign imm      = {{7{c[12]}}, c[6:2]};
    assign addi4spn = {2'b0, c[10:7], c[12:11], c[5], c[6], 2'b0};
    assign addi16sp = {{3{c[12]}}, c[4:3], c[5], c[2], c[6], 4'b0};
    assign lw       = {5'b0, c[5], c[12:10], c[6], 2'b0};
    assign ld       = {4'b0, c[6:5], c[12:10], 3'b0};
    assign lwsp     = {4'b0, c[3:2], c[12], c[6:4], 2'b0};
    assign ldsp     = {3'b0, c[4:2], c[12], c[6:5], 3'b0};
    assign swsp     = {4'b0, c[8:7], c[12:9], 2'b0};
    assign sdsp     = {3'b0, c[9:7], c[12:10], 3'b0};
    assign j        = {{10{c[12]}}, c[8], c[10:9], c[6], c[7], c[2], c[11], c[5:3], 1'b0};
    assign b        = {{5{c[12]}}, c[6:5], c[2], c[11:10], c[4:3], 1'b0};

    function automatic logic [31:0] store(logic [11:0] offset, logic [4:0] data, base, logic [2:0] f3, logic [6:0] opcode);
        return {offset[11:5], data, base, f3, offset[4:0], opcode};
    endfunction

    always_comb begin
        y = '0;
        case ({c[1:0], c[15:13]})
            5'b00_000: if (addi4spn != 0) y = {addi4spn, SP, 3'd0, rs2_, OP_IMM};
            5'b00_001: y = {ld, rd_, 3'd3, rs2_, LOAD_FP};
            5'b00_010: y = {lw, rd_, 3'd2, rs2_, LOAD};
            5'b00_011: y = {lw, rd_, 3'd2, rs2_, LOAD_FP};
            5'b00_101: y = store(ld, rs2_, rd_, 3'd3, STORE_FP);
            5'b00_110: y = store(lw, rs2_, rd_, 3'd2, STORE);
            5'b00_111: y = store(lw, rs2_, rd_, 3'd2, STORE_FP);

            5'b01_000: y = {imm, rd, 3'd0, rd, OP_IMM};                                            // addi, nop
            5'b01_001: y = {j[20], j[10:1], j[11], j[19:12], RA, JAL};
            5'b01_101: y = {j[20], j[10:1], j[11], j[19:12], X0, JAL};
            5'b01_010: y = {imm, X0, 3'd0, rd, OP_IMM};                                            // li
            5'b01_011: if ({c[12], c[6:2]} != 0)
                           y = rd == SP ? {addi16sp, SP, 3'd0, SP, OP_IMM} : {{15{c[12]}}, c[6:2], rd, LUI};
            5'b01_100: case (c[11:10])
                           0: if (!c[12]) y = {7'h00, c[6:2], rd_, 3'd5, rd_, OP_IMM};             // srli
                           1: if (!c[12]) y = {7'h20, c[6:2], rd_, 3'd5, rd_, OP_IMM};             // srai
                           2: y = {imm, rd_, 3'd7, rd_, OP_IMM};                                   // andi
                           default: if (!c[12]) case (c[6:5])
                               0: y = {7'h20, rs2_, rd_, 3'd0, rd_, OP};                           // sub
                               1: y = {7'h00, rs2_, rd_, 3'd4, rd_, OP};                           // xor
                               2: y = {7'h00, rs2_, rd_, 3'd6, rd_, OP};                           // or
                               default: y = {7'h00, rs2_, rd_, 3'd7, rd_, OP};                     // and
                           endcase
                       endcase
            5'b01_110, 5'b01_111: y = {b[12], b[10:5], X0, rd_, 2'b00, c[13], b[4:1], b[11], BRANCH};  // beqz, bnez

            5'b10_000: if (!c[12]) y = {7'h00, c[6:2], rd, 3'd1, rd, OP_IMM};                      // slli
            5'b10_001: y = {ldsp, SP, 3'd3, rd, LOAD_FP};
            5'b10_010: if (rd != 0) y = {lwsp, SP, 3'd2, rd, LOAD};
            5'b10_011: y = {lwsp, SP, 3'd2, rd, LOAD_FP};
            5'b10_100:
                if (rs2 != 0)            y = {7'h00, rs2, c[12] ? rd : X0, 3'd0, rd, OP};          // add, mv
                else if (rd != 0)        y = {12'b0, rd, 3'd0, 4'b0, c[12], JALR};                 // jalr, jr
                else if (c[12])          y = 32'h0010_0073;                                        // ebreak
            5'b10_101: y = store(sdsp, rs2, SP, 3'd3, STORE_FP);
            5'b10_110: y = store(swsp, rs2, SP, 3'd2, STORE);
            5'b10_111: y = store(swsp, rs2, SP, 3'd2, STORE_FP);
            default: ;
        endcase
    end
endmodule
