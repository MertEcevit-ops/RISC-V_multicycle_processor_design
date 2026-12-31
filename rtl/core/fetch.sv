// Reads the program ahead of the core whenever the bus is free, and hands out one instruction at a time,
// 16 bit instructions already expanded. Up to four half words wait here.
module fetch (
    input  logic        clk, rst_n,

    input  logic        restart,         // forget everything, go on at pc
    input  logic [31:0] pc,

    input  logic        bus_free,
    output logic        bus_valid,
    output logic [31:0] bus_addr,
    input  logic [31:0] bus_rdata,       // one clock later

    output logic        valid,           // not to be used in the clock of restart
    output logic [31:0] instr, raw,      // expanded; as in the memory, for mtval
    output logic        compressed,
    input  logic        take
);
    logic [29:0] next;                   // word address of the next read
    logic        skip;                   // the first word after a jump into its upper half
    logic        arriving, arriving_skip;

    logic [63:0] queue, stream;
    logic [2:0]  count, available, used;  // in half words
    logic [31:0] expanded, word;
    logic [1:0]  words;
    always_comb begin
        words     = !arriving ? 2'd0 : arriving_skip ? 2'd1 : 2'd2;
        word      = arriving_skip ? {16'b0, bus_rdata[31:16]} : bus_rdata;
        available = count + 3'(words);
        case (count)
            0:       stream = {32'b0, word};
            1:       stream = {16'b0, word, queue[15:0]};
            2:       stream = {word, queue[31:0]};
            default: stream = queue;            // no read is under way with three or four waiting
        endcase
    end

    logic is_short, load;
    assign is_short = stream[1:0] != 2'b11;
    assign load     = (!valid || take) && available >= (is_short ? 3'd1 : 3'd2);
    assign used     = !load ? 3'd0 : is_short ? 3'd1 : 3'd2;
    expander u_expander (.c(stream[15:0]), .y(expanded));

    // a read is started only if its two half words have room whatever the core does until they arrive
    assign bus_valid = bus_free && (restart || available <= 2);
    assign bus_addr  = {restart ? pc[31:2] : next, 2'b00};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            {valid, arriving, arriving_skip, skip} <= '0;
            count <= '0;
            next  <= '0;
        end else begin
            arriving <= bus_valid;
            if (bus_valid) begin
                next          <= bus_addr[31:2] + 1;
                arriving_skip <= restart ? pc[1] : skip;
                skip          <= 1'b0;
            end else if (restart) begin
                next <= pc[31:2];
                skip <= pc[1];
            end
            if (restart) begin
                count <= '0;
                valid <= 1'b0;
            end else begin
                count <= available - used;
                valid <= load || (valid && !take);
            end
        end
        queue <= stream >> {used, 4'b0};
        if (!valid || take) begin
            instr      <= is_short ? expanded : stream[31:0];
            raw        <= is_short ? {16'b0, stream[15:0]} : stream[31:0];
            compressed <= is_short;
        end
    end
endmodule
