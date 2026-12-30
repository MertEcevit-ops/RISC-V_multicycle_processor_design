// RV32I, Zicsr, Zifencei, Zbb and mret/wfi. Everything else is reported as illegal.
module decoder
    import cpu_pkg::*;
(
    input  logic [31:0] instr,
    output ctrl_t       ctrl
);
    logic [2:0] f3;
    logic [6:0] f7;
    logic [4:0] rs2;
    logic       is_reg;
    assign f3  = instr[14:12];
    assign f7  = instr[31:25];
    assign rs2 = instr[24:20];
    assign is_reg = instr[5];

    logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;
    assign imm_i = {{20{instr[31]}}, instr[31:20]};
    assign imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    assign imm_b = {{20{instr[31]}}, instr[7], instr[30:25], instr[11:8], 1'b0};
    assign imm_u = {instr[31:12], 12'b0};
    assign imm_j = {{12{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};

    always_comb begin
        ctrl     = '0;
        ctrl.imm = imm_i;
        case (instr[6:0])
            7'b0110111: begin ctrl.rd_we = 1; ctrl.rd_src = RD_IMM;    ctrl.imm = imm_u; end        // lui
            7'b0010111: begin ctrl.rd_we = 1; ctrl.rd_src = RD_TARGET; ctrl.imm = imm_u; end        // auipc
            7'b1101111: begin ctrl.rd_we = 1; ctrl.rd_src = RD_PC4; ctrl.jump = 1; ctrl.imm = imm_j; end  // jal
            7'b1100111: begin                                                                        // jalr
                ctrl.rd_we = 1; ctrl.rd_src = RD_PC4; ctrl.jump = 1; ctrl.base_rs1 = 1;
                ctrl.illegal = f3 != 0;
            end
            7'b1100011: begin ctrl.branch = 1; ctrl.imm = imm_b; ctrl.illegal = f3[2:1] == 2'b01; end
            7'b0000011: begin
                ctrl.rd_we = 1; ctrl.rd_src = RD_LOAD; ctrl.load = 1; ctrl.base_rs1 = 1;
                ctrl.illegal = f3 == 3 || f3 >= 6;
            end
            7'b0100011: begin ctrl.store = 1; ctrl.base_rs1 = 1; ctrl.imm = imm_s; ctrl.illegal = f3 > 2; end
            7'b0001111: ctrl.illegal = f3 > 1;   // fence, fence.i: one memory, no cache, nothing to do

            7'b0010011, 7'b0110011: begin
                ctrl.rd_we   = 1;
                ctrl.alu_imm = !is_reg;
                case (f3)
                    0: ctrl.alu_op = ALU_ADD;
                    1: ctrl.alu_op = ALU_SLL;
                    2: ctrl.alu_op = ALU_SLT;
                    3: ctrl.alu_op = ALU_SLTU;
                    4: ctrl.alu_op = ALU_XOR;
                    5: ctrl.alu_op = ALU_SRL;
                    6: ctrl.alu_op = ALU_OR;
                    default: ctrl.alu_op = ALU_AND;
                endcase
                // without a funct7 the immediate instructions are complete, except for the shifts
                if (is_reg || f3 == 1 || f3 == 5) begin
                    case ({f7, f3})
                        {7'h00, f3}: ;
                        {7'h20, 3'd5}: ctrl.alu_op = ALU_SRA;
                        {7'h30, 3'd5}: ctrl.alu_op = ALU_ROR;
                        {7'h20, 3'd0}: ctrl.alu_op = ALU_SUB;
                        {7'h20, 3'd4}: ctrl.alu_op = ALU_XNOR;
                        {7'h20, 3'd6}: ctrl.alu_op = ALU_ORN;
                        {7'h20, 3'd7}: ctrl.alu_op = ALU_ANDN;
                        {7'h05, 3'd4}: ctrl.alu_op = ALU_MIN;
                        {7'h05, 3'd5}: begin ctrl.alu_op = ALU_MINU; ctrl.illegal = !is_reg; end
                        {7'h05, 3'd6}: ctrl.alu_op = ALU_MAX;
                        {7'h05, 3'd7}: ctrl.alu_op = ALU_MAXU;
                        {7'h04, 3'd4}: begin ctrl.alu_op = ALU_ZEXTH; ctrl.illegal = rs2 != 0; end
                        {7'h30, 3'd1}:
                            if (is_reg) ctrl.alu_op = ALU_ROL;
                            else case (rs2)
                                0: ctrl.alu_op = ALU_CLZ;
                                1: ctrl.alu_op = ALU_CTZ;
                                2: ctrl.alu_op = ALU_CPOP;
                                4: ctrl.alu_op = ALU_SEXTB;
                                5: ctrl.alu_op = ALU_SEXTH;
                                default: ctrl.illegal = 1;
                            endcase
                        {7'h14, 3'd5}: begin ctrl.alu_op = ALU_ORCB; ctrl.illegal = is_reg || rs2 != 7;  end
                        {7'h34, 3'd5}: begin ctrl.alu_op = ALU_REV8; ctrl.illegal = is_reg || rs2 != 24; end
                        default: ctrl.illegal = 1;
                    endcase
                end
            end

            7'b1110011:
                if (f3 == 0) case (instr[31:7])
                    {12'h000, 13'b0}: ctrl.ecall  = 1;
                    {12'h001, 13'b0}: ctrl.ebreak = 1;
                    {12'h302, 13'b0}: ctrl.mret   = 1;
                    {12'h105, 13'b0}: ;                 // wfi: allowed to return at once
                    default: ctrl.illegal = 1;
                endcase else begin
                    ctrl.csr = 1; ctrl.rd_we = 1; ctrl.rd_src = RD_CSR;
                    ctrl.illegal = f3 == 4;
                end
            default: ctrl.illegal = 1;
        endcase
    end
endmodule
