`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// imem.v - Instruction memory (block RAM, synchronous read)
//
// When en is low the output register keeps its value, which lets the core
// hold the instruction in the ID stage during a pipeline stall.
// -----------------------------------------------------------------------------
module imem #(
    parameter integer WORDS     = 4096,           // 16 KiB
    parameter         INIT_FILE = ""
) (
    input  wire        clk,
    input  wire        en,
    input  wire [31:0] addr,
    output reg  [31:0] rdata
);
    localparam integer AW = $clog2(WORDS);

    reg [31:0] mem [0:WORDS-1];

    initial begin
        rdata = 32'h0000_0013;                    // NOP
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        if (en)
            rdata <= mem[addr[AW+1:2]];
    end
endmodule
`default_nettype wire
