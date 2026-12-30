// All four SPI modes and several speeds against a slave that follows the definition of the modes:
// data changes on one SCK edge and is taken on the other.
module tb_spi;
    logic clk = 0, rst_n = 0, sel = 0, we = 0, sck, mosi, cs_n, miso;
    always #5 clk = ~clk;
    logic [3:0] addr = 0; logic [31:0] wdata = 0, rdata;
    spi dut (.*);

    logic cpol = 0, cpha = 0;
    logic [7:0] out, got, answer, sent;
    int bits;
    // the slave: leading edge = away from CPOL
    always @(negedge cs_n) begin out = answer; bits = 0; if (!cpha) miso = out[7]; end
    always @(sck) if (!cs_n) begin
        if ((sck != cpol) == !cpha) begin got = {got[6:0], mosi}; bits++; end
        else begin
            if (!cpha) out = {out[6:0], 1'b0};
            miso = out[7];
            if (cpha) out = {out[6:0], 1'b0};
        end
    end

    task write(logic [3:0] a, logic [31:0] d);
        @(negedge clk); sel = 1; we = 1; addr = a; wdata = d; @(negedge clk); sel = 0; we = 0;
    endtask
    task read(logic [3:0] a, output logic [31:0] d);
        @(negedge clk); sel = 1; addr = a; @(negedge clk); sel = 0; d = rdata;
    endtask

    logic [31:0] r;
    int count = 0;
    initial begin
        miso = 0;
        repeat (3) @(negedge clk); rst_n = 1;
        for (int n = 0; n < 2000; n++) begin
            automatic int half = $urandom_range(0, 20);
            {cpha, cpol} = 2'(n);
            write(8, {14'b0, cpha, cpol, 16'(half)});
            repeat (3) @(negedge clk);
            answer = 8'($urandom); sent = 8'($urandom);
            write(12, 1);
            write(0, 32'(sent));
            do read(4, r); while (r[0]);
            write(12, 0);
            read(0, r);
            if (got != sent || r[7:0] != answer || bits != 8 || sck != cpol) begin
                $display("FAIL mode %0d half %0d: slave %h/%h master %h/%h bits %0d", {cpol, cpha}, half, got, sent, r[7:0], answer, bits);
                $finish;
            end
            count++;
        end
        $display("PASS %0d transfers in 4 modes", count);
        $finish;
    end
endmodule
