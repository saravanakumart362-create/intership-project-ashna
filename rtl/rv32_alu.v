`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// rv32_alu.v - Arithmetic/logic unit for the RV32I base integer ISA
//
// The operation codes below are shared with rv32_decoder.v.
// -----------------------------------------------------------------------------
module rv32_alu (
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] y
);
    localparam [3:0] ALU_ADD  = 4'd0,
                     ALU_SUB  = 4'd1,
                     ALU_SLL  = 4'd2,
                     ALU_SLT  = 4'd3,
                     ALU_SLTU = 4'd4,
                     ALU_XOR  = 4'd5,
                     ALU_SRL  = 4'd6,
                     ALU_SRA  = 4'd7,
                     ALU_OR   = 4'd8,
                     ALU_AND  = 4'd9;

    wire [4:0] shamt = b[4:0];

    always @(*) begin
        case (op)
            ALU_ADD:  y = a + b;
            ALU_SUB:  y = a - b;
            ALU_SLL:  y = a << shamt;
            ALU_SLT:  y = {31'd0, ($signed(a) < $signed(b))};
            ALU_SLTU: y = {31'd0, (a < b)};
            ALU_XOR:  y = a ^ b;
            ALU_SRL:  y = a >> shamt;
            ALU_SRA:  y = $unsigned($signed(a) >>> shamt);
            ALU_OR:   y = a | b;
            ALU_AND:  y = a & b;
            default:  y = a + b;
        endcase
    end
endmodule
`default_nettype wire
