// Core, memory and peripherals. Nothing in here depends on a board.
//   0x0200_0000 timer   0x1000_0000 gpio   0x1000_1000 uart   0x1000_2000 pwm   0x1000_3000 spi
//   0x8000_0000 ram     everything else reads 0
module soc #(
    parameter int RAM_WORDS    = 32768,
    parameter     RAM_FILE     = "",
    parameter int CLOCK_HZ     = 100_000_000,
    parameter int BAUD         = 115_200
) (
    input  logic       clk, reset_n,
    output logic [3:0] led,
    input  logic [7:0] in,          // buttons, switches
    output logic [5:0] pwm,
    output logic       uart_tx,
    input  logic       uart_rx,
    output logic       spi_sck, spi_mosi, spi_cs_n,
    input  logic       spi_miso,

    // user register of the FPGA's JTAG port, see jtag_bridge.sv
    input  logic       jtag_tck, jtag_sel, jtag_capture, jtag_shift, jtag_update, jtag_tdi,
    output logic       jtag_tdo
);
    logic        rst_n, hold;       // everything except the JTAG bridge waits while a program is loaded
    always_ff @(posedge clk) rst_n <= reset_n && !hold;

    logic        valid, we;
    logic [31:0] addr, wdata, rdata;
    logic [3:0]  wstrb;
    logic        irq_timer, irq_software, irq_gpio, irq_uart;

    core u_core (.clk, .rst_n, .bus_valid(valid), .bus_addr(addr), .bus_wdata(wdata), .bus_wstrb(wstrb), .bus_rdata(rdata),
                 .irq_software, .irq_timer, .irq_external(irq_gpio || irq_uart),
                 .retire(), .retire_rd_we(), .retire_frd_we(), .retire_frd(), .retire_pc(), .retire_instr(), .retire_rd());
    assign we = wstrb != 0;         // the registers of the peripherals take whole words only

    typedef enum logic [2:0] {NONE, RAM, TIMER, GPIO, UART, PWM, SPI} unit_t;
    unit_t unit, answer;
    always_comb begin
        unit = NONE;
        if (addr[31:28] == 4'h8)          unit = RAM;
        else if (addr[31:16] == 16'h0200) unit = TIMER;
        else case (addr[31:12])
            20'h10000: unit = GPIO;
            20'h10001: unit = UART;
            20'h10002: unit = PWM;
            20'h10003: unit = SPI;
            default: ;
        endcase
    end
    always_ff @(posedge clk) answer <= unit;

    logic        mem_valid, mem_we, out_valid, in_valid;
    logic [31:0] mem_addr, mem_wdata;
    logic [7:0]  out_char, in_char;
    logic [31:0] ram_rd, timer_rd, gpio_rd, uart_rd, pwm_rd, spi_rd;
    ram #(.WORDS(RAM_WORDS), .INIT_FILE(RAM_FILE)) u_ram (
        .clk, .valid(hold ? mem_valid : valid && unit == RAM),
        .addr(hold ? mem_addr[2 +: $clog2(RAM_WORDS)] : addr[2 +: $clog2(RAM_WORDS)]),
        .wdata(hold ? mem_wdata : wdata), .wstrb(hold ? {4{mem_we}} : wstrb), .rdata(ram_rd));
    jtag_bridge u_jtag (.tck(jtag_tck), .sel(jtag_sel), .capture(jtag_capture), .shift(jtag_shift), .update(jtag_update),
                        .tdi(jtag_tdi), .tdo(jtag_tdo), .clk, .rst_n(reset_n), .hold,
                        .mem_valid, .mem_we, .mem_addr, .mem_wdata, .mem_rdata(ram_rd), .out_valid, .out_char, .in_valid, .in_char);
    timer u_timer (.clk, .rst_n, .sel(valid && unit == TIMER), .addr(addr[15:0]), .wdata, .we, .rdata(timer_rd), .irq_timer, .irq_software);
    gpio  u_gpio  (.clk, .rst_n, .sel(valid && unit == GPIO), .addr(addr[3:0]), .wdata, .we, .rdata(gpio_rd), .irq(irq_gpio), .out(led), .in);
    uart #(.DIVIDER(16'((CLOCK_HZ + BAUD / 2) / BAUD))) u_uart (
        .clk, .rst_n, .sel(valid && unit == UART), .addr(addr[3:0]), .wdata, .we, .rdata(uart_rd), .irq(irq_uart),
        .out_valid, .out_char, .in_valid, .in_char, .tx(uart_tx), .rx(uart_rx));
    pwm   u_pwm   (.clk, .rst_n, .sel(valid && unit == PWM), .addr(addr[5:0]), .wdata, .we, .rdata(pwm_rd), .out(pwm));
    spi   u_spi   (.clk, .rst_n, .sel(valid && unit == SPI), .addr(addr[3:0]), .wdata, .we, .rdata(spi_rd),
                   .sck(spi_sck), .mosi(spi_mosi), .cs_n(spi_cs_n), .miso(spi_miso));

    always_comb begin
        case (answer)
            RAM:     rdata = ram_rd;
            TIMER:   rdata = timer_rd;
            GPIO:    rdata = gpio_rd;
            UART:    rdata = uart_rd;
            PWM:     rdata = pwm_rd;
            SPI:     rdata = spi_rd;
            default: rdata = '0;
        endcase
    end
endmodule
