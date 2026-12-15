`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// rv32_regfile.v - 32 x 32-bit integer register file
//
// Two asynchronous read ports (maps to LUT RAM on 7-series FPGAs) and one
// synchronous write port. x0 always reads as zero. A value being written in
// the WB stage is bypassed to the read ports in the same cycle, so the
// ID stage never reads a stale value (WB -> ID forwarding).
// -----------------------------------------------------------------------------
module rv32_regfile (
    input  wire        clk,
    input  wire [4:0]  ra1,
    input  wire [4:0]  ra2,
    output wire [31:0] rd1,
    output wire [31:0] rd2,
    input  wire        we,
    input  wire [4:0]  wa,
    input  wire [31:0] wd
);
    reg [31:0] regs [0:31];

    integer i;
    initial begin
        for (i = 0; i < 32; i = i + 1)
            regs[i] = 32'd0;
    end

    always @(posedge clk) begin
        if (we && (wa != 5'd0))
            regs[wa] <= wd;
    end

    wire bypass1 = we && (wa != 5'd0) && (wa == ra1);
    wire bypass2 = we && (wa != 5'd0) && (wa == ra2);

    assign rd1 = (ra1 == 5'd0) ? 32'd0 : (bypass1 ? wd : regs[ra1]);
    assign rd2 = (ra2 == 5'd0) ? 32'd0 : (bypass2 ? wd : regs[ra2]);
endmodule
`default_nettype wire
