package cpu_pkg;
    typedef enum logic [4:0] {
        ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND,
        // Zbb
        ALU_ANDN, ALU_ORN, ALU_XNOR, ALU_CLZ, ALU_CTZ, ALU_CPOP, ALU_MIN, ALU_MINU, ALU_MAX, ALU_MAXU,
        ALU_SEXTB, ALU_SEXTH, ALU_ZEXTH, ALU_ROL, ALU_ROR, ALU_ORCB, ALU_REV8
    } alu_op_t;

    // where the value for rd comes from
    typedef enum logic [2:0] {RD_ALU, RD_IMM, RD_TARGET, RD_PC4, RD_LOAD, RD_CSR} rd_src_t;

    typedef struct packed {
        logic        illegal;
        logic        rd_we;
        rd_src_t     rd_src;
        alu_op_t     alu_op;
        logic        alu_imm;    // second operand: immediate instead of rs2
        logic        base_rs1;   // target adder: rs1 + imm instead of pc + imm
        logic        branch, jump, load, store, csr;
        logic        ecall, ebreak, mret;
        logic [31:0] imm;
    } ctrl_t;

    // mcause
    localparam logic [31:0] EXC_FETCH_MISALIGNED = 0, EXC_ILLEGAL = 2, EXC_BREAKPOINT = 3,
                            EXC_LOAD_MISALIGNED = 4, EXC_STORE_MISALIGNED = 6, EXC_ECALL_M = 11,
                            IRQ_SOFTWARE = 32'h8000_0003, IRQ_TIMER = 32'h8000_0007,
                            IRQ_EXTERNAL = 32'h8000_000B;
endpackage
