`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// uart_tx.v - UART transmitter, 8N1
//
// CLKS_PER_BIT = clock frequency / baud rate (e.g. 50 MHz / 115200 = 434).
// The line is driven directly from a register bit, so it is glitch-free.
// -----------------------------------------------------------------------------
module uart_tx #(
    parameter integer CLKS_PER_BIT = 434
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       start,      // load 'data' and begin sending (ignored while busy)
    input  wire [7:0] data,
    output wire       busy,
    output wire       tx
);
    reg [9:0]  shifter;           // {stop, d7..d0, start}; bit 0 is on the line
    reg [3:0]  bits_left;
    reg [15:0] clk_cnt;

    assign busy = (bits_left != 4'd0);
    assign tx   = shifter[0];

    always @(posedge clk) begin
        if (rst) begin
            shifter   <= 10'h3FF;     // idle line is high
            bits_left <= 4'd0;
            clk_cnt   <= 16'd0;
        end else if (start && !busy) begin
            shifter   <= {1'b1, data, 1'b0};
            bits_left <= 4'd10;
            clk_cnt   <= 16'd0;
        end else if (busy) begin
            if (clk_cnt == CLKS_PER_BIT - 1) begin
                clk_cnt   <= 16'd0;
                shifter   <= {1'b1, shifter[9:1]};
                bits_left <= bits_left - 4'd1;
            end else begin
                clk_cnt <= clk_cnt + 16'd1;
            end
        end
    end
endmodule
`default_nettype wire
