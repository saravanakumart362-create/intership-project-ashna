`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// can_crc15.v - CAN 2.0 CRC-15 hardware accelerator
//
// Computes the 15-bit CRC that protects every classical CAN frame
// (ISO 11898-1). Generator polynomial:
//     x^15 + x^14 + x^10 + x^8 + x^7 + x^4 + x^3 + 1   (0x4599)
// Initial value 0, bits processed MSB first, no final XOR.
// The CRC covers the destuffed bits of SOF, arbitration, control and data
// fields.
//
// Usage: pulse 'clear', then write up to 32 bits at a time with 'start'.
// The bits are LEFT-aligned: the first 'nbits' bits starting at data[31]
// are processed, MSB first (software shifts a right-aligned value with
// value << (32 - nbits); this avoids a 32-bit barrel shifter in hardware).
// The unit handles BITS_PER_CYCLE bits per clock (1, 2, 4 or 8), so a
// 32-bit write takes 32 / BITS_PER_CYCLE cycles; 'busy' is high meanwhile
// and further starts are ignored.
//
// Per bit (from the CAN specification):
//     crc_nxt = bit XOR crc[14]
//     crc     = crc << 1
//     if (crc_nxt) crc = crc XOR 0x4599
// -----------------------------------------------------------------------------
module can_crc15 #(
    parameter integer BITS_PER_CYCLE = 4
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        clear,      // reset the CRC register to 0
    input  wire        start,      // begin processing 'data'
    input  wire [5:0]  nbits,      // number of bits to process, 1..32
    input  wire [31:0] data,       // bits are left-aligned (MSB first)
    output wire        busy,
    output reg  [14:0] crc
);
    localparam [14:0] POLY = 15'h4599;

    reg [31:0] shreg;              // remaining bits, MSB is the next bit
    reg [5:0]  remaining;

    assign busy = (remaining != 6'd0);

    // Clamp the bit count to 1..32
    wire [5:0] count = (nbits > 6'd32) ? 6'd32 : nbits;

    // Combinational update of BITS_PER_CYCLE bits
    reg [14:0] crc_next;
    reg [31:0] sh_next;
    reg        fb;
    integer    i;

    always @(*) begin
        crc_next = crc;
        sh_next  = shreg;
        fb       = 1'b0;
        for (i = 0; i < BITS_PER_CYCLE; i = i + 1) begin
            if (i < remaining) begin
                fb       = sh_next[31] ^ crc_next[14];
                crc_next = {crc_next[13:0], 1'b0} ^ (fb ? POLY : 15'd0);
                sh_next  = {sh_next[30:0], 1'b0};
            end
        end
    end

    always @(posedge clk) begin
        if (rst || clear) begin
            crc       <= 15'd0;
            remaining <= 6'd0;
            shreg     <= 32'd0;
        end else if (start && !busy) begin
            shreg     <= data;
            remaining <= count;
        end else if (busy) begin
            crc       <= crc_next;
            shreg     <= sh_next;
            remaining <= (remaining > BITS_PER_CYCLE) ? (remaining - BITS_PER_CYCLE) : 6'd0;
        end
    end
endmodule
`default_nettype wire
