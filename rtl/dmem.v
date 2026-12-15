`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// dmem.v - Data memory (block RAM with byte write enables, read-first)
// -----------------------------------------------------------------------------
module dmem #(
    parameter integer WORDS     = 4096,           // 16 KiB
    parameter         INIT_FILE = ""
) (
    input  wire        clk,
    input  wire        en,
    input  wire        we,
    input  wire [3:0]  wstrb,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);
    localparam integer AW = $clog2(WORDS);

    reg [31:0] mem [0:WORDS-1];

    wire [AW-1:0] index = addr[AW+1:2];

    initial begin
        rdata = 32'd0;
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        if (en) begin
            if (we) begin
                if (wstrb[0]) mem[index][7:0]   <= wdata[7:0];
                if (wstrb[1]) mem[index][15:8]  <= wdata[15:8];
                if (wstrb[2]) mem[index][23:16] <= wdata[23:16];
                if (wstrb[3]) mem[index][31:24] <= wdata[31:24];
            end
            rdata <= mem[index];
        end
    end
endmodule
`default_nettype wire
