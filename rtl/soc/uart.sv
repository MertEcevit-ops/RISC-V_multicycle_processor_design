// 8N1, 16 bytes of buffer in each direction.
//   0x0 DATA     write: send    read: next received byte (0 if there is none)
//   0x4 STATUS   0 byte received   1 room to send   2 still sending   3 a byte was lost (write 1 to clear)
//   0x8 DIVIDER  clocks per bit    0xC IRQ_ENABLE  bit 0: interrupt while STATUS.0 is set
module uart #(parameter logic [15:0] DIVIDER = 868) (
    input  logic        clk, rst_n, sel,
    input  logic [3:0]  addr,
    input  logic [31:0] wdata,
    input  logic        we,
    output logic [31:0] rdata,
    output logic        irq,
    output logic        tx,
    input  logic        rx
);
    logic [15:0] divider;
    logic        irq_enable, lost;

    // ---- send ----
    logic       tx_empty, tx_full, tx_pop;
    logic [7:0] tx_byte;
    logic [8:0] tx_shift;            // stop bit and data still to come
    logic [3:0] tx_left;             // bits still on the line
    logic [15:0] tx_count;
    fifo u_tx (.clk, .rst_n, .push(sel && we && addr == 0), .pop(tx_pop), .din(wdata[7:0]),
               .dout(tx_byte), .empty(tx_empty), .full(tx_full));
    assign tx_pop = tx_left == 0 && !tx_empty;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tx <= 1'b1; tx_left <= '0; tx_count <= '0; tx_shift <= '1;
        end else if (tx_pop) begin
            tx <= 1'b0; tx_shift <= {1'b1, tx_byte}; tx_left <= 10; tx_count <= divider - 1;
        end else if (tx_left != 0) begin
            if (tx_count != 0) tx_count <= tx_count - 1;
            else begin
                tx_count <= divider - 1;
                tx_left  <= tx_left - 1;
                {tx_shift, tx} <= {1'b1, tx_shift};
            end
        end
    end

    // ---- receive ----
    logic        rx_meta, rx_now, rx_empty, rx_full, rx_done;
    logic [7:0]  rx_shift, rx_byte;
    logic [3:0]  rx_left;
    logic [15:0] rx_count;
    fifo u_rx (.clk, .rst_n, .push(rx_done), .pop(sel && !we && addr == 0), .din(rx_shift),
               .dout(rx_byte), .empty(rx_empty), .full(rx_full));
    always_ff @(posedge clk) begin
        rx_meta <= rx; rx_now <= rx_meta;
        rx_done <= 1'b0;
        if (!rst_n) begin
            rx_left <= '0; rx_count <= '0; rx_meta <= 1'b1; rx_now <= 1'b1;
        end else if (rx_left == 0) begin
            if (!rx_now) begin rx_left <= 10; rx_count <= divider >> 1; end   // to the middle of the start bit
        end else if (rx_count != 0) rx_count <= rx_count - 1;
        else begin
            rx_count <= divider - 1;
            rx_left  <= rx_left - 1;
            if (rx_left == 10) begin if (rx_now) rx_left <= '0; end           // only a spike
            else if (rx_left == 1) rx_done <= rx_now;                         // no stop bit: dropped
            else rx_shift <= {rx_now, rx_shift[7:1]};
        end
    end

    assign irq = irq_enable && !rx_empty;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            divider <= DIVIDER; irq_enable <= 1'b0; lost <= 1'b0;
        end else begin
            if (sel && we && addr == 4 && wdata[3]) lost <= 1'b0;
            if (rx_done && rx_full) lost <= 1'b1;
            if (sel && we && addr == 8)  divider    <= wdata[15:0];
            if (sel && we && addr == 12) irq_enable <= wdata[0];
        end
        case (addr)
            0:       rdata <= rx_empty ? '0 : 32'(rx_byte);
            4:       rdata <= {28'b0, lost, tx_left != 0 || !tx_empty, !tx_full, !rx_empty};
            8:       rdata <= 32'(divider);
            default: rdata <= 32'(irq_enable);
        endcase
    end
endmodule
