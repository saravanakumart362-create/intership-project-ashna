`timescale 1ns/1ps
`default_nettype none
// -----------------------------------------------------------------------------
// tb_soc.v - System testbench: runs a program on the complete SoC
//
// Plusargs
//   +imem=<file>        instruction memory image ($readmemh format, required)
//   +dmem=<file>        data memory image (optional)
//   +max_cycles=<n>     timeout (default 5,000,000)
//   +vcd                dump waveforms to tb_soc.vcd
//
// The program ends by writing to SIM CTRL (0x2000_0F00):
//   1                 -> PASS
//   (n << 1) | 1      -> FAIL in test n
// Characters sent by the UART are decoded from the serial line and printed.
// -----------------------------------------------------------------------------
module tb_soc;
    localparam integer UART_DIV = 8;     // fast UART for simulation
    parameter  integer CRC_BPC  = 4;     // override with iverilog -Ptb_soc.CRC_BPC=n

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #10 clk = ~clk;               // 50 MHz

    wire        uart_tx;
    wire [15:0] leds;
    wire        sim_done;
    wire [31:0] sim_code;

    soc #(.UART_DIV(UART_DIV), .CRC_BPC(CRC_BPC)) dut (
        .clk      (clk),
        .rst      (rst),
        .gpio_in  (16'h00A5),
        .gpio_out (leds),
        .uart_tx  (uart_tx),
        .sim_done (sim_done),
        .sim_code (sim_code)
    );

    reg [8*512-1:0] imem_file, dmem_file;
    integer max_cycles;
    integer cycles = 0;

    initial begin
        if (!$value$plusargs("imem=%s", imem_file)) begin
            $display("ERROR: +imem=<file> is required");
            $finish;
        end
        $readmemh(imem_file, dut.u_imem.mem);
        if ($value$plusargs("dmem=%s", dmem_file))
            $readmemh(dmem_file, dut.u_dmem.mem);
        if (!$value$plusargs("max_cycles=%d", max_cycles))
            max_cycles = 5000000;
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_soc.vcd");
            $dumpvars(0, tb_soc);
        end
        repeat (5) @(posedge clk);
        rst = 1'b0;
    end

    // ---- UART receiver model ------------------------------------------------
    integer    bit_i;
    reg [7:0]  rx_byte;
    initial begin
        @(negedge rst);
        forever begin
            @(negedge uart_tx);                          // start bit
            repeat (UART_DIV / 2) @(posedge clk);        // middle of start bit
            for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                repeat (UART_DIV) @(posedge clk);
                rx_byte[bit_i] = uart_tx;
            end
            repeat (UART_DIV) @(posedge clk);            // stop bit
            $write("%c", rx_byte);
            $fflush;
        end
    end

    // ---- End of test / timeout ---------------------------------------------
    always @(posedge clk) begin
        if (!rst) begin
            cycles <= cycles + 1;
            if (sim_done) begin
                repeat (UART_DIV * 12) @(posedge clk);   // let the last character finish
                if (sim_code == 32'd1)
                    $display("TB_RESULT: PASS cycles=%0d instret=%0d",
                             dut.cycle_cnt, dut.instret_cnt);
                else
                    $display("TB_RESULT: FAIL test=%0d (code 0x%h) cycles=%0d",
                             sim_code >> 1, sim_code, dut.cycle_cnt);
                $finish;
            end
            if (cycles >= max_cycles) begin
                $display("TB_RESULT: TIMEOUT after %0d cycles (pc_f=0x%h)",
                         cycles, dut.u_core.pc_f);
                $finish;
            end
        end
    end
endmodule
`default_nettype wire
