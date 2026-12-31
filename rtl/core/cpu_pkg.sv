package cpu_pkg;
    typedef enum logic [5:0] {
        ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND,
        ALU_B,       // second operand (amoswap)
        // Zbb
        ALU_ANDN, ALU_ORN, ALU_XNOR, ALU_CLZ, ALU_CTZ, ALU_CPOP, ALU_MIN, ALU_MINU, ALU_MAX, ALU_MAXU,
        ALU_SEXTB, ALU_SEXTH, ALU_ZEXTH, ALU_ROL, ALU_ROR, ALU_ORCB, ALU_REV8,
        // Zba, Zbs
        ALU_SH1ADD, ALU_SH2ADD, ALU_SH3ADD, ALU_BCLR, ALU_BEXT, ALU_BINV, ALU_BSET
    } alu_op_t;

    typedef enum logic [3:0] {
        FPU_ADD,     // rs1 + rs2, rs1 - rs2
        FPU_MUL,
        FPU_FMA,     // the four fused operations
        FPU_DIV, FPU_SQRT,
        FPU_SGNJ, FPU_MINMAX, FPU_CMP, FPU_CLASS,
        FPU_TO_INT, FPU_FROM_INT,
        FPU_CVT,     // single <-> double
        FPU_MV_X, FPU_MV_F
    } fpu_op_t;

    // where the value for rd comes from
    typedef enum logic [2:0] {RD_ALU, RD_IMM, RD_TARGET, RD_LINK, RD_CSR, RD_SC} rd_src_t;

    typedef struct packed {
        logic        illegal;
        logic        rd_we;
        rd_src_t     rd_src;
        alu_op_t     alu_op;
        logic        alu_imm;    // second operand: immediate instead of rs2
        logic        base_rs1;   // target adder: rs1 + imm instead of pc + imm
        logic        branch, jump, load, store, csr;
        logic        ecall, ebreak, mret, fence_i;
        logic        muldiv;
        logic        amo, lr, sc;  // amo: load, calculate, store; lr is a load too, sc a store
        logic        fp;           // needs the floating point unit switched on (mstatus.FS)
        logic        fpu;          // calculated by the FPU
        logic        fp_double;    // format of the result, or of a load or store
        logic        fp_source_double;   // format of the operands
        logic        fp_round;     // the rm field is a rounding mode
        logic        frd_we;       // the result goes to a floating point register
        fpu_op_t     fpu_op;
        logic [31:0] imm;
    } ctrl_t;

    // fflags
    typedef struct packed {logic nv, dz, of, uf, nx;} fflags_t;

    // mcause
    localparam logic [31:0] EXC_ILLEGAL = 2, EXC_BREAKPOINT = 3,
                            EXC_LOAD_MISALIGNED = 4, EXC_STORE_MISALIGNED = 6, EXC_ECALL_M = 11,
                            IRQ_SOFTWARE = 32'h8000_0003, IRQ_TIMER = 32'h8000_0007,
                            IRQ_EXTERNAL = 32'h8000_000B;
endpackage
