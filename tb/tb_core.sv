// Runs one program on the bare core with a memory.
//   +hex=FILE            program for address 0x8000_0000
//   +tohost=HEX          riscv-tests: the program ends by writing 1 (pass) or test*2+1 (fail) here
//   +trace=FILE +n=N     writes N completed instructions in the format of the Spike log, then ends
module tb_core;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic valid, retire, rd_we;
    logic [31:0] addr, wdata, rdata, pc, instr, rd;
    logic [3:0]  wstrb;
    core dut (.clk, .rst_n, .bus_valid(valid), .bus_addr(addr), .bus_wdata(wdata), .bus_wstrb(wstrb), .bus_rdata(rdata),
              .irq_software(1'b0), .irq_timer(1'b0), .irq_external(1'b0),
              .retire, .retire_rd_we(rd_we), .retire_pc(pc), .retire_instr(instr), .retire_rd(rd));

    logic [31:0] mem [65536];
    always_ff @(posedge clk) begin
        rdata <= 'x;                       // the core must take the data in the one clock where it is valid
        if (valid) begin
            rdata <= mem[addr[17:2]];
            for (int i = 0; i < 4; i++) if (wstrb[i]) mem[addr[17:2]][8*i +: 8] <= wdata[8*i +: 8];
        end
    end

    string hex, trace;
    int    tohost = 0, left = 0, f = 0, clocks = 0, count = 0;
    initial begin
        for (int i = 0; i < 65536; i++) mem[i] = 0;
        if (!$value$plusargs("hex=%s", hex)) $fatal(1, "no +hex");
        $readmemh(hex, mem);
        void'($value$plusargs("tohost=%h", tohost));
        void'($value$plusargs("n=%d", left));
        if ($value$plusargs("trace=%s", trace)) f = $fopen(trace, "w");
        repeat (3) @(negedge clk);
        rst_n = 1;
    end

    always @(negedge clk) if (rst_n) begin
        clocks++;
        if (retire) begin
            count++;
            if (f != 0) begin
                $fwrite(f, "0x%08h (0x%08h)", pc, instr);
                if (rd_we && instr[11:7] < 10) $fwrite(f, " x%0d  0x%08h", instr[11:7], rd);
                else if (rd_we)                $fwrite(f, " x%0d 0x%08h", instr[11:7], rd);
                $fwrite(f, "\n");
                left--;
                if (left == 0) begin $fclose(f); $display("DONE %0d instructions, %0d clocks", count, clocks); $finish; end
            end
        end
        if (tohost != 0 && valid && wstrb != 0 && addr == 32'(tohost)) begin
            if (wdata == 1) $display("PASS %0d instructions, %0d clocks", count, clocks);
            else            $display("FAIL test %0d", wdata >> 1);
            $finish;
        end
        if (clocks > 400_000) begin $display("FAIL no end, pc %h", pc); $finish; end
    end
endmodule
