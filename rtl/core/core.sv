// RV32IMAFDC_Zicsr_Zifencei_Zba_Zbb_Zbs, machine mode, several clocks per instruction:
//
//   DECODE   waits for the next instruction from the fetch unit; it is decoded and stored together with its
//            registers, or an interrupt is taken
//   EXECUTE  result, jump, store, CSR, trap; the address of a load goes to the bus
//   MEMORY   the data of a load arrives; the second half of a double goes to the bus
//   MEMORY2  the second half of a double arrives
//   STORE2   the second half of a double is written
//   AMO      the new value of an atomic operation is calculated
//   AMO2     and written
//   WAIT     multiplication, division, floating point
//
// The result goes to the register file one clock later, during the next DECODE, which looks at it directly.
// Two clocks for simple instructions and stores, three for a load, four for a jump: the fetch unit starts again.
// The bus always answers one clock after bus_valid.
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
    output logic        retire, retire_rd_we, retire_frd_we,
    output logic [31:0] retire_pc, retire_instr, retire_rd,
    output logic [63:0] retire_frd
);
    typedef enum logic [2:0] {DECODE, EXECUTE, MEMORY, MEMORY2, STORE2, AMO, AMO2, WAIT} state_t;
    state_t      state;
    logic [31:0] pc, instr, raw, a, b;
    logic [63:0] fa, fb, fc;
    logic        compressed;

    // ---- instructions --------------------------------------------------------------------------
    logic        fetched, take, restart, fetch_bus_valid, data_state;
    logic [31:0] fetch_bus_addr, next_instr, next_raw;
    logic        next_compressed, irq, ready;
    ctrl_t       c, decoded;
    fetch u_fetch (.clk, .rst_n, .restart, .pc, .bus_free(!data_state), .bus_valid(fetch_bus_valid), .bus_addr(fetch_bus_addr),
                   .bus_rdata, .valid(fetched), .instr(next_instr), .raw(next_raw), .compressed(next_compressed), .take);
    decoder u_decoder (.instr(next_instr), .ctrl(decoded));
    assign ready = state == DECODE && !restart;
    assign take  = ready && fetched && !irq;

    // ---- registers -----------------------------------------------------------------------------
    logic [31:0] regs [32];
    logic [63:0] fregs [32];
    logic        rd_we, frd_we;
    logic [31:0] rd, result;
    logic [63:0] frd, fresult;
    initial for (int i = 0; i < 32; i++) begin regs[i] = '0; fregs[i] = '0; end
    always_ff @(posedge clk) begin
        if (rd_we)  regs[instr[11:7]]  <= rd;
        if (frd_we) fregs[instr[11:7]] <= frd;
    end
    function automatic logic [31:0] read(logic [4:0] n);
        return rd_we && n == instr[11:7] ? rd : regs[n];
    endfunction
    function automatic logic [63:0] fread(logic [4:0] n);
        return frd_we && n == instr[11:7] ? frd : fregs[n];
    endfunction

    // ---- execute -------------------------------------------------------------------------------
    logic [2:0]  f3, frm, rounding;
    logic [31:0] alu_y, target, link, csr_rdata, mtvec, mepc, irq_cause;
    logic        taken, redirect, csr_illegal, misaligned, fp_on;
    assign f3 = instr[14:12];

    alu u_alu (.a, .b(c.alu_imm ? c.imm : b), .op(c.alu_op), .y(alu_y));

    always_comb begin
        case (f3[2:1])
            2'b00:   taken = a == b;
            2'b10:   taken = $signed(a) < $signed(b);
            default: taken = a < b;
        endcase
        taken ^= f3[0];
    end
    assign link     = pc + (compressed ? 2 : 4);
    assign target   = (c.base_rs1 ? a : pc) + c.imm;   // jalr clears bit 0
    assign redirect = c.jump || (c.branch && taken);

    // ---- traps ---------------------------------------------------------------------------------
    logic        exception, trap;
    logic [31:0] cause, value;
    assign rounding = f3 == 7 ? frm : f3;
    always_comb begin
        misaligned = (f3[1:0] == 1 && target[0]) || (f3[1:0] == 2 && target[1:0] != 0) || (f3[1:0] == 3 && target[2:0] != 0);
        exception  = 1'b1;
        cause      = EXC_ILLEGAL;
        value      = raw;
        if (c.illegal || (c.csr && csr_illegal) || (c.fp && !fp_on) || (c.fp_round && rounding > 4)) ;
        else if (c.ecall)                          begin cause = EXC_ECALL_M;          value = '0; end
        else if (c.ebreak)                         begin cause = EXC_BREAKPOINT;       value = pc; end
        else if (c.load && misaligned)             begin cause = EXC_LOAD_MISALIGNED;  value = target; end
        else if ((c.store || c.amo) && misaligned) begin cause = EXC_STORE_MISALIGNED; value = target; end
        else exception = 1'b0;
        if (state == DECODE) begin cause = irq_cause; value = '0; end
    end
    assign trap = state == DECODE ? ready && irq : state == EXECUTE && exception;

    logic go;    // the instruction in EXECUTE has no exception
    logic done;  // an instruction is complete
    assign go = state == EXECUTE && !exception;

    logic        muldiv_done, fpu_done, wide;
    logic [31:0] muldiv_y;
    logic [63:0] fpu_y;
    fflags_t     fpu_flags;
    assign wide = c.fp && c.fp_double;                 // a load or store of 64 bits
    muldiv u_muldiv (.clk, .rst_n, .start(go && c.muldiv), .f3, .a, .b, .done(muldiv_done), .y(muldiv_y));
    fpu u_fpu (
        .clk, .rst_n, .start(go && c.fpu), .op(c.fpu_op), .to_double(c.fp_double), .from_double(c.fp_source_double),
        .rm(rounding), .f3, .is_unsigned(instr[20]),
        .negate_c(c.fpu_op == FPU_ADD ? instr[27] : c.fpu_op == FPU_FMA && instr[2]),    // instr[3:2]: madd, msub, nmsub, nmadd
        .negate_product(c.fpu_op == FPU_FMA && instr[3]),
        .a(fa), .b(fb), .c(fc), .integer_a(a), .done(fpu_done), .result(fpu_y), .flags(fpu_flags)
    );

    csr u_csr (
        .clk, .rst_n,
        .access(go && c.csr), .op(f3[1:0]), .write(f3[1:0] == 1 || instr[19:15] != 0),
        .addr(instr[31:20]), .wdata(f3[2] ? 32'(instr[19:15]) : a), .rdata(csr_rdata), .illegal(csr_illegal),
        .trap, .mret(go && c.mret), .retire(done),
        .trap_pc(pc), .trap_cause(cause), .trap_value(value), .mtvec, .mepc,
        .fp_dirty(done && c.frd_we), .fp_flags(state == WAIT && fpu_done ? fpu_flags : '0), .fp_on, .frm,
        .irq_software, .irq_timer, .irq_external, .irq, .irq_cause
    );

    // ---- LR and SC: one hart, so only the reservation itself has to be remembered ---------------
    logic        reserved, sc_ok;
    logic [29:0] reserved_addr;
    assign sc_ok = reserved && reserved_addr == a[31:2];
    always_ff @(posedge clk) begin
        if (!rst_n || trap || (go && c.sc)) reserved <= 1'b0;
        else if (go && c.lr) begin
            reserved      <= 1'b1;
            reserved_addr <= a[31:2];
        end
    end

    // ---- bus: data first, the fetch unit gets the rest -----------------------------------------
    logic [31:0] address;                // of the running access
    logic        data_valid;
    logic [1:0]  size;
    logic [31:0] store_data, combined;
    assign size       = c.fp ? 2'd2 : f3[1:0];
    assign data_state = (state == EXECUTE && (c.load || c.store || c.amo)) || (state == MEMORY && wide) ||
                        state == STORE2 || state == AMO2;
    assign data_valid = state != EXECUTE || (go && (!c.sc || sc_ok));
    assign bus_valid  = data_state ? data_valid : fetch_bus_valid;
    assign bus_addr   = !data_state ? fetch_bus_addr : state == EXECUTE ? target : {address[31:3], address[2] | wide, address[1:0]};
    always_comb begin
        store_data = state == AMO2 ? combined : state == STORE2 ? fb[63:32] : c.fp ? fb[31:0] : b;
        bus_wdata  = size == 0 ? {4{store_data[7:0]}} : size == 1 ? {2{store_data[15:0]}} : store_data;
        bus_wstrb  = '0;
        if (state == EXECUTE && c.store)
            case (size)
                0:       bus_wstrb = 4'b0001 << target[1:0];
                1:       bus_wstrb = 4'b0011 << target[1:0];
                default: bus_wstrb = 4'b1111;
            endcase
        if (state == STORE2 || state == AMO2) bus_wstrb = 4'b1111;
    end

    logic [31:0] lane, loaded, low;
    always_comb begin
        lane = bus_rdata >> {address[1:0], 3'b0};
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
        case (state)
            MEMORY:  result = loaded;
            AMO2:    result = a;         // the old value
            WAIT:    result = c.muldiv ? muldiv_y : fpu_y[31:0];
            default: case (c.rd_src)
                RD_IMM:    result = c.imm;
                RD_TARGET: result = target;
                RD_LINK:   result = link;
                RD_CSR:    result = csr_rdata;
                RD_SC:     result = 32'(!sc_ok);
                default:   result = alu_y;
            endcase
        endcase
        fresult = state == WAIT ? fpu_y : state == MEMORY2 ? {bus_rdata, low} : {32'hFFFF_FFFF, bus_rdata};
    end
    always_comb begin
        case (state)
            EXECUTE: done = go && !(c.load || c.amo || c.muldiv || c.fpu || (c.store && wide));
            MEMORY:  done = !wide && !c.amo;
            MEMORY2, STORE2, AMO2: done = 1'b1;
            WAIT:    done = muldiv_done || fpu_done;
            default: done = 1'b0;
        endcase
    end
    always_ff @(posedge clk) begin
        rd           <= result;
        frd          <= fresult;
        low          <= bus_rdata;
        combined     <= alu_y;
        rd_we        <= rst_n && done && c.rd_we && instr[11:7] != 0;
        frd_we       <= rst_n && done && c.frd_we;
        retire       <= rst_n && done;
        if (state == EXECUTE) retire_pc <= pc;
        retire_instr <= raw;
    end
    assign retire_rd     = rd;
    assign retire_rd_we  = rd_we;
    assign retire_frd    = frd;
    assign retire_frd_we = frd_we;

    // ---- state ---------------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (state == EXECUTE) address <= target;
        if (!rst_n) begin
            state   <= DECODE;
            pc      <= RESET_PC;
            restart <= 1'b1;
        end else begin
            restart <= 1'b0;
            case (state)
                DECODE: if (take) begin
                    instr      <= next_instr;
                    raw        <= next_raw;
                    compressed <= next_compressed;
                    c          <= decoded;
                    a          <= read(next_instr[19:15]);
                    b          <= read(next_instr[24:20]);
                    fa         <= fread(next_instr[19:15]);
                    fb         <= fread(next_instr[24:20]);
                    fc         <= fread(next_instr[31:27]);
                    state      <= EXECUTE;
                end
                EXECUTE:
                    if (go) begin
                        pc      <= c.mret ? mepc : redirect ? {target[31:1], 1'b0} : link;
                        restart <= c.mret || redirect || c.fence_i;
                        state   <= c.load || c.amo ? MEMORY : c.muldiv || c.fpu ? WAIT : c.store && wide ? STORE2 : DECODE;
                    end
                MEMORY: begin
                    if (c.amo) a <= bus_rdata;
                    state <= c.amo ? AMO : wide ? MEMORY2 : DECODE;
                end
                AMO:  state <= AMO2;
                WAIT: if (done) state <= DECODE;
                default: state <= DECODE;
            endcase
            if (trap) begin
                pc      <= mtvec;
                restart <= 1'b1;
                state   <= DECODE;
            end
        end
    end
endmodule
