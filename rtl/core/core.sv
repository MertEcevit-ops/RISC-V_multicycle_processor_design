// RV32I_Zicsr_Zifencei_Zbb, machine mode, several clocks per instruction:
//
//   FETCH    the address goes to the bus, or an interrupt is taken
//   DECODE   the instruction arrives; it is decoded and stored together with its two registers
//   EXECUTE  result, jump, store, CSR, trap; the address of a load goes to the bus
//   MEMORY   loads only: the data arrives
//
// The result goes to the register file one clock later, during the next FETCH; nobody reads it earlier.
// Three clocks for an instruction, four for a load. The bus always answers one clock after bus_valid.
module core
    import cpu_pkg::*;
#(
    parameter logic [31:0] RESET_PC = 32'h8000_0000
) (
    input  logic        clk, rst_n,

    output logic        bus_valid,
    output logic [31:0] bus_addr, bus_wdata,
    output logic [3:0]  bus_wstrb,       // 0 = read
    input  logic [31:0] bus_rdata,

    input  logic        irq_software, irq_timer, irq_external,

    // one clock for every completed instruction, for the test benches
    output logic        retire, retire_rd_we,
    output logic [31:0] retire_pc, retire_instr, retire_rd
);
    typedef enum logic [1:0] {FETCH, DECODE, EXECUTE, MEMORY} state_t;
    state_t      state;
    logic [31:0] pc, instr, a, b;

    // ---- registers -----------------------------------------------------------------------------
    logic [31:0] regs [32];
    logic        rd_we;
    logic [31:0] rd, result;
    initial for (int i = 0; i < 32; i++) regs[i] = '0;
    always_ff @(posedge clk) if (rd_we) regs[instr[11:7]] <= rd;

    // ---- execute -------------------------------------------------------------------------------
    ctrl_t       c, decoded;
    logic [2:0]  f3;
    logic [31:0] alu_y, target, pc4, csr_rdata, mtvec, mepc, irq_cause;
    logic        taken, redirect, csr_illegal, irq, misaligned;
    assign f3 = instr[14:12];

    decoder u_decoder (.instr(bus_rdata), .ctrl(decoded));
    alu     u_alu     (.a, .b(c.alu_imm ? c.imm : b), .op(c.alu_op), .y(alu_y));

    always_comb begin
        case (f3[2:1])
            2'b00:   taken = a == b;
            2'b10:   taken = $signed(a) < $signed(b);
            default: taken = a < b;
        endcase
        taken ^= f3[0];
    end
    assign pc4      = pc + 4;
    assign target   = (c.base_rs1 ? a : pc) + c.imm;   // jalr clears bit 0; bit 1 traps
    assign redirect = c.jump || (c.branch && taken);

    // ---- traps ---------------------------------------------------------------------------------
    logic        exception, trap;
    logic [31:0] cause, value;
    always_comb begin
        misaligned = (f3[1:0] == 1 && target[0]) || (f3[1:0] == 2 && target[1:0] != 0);
        exception  = 1'b1;
        cause      = EXC_ILLEGAL;
        value      = instr;
        if (c.illegal || (c.csr && csr_illegal)) ;
        else if (c.ecall)                      begin cause = EXC_ECALL_M;          value = '0; end
        else if (c.ebreak)                     begin cause = EXC_BREAKPOINT;       value = pc; end
        else if (redirect && target[1])        begin cause = EXC_FETCH_MISALIGNED; value = {target[31:1], 1'b0}; end
        else if (c.load  && misaligned)        begin cause = EXC_LOAD_MISALIGNED;  value = target; end
        else if (c.store && misaligned)        begin cause = EXC_STORE_MISALIGNED; value = target; end
        else exception = 1'b0;
        if (state == FETCH) begin cause = irq_cause; value = '0; end
    end
    assign trap = state == FETCH ? irq : state == EXECUTE && exception;

    logic go;    // the instruction in EXECUTE has no exception
    logic done;  // an instruction is complete
    assign go = state == EXECUTE && !exception;

    csr u_csr (
        .clk, .rst_n,
        .access(go && c.csr), .op(f3[1:0]), .write(f3[1:0] == 1 || instr[19:15] != 0),
        .addr(instr[31:20]), .wdata(f3[2] ? 32'(instr[19:15]) : a), .rdata(csr_rdata), .illegal(csr_illegal),
        .trap, .mret(go && c.mret), .retire(done),
        .trap_pc(pc), .trap_cause(cause), .trap_value(value), .mtvec, .mepc,
        .irq_software, .irq_timer, .irq_external, .irq, .irq_cause
    );

    // ---- bus -----------------------------------------------------------------------------------
    assign bus_valid = (state == FETCH && !irq) || (go && (c.load || c.store));
    assign bus_addr  = state == FETCH ? pc : target;
    assign bus_wdata = f3[1:0] == 0 ? {4{b[7:0]}} : f3[1:0] == 1 ? {2{b[15:0]}} : b;
    always_comb begin
        bus_wstrb = '0;
        if (go && c.store)
            case (f3[1:0])
                0:       bus_wstrb = 4'b0001 << target[1:0];
                1:       bus_wstrb = 4'b0011 << target[1:0];
                default: bus_wstrb = 4'b1111;
            endcase
    end

    logic [1:0]  offset;     // of the load
    logic [31:0] lane, loaded;
    always_comb begin
        lane = bus_rdata >> {offset, 3'b0};
        case (f3)
            0:       loaded = {{24{lane[7]}}, lane[7:0]};
            1:       loaded = {{16{lane[15]}}, lane[15:0]};
            4:       loaded = {24'b0, lane[7:0]};
            5:       loaded = {16'b0, lane[15:0]};
            default: loaded = lane;
        endcase
    end

    // ---- write back ----------------------------------------------------------------------------
    always_comb begin
        case (c.rd_src)
            RD_IMM:    result = c.imm;
            RD_TARGET: result = target;
            RD_PC4:    result = pc4;
            RD_LOAD:   result = loaded;
            RD_CSR:    result = csr_rdata;
            default:   result = alu_y;
        endcase
    end
    assign done = (go && !c.load) || state == MEMORY;
    always_ff @(posedge clk) begin
        rd           <= result;
        rd_we        <= rst_n && done && c.rd_we && instr[11:7] != 0;
        retire       <= rst_n && done;
        retire_pc    <= pc;
        retire_instr <= instr;
    end
    assign retire_rd    = rd;
    assign retire_rd_we = rd_we;

    // ---- state ---------------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= FETCH;
            pc    <= RESET_PC;
        end else begin
            case (state)
                FETCH: if (!irq) state <= DECODE;
                DECODE: begin
                    instr <= bus_rdata;
                    c     <= decoded;
                    a     <= regs[bus_rdata[19:15]];
                    b     <= regs[bus_rdata[24:20]];
                    state <= EXECUTE;
                end
                EXECUTE: begin
                    offset <= target[1:0];
                    state  <= go && c.load ? MEMORY : FETCH;
                    if (go) pc <= c.mret ? mepc : redirect ? {target[31:1], 1'b0} : pc4;
                end
                MEMORY: state <= FETCH;
            endcase
            if (trap) pc <= mtvec;
        end
    end
endmodule
