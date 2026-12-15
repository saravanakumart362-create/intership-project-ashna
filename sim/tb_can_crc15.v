`timescale 1ns/1ps
`default_nettype none
// -----------------------------------------------------------------------------
// tb_can_crc15.v - Self-checking unit test for the CAN CRC-15 accelerator
//
//  1. Known-answer test: CRC-15/CAN of ASCII "123456789" is 0x059E.
//  2. 2000 random sequences of random length chunks (1..32 bits), compared
//     against a bit-serial reference model written directly from the
//     CAN specification.
// -----------------------------------------------------------------------------
module tb_can_crc15;
    parameter integer BPC = 4;   // bits per cycle of the unit under test
    reg         clk = 1'b0;
    reg         rst = 1'b1;
    reg         clear = 1'b0;
    reg         start = 1'b0;
    reg  [5:0]  nbits = 6'd8;
    reg  [31:0] data  = 32'd0;
    wire        busy;
    wire [14:0] crc;

    always #5 clk = ~clk;

    can_crc15 #(.BITS_PER_CYCLE(BPC)) dut (
        .clk(clk), .rst(rst), .clear(clear), .start(start),
        .nbits(nbits), .data(data), .busy(busy), .crc(crc)
    );

    // Reference model: one bit at a time, exactly as in ISO 11898-1
    function [14:0] ref_crc;
        input [14:0] crc_in;
        input [31:0] value;
        input integer n;
        integer k;
        reg [14:0] c;
        reg nxt;
        begin
            c = crc_in;
            for (k = n - 1; k >= 0; k = k - 1) begin
                nxt = value[k] ^ c[14];
                c   = {c[13:0], 1'b0};
                if (nxt) c = c ^ 15'h4599;
            end
            ref_crc = c;
        end
    endfunction

    task do_clear;
        begin
            @(negedge clk); clear = 1'b1;
            @(negedge clk); clear = 1'b0;
        end
    endtask

    task feed;
        input [31:0] value;
        input integer n;
        begin
            @(negedge clk);
            nbits = n[5:0];
            data  = (n >= 32) ? value : (value << (32 - n));   // left-align
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;
            while (busy) @(negedge clk);
        end
    endtask

    integer errors = 0;
    integer t, j, n, chunks;
    reg [14:0] expected;
    reg [31:0] value;
    reg [8*9-1:0] text;

    initial begin
        repeat (3) @(negedge clk);
        rst = 1'b0;

        // ---- 1. Known-answer test ------------------------------------------
        do_clear;
        text = "123456789";
        for (j = 8; j >= 0; j = j - 1)
            feed({24'd0, text[j*8 +: 8]}, 8);
        if (crc !== 15'h059E) begin
            $display("FAIL known-answer: got 0x%h, expected 0x059E", crc);
            errors = errors + 1;
        end else begin
            $display("PASS known-answer: CRC-15/CAN(\"123456789\") = 0x%h", crc);
        end

        // ---- 2. Random chunks vs. reference model ---------------------------
        for (t = 0; t < 2000; t = t + 1) begin
            do_clear;
            expected = 15'd0;
            chunks   = 1 + ($unsigned($random) % 6);
            for (j = 0; j < chunks; j = j + 1) begin
                n     = 1 + ($unsigned($random) % 32);
                value = $random;
                if (n < 32) value = value & ((32'd1 << n) - 1);
                expected = ref_crc(expected, value, n);
                feed(value, n);
            end
            if (crc !== expected) begin
                if (errors < 10)
                    $display("FAIL random test %0d: got 0x%h, expected 0x%h", t, crc, expected);
                errors = errors + 1;
            end
        end

        if (errors == 0)
            $display("TB_RESULT: PASS (BITS_PER_CYCLE=%0d, known-answer + 2000 random sequences)", BPC);
        else
            $display("TB_RESULT: FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
`default_nettype wire
