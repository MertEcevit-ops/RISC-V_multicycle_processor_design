// The whole SoC with the real firmware: reads the UART like a PC would, presses a button, moves a
// switch, answers on SPI and measures PWM and heartbeat.
module tb_soc;
    localparam int BIT = 868;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic [3:0] led;
    logic [7:0] in = 0;
    logic [5:0] pwm;
    logic tx, rx = 1, sck, mosi, cs_n, miso;
    soc #(.RAM_WORDS(16384)) dut (.clk, .rst_n, .led, .in, .pwm, .uart_tx(tx), .uart_rx(rx),
                                  .spi_sck(sck), .spi_mosi(mosi), .spi_cs_n(cs_n), .spi_miso(miso));

    string hex, text = "";
    initial begin
        if (!$value$plusargs("hex=%s", hex)) $fatal(1, "no +hex");
        for (int i = 0; i < 16384; i++) dut.u_ram.mem[i] = 0;
        $readmemh(hex, dut.u_ram.mem);
    end

    // ---- PC side of the UART ----
    initial forever begin
        automatic byte c = 0;
        @(negedge tx);
        repeat (BIT / 2) @(posedge clk);
        for (int i = 0; i < 8; i++) begin repeat (BIT) @(posedge clk); c[i] = tx; end
        repeat (BIT) @(posedge clk);
        if (!tx) begin $display("FAIL stop bit"); $finish; end
        text = {text, string'(c)};
    end
    task send(byte c);
        rx = 0; repeat (BIT) @(posedge clk);
        for (int i = 0; i < 8; i++) begin rx = c[i]; repeat (BIT) @(posedge clk); end
        rx = 1; repeat (BIT) @(posedge clk);
    endtask

    // ---- SPI slave, mode 0: sends 3C, remembers what it got ----
    logic [7:0] spi_out = 8'h3C, spi_in = 0;
    assign miso = spi_out[7];
    always @(posedge sck) if (!cs_n) spi_in = {spi_in[6:0], mosi};
    always @(negedge sck) if (!cs_n) spi_out = {spi_out[6:0], 1'b0};

    function automatic bit seen(string s);
        for (int i = 0; i + s.len() <= text.len(); i++) if (text.substr(i, i + s.len() - 1) == s) return 1;
        return 0;
    endfunction
    int failed = 0;
    task check(bit ok, string what);
        $display("%s %s", ok ? "ok  " : "FAIL", what);
        if (!ok) failed++;
    endtask
    task wait_for(string s, int clocks);
        for (int i = 0; i < clocks / 1000 && !seen(s); i++) repeat (1000) @(posedge clk);
        check(seen(s), {"UART: ", s});
    endtask

    int high, duty;
    longint t0;
    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1;
        wait_for("RV32I + Zbb", 1_000_000);
        wait_for("crc ok", 2_000_000);
        wait_for("spi 3c", 500_000);
        check(spi_in == 8'hA5, "SPI: the slave got a5");

        send("h"); wait_for("<h>", 200_000);
        for (byte c = "a"; c <= "e"; c++) send(c);
        wait_for("<e>", 300_000);

        in[5] = 1; wait_for("button 1", 300_000); in[5] = 0;
        in[3] = 1; repeat (2000) @(posedge clk);
        check(led[3], "GPIO: switch 3 reaches LED 3");

        // one PWM period against the register value (the duty can move by one step in between)
        @(posedge clk iff dut.u_pwm.count == 0);
        duty = int'(dut.u_pwm.live[4]); high = 0;
        repeat (2048) begin @(posedge clk); high += int'(pwm[3]); end
        check(duty > 100 && high >= duty - 1 && high <= duty + 1, $sformatf("PWM: %0d of 2048 clocks high, register %0d", high, duty));

        @(led[0]); t0 = $time; @(led[0]);
        check(($time - t0) / 10 > 51_100_000 && ($time - t0) / 10 < 51_300_000, "timer: LED 0 changes every 512 ms");

        $display("%s", failed == 0 ? "PASS" : "FAILED");
        $finish;
    end
    initial begin #1_500_000_000; $display("FAIL too long, text so far:\n%s", text); $finish; end
endmodule
