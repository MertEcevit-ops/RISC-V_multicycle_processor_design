// The whole SoC with the real firmware: reads the UART like a PC would, presses a button, moves a
// switch, answers on SPI and measures PWM and heartbeat.
module tb_soc;
    localparam int BIT = 868;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic [3:0] led;
    logic [7:0] in = 0;
    logic [5:0] pwm;
    logic tck = 0, sel = 0, capture = 0, shift = 0, update = 0, tdi = 0, tdo;
    logic tx, rx = 1, sck, mosi, cs_n, miso;
    soc #(.RAM_WORDS(32768)) dut (.clk, .reset_n(rst_n), .led, .in, .pwm, .uart_tx(tx), .uart_rx(rx),
                                  .spi_sck(sck), .spi_mosi(mosi), .spi_cs_n(cs_n), .spi_miso(miso),
                                  .jtag_tck(tck), .jtag_sel(sel), .jtag_capture(capture), .jtag_shift(shift), .jtag_update(update),
                                  .jtag_tdi(tdi), .jtag_tdo(tdo));

    string hex, expected, typed, text = "";
    logic [31:0] program_words [32768];
    initial begin
        if (!$value$plusargs("hex=%s", hex)) $fatal(1, "no +hex");
        for (int i = 0; i < 32768; i++) begin dut.u_ram.mem[i] = 0; program_words[i] = 0; end
        $readmemh(hex, program_words);
    end

    // ---- JTAG side: loads the program, then is a second console ----
    logic [35:0] answer;
    string       console = "";
    task tck_cycle; #40 tck = 1; #40 tck = 0; endtask       // 12.5 MHz, faster than the real cable
    task scan(logic [3:0] op, logic [31:0] data);
        automatic logic [35:0] out = {op, data};
        sel = 1; capture = 1; tck_cycle(); capture = 0; shift = 1;
        for (int i = 0; i < 36; i++) begin tdi = out[i]; answer[i] = tdo; tck_cycle(); end
        shift = 0; tck_cycle(); update = 1; tck_cycle(); update = 0; tck_cycle();
        if (answer[35:32] == 4'hA && answer[8]) console = {console, string'(answer[7:0])};
    endtask
    task load(output int wrong);
        wrong = 0;
        scan(3, 1); scan(1, 32'h8000_0000);
        for (int i = 0; i < 1024; i++) scan(2, program_words[i]);
        scan(1, 32'h8000_0000); scan(5, 0);
        for (int i = 0; i < 1024; i++) begin
            scan(5, 0);
            if (answer != {4'hB, program_words[i]}) wrong++;
        end
        scan(3, 0);
    endtask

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

    // Zephyr switches the floating point unit on when its first instruction traps; other exceptions are never normal here
    int traps = 0;
    always @(negedge clk) if (rst_n && dut.u_core.trap && !dut.u_core.cause[31] && !(dut.u_core.c.fp && !dut.u_core.fp_on)) begin
        if (traps < 3) $display("exception %0d at %h, value %h", dut.u_core.cause, dut.u_core.pc, dut.u_core.value);
        traps++;
    end

    int high, duty, wrong;
    longint t0;
    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1;
        if ($value$plusargs("expect=%s", expected)) begin      // any other program: wait for one text
            rst_n = 0; repeat (5) @(negedge clk);
            dut.u_ram.mem = program_words;
            rst_n = 1;
            if ($value$plusargs("type=%s", typed)) begin       // answers a shell prompt first
                for (int i = 0; i < 20_000 && !seen("$ "); i++) repeat (1000) @(posedge clk);
                for (int i = 0; i < typed.len(); i++) send(typed[i]);
                send(8'h0D);
            end
            for (int i = 0; i < 130_000 && traps == 0 && !seen(expected); i++) repeat (1000) @(posedge clk);
            $display("%s\n%s", text, seen(expected) ? "PASS" : "FAIL");
            $finish;
        end
        load(wrong);
        check(wrong == 0 && program_words[1024] == 0, "JTAG: program loaded and read back");
        text = "";                              // whatever ran before
        wait_for("RV32IMAFDCB", 1_000_000);
        wait_for("crc ok", 2_000_000);
        wait_for("math ok", 200_000);
        wait_for("spi 3c", 500_000);
        check(spi_in == 8'hA5, "SPI: the slave got a5");

        send("h"); wait_for("<h>", 200_000);
        for (byte c = "a"; c <= "e"; c++) send(c);
        wait_for("<e>", 300_000);

        scan(4, "j"); wait_for("<j>", 200_000);
        for (int i = 0; i < 400; i++) scan(0, 0);
        check(console == text && text.len() > 50, "JTAG console shows the same text");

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
