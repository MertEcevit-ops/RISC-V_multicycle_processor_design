// Digilent Zybo Z7-20, programmable logic only (the ARM side is not used).
// The USB serial port of the board belongs to the ARM side, so the UART is on Pmod JE.
module zybo_z7_20 (
    input  logic       sysclk,              // 125 MHz
    input  logic [3:0] btn, sw,             // btn[3] = reset
    output logic [3:0] led,
    output logic       led5_r, led5_g, led5_b, led6_r, led6_g, led6_b,
    output logic       je_tx,               // JE2: to RXD of a USB serial adapter (3.3 V)
    input  logic       je_rx,               // JE3: from its TXD
    output logic       jc_cs, jc_mosi, jc_sck,  // Pmod JC, standard SPI order
    input  logic       jc_miso
);
    // 125 MHz * 8 / 10 = 100 MHz
    logic clk, clk_mmcm, feedback, locked;
    MMCME2_BASE #(.CLKIN1_PERIOD(8.0), .CLKFBOUT_MULT_F(8.0), .CLKOUT0_DIVIDE_F(10.0)) u_mmcm (
        .CLKIN1(sysclk), .CLKFBIN(feedback), .CLKFBOUT(feedback), .CLKFBOUTB(), .RST(1'b0), .PWRDWN(1'b0), .LOCKED(locked),
        .CLKOUT0(clk_mmcm), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
        .CLKOUT4(), .CLKOUT5(), .CLKOUT6());
    BUFG u_bufg (.I(clk_mmcm), .O(clk));

    (* ASYNC_REG = "TRUE" *) logic [3:0] reset_pipe = '0;
    logic reset_request;
    assign reset_request = btn[3] || !locked;
    always_ff @(posedge clk or posedge reset_request)
        if (reset_request) reset_pipe <= '0;
        else               reset_pipe <= {reset_pipe[2:0], 1'b1};

    logic tck, sel, capture, shift, update, tdi, tdo;
    BSCANE2 #(.JTAG_CHAIN(1)) u_bscan (
        .TCK(tck), .SEL(sel), .CAPTURE(capture), .SHIFT(shift), .UPDATE(update), .TDI(tdi), .TDO(tdo),
        .DRCK(), .RESET(), .RUNTEST(), .TMS());

    soc #(.RAM_WORDS(32768), .RAM_FILE("firmware.hex"), .CLOCK_HZ(100_000_000)) u_soc (
        .clk, .reset_n(reset_pipe[3]), .led, .in({1'b0, btn[2:0], sw}),
        .pwm({led6_b, led6_g, led6_r, led5_b, led5_g, led5_r}),
        .uart_tx(je_tx), .uart_rx(je_rx), .spi_sck(jc_sck), .spi_mosi(jc_mosi), .spi_cs_n(jc_cs), .spi_miso(jc_miso),
        .jtag_tck(tck), .jtag_sel(sel), .jtag_capture(capture), .jtag_shift(shift), .jtag_update(update), .jtag_tdi(tdi), .jtag_tdo(tdo));
endmodule
