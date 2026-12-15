`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// soc.v - System-on-chip: RV32I core, memories and memory-mapped peripherals
//
// Memory map
//   0x0000_0000 - 0x0000_3FFF  IMEM   16 KiB instruction memory (fetch only)
//   0x1000_0000 - 0x1000_3FFF  DMEM   16 KiB data memory
//   0x2000_0000                GPIO   OUT   (R/W) LEDs
//   0x2000_0004                GPIO   IN    (R)   switches
//   0x2000_0100                UART   TXDATA (W)  byte to send
//   0x2000_0104                UART   STATUS (R)  bit 0 = busy
//   0x2000_0200                TIMER  CYCLE   (R) clock cycles since reset
//   0x2000_0204                TIMER  INSTRET (R) instructions retired
//   0x2000_0300                CRC    CTRL   (W)  bit 0 = clear CRC
//   0x2000_0304                CRC    DATA   (W)  bits, left-aligned (starts unit)
//   0x2000_0308                CRC    NBITS  (R/W) bit count for DATA (1..32)
//   0x2000_030C                CRC    STATUS (R)  bit 0 = busy
//   0x2000_0310                CRC    RESULT (R)  15-bit CRC
//   0x2000_0F00                SIM    CTRL   (W)  end of test (simulation)
//
// I/O reads are registered so that every data access has the same
// one-cycle latency as block RAM.
// -----------------------------------------------------------------------------
module soc #(
    parameter integer UART_DIV  = 434,   // clock / baud (50 MHz / 115200)
    parameter integer CRC_BPC   = 4,     // CRC accelerator bits per cycle (1/2/4/8)
    parameter         IMEM_INIT = "",
    parameter         DMEM_INIT = ""
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [15:0] gpio_in,
    output reg  [15:0] gpio_out,
    output wire        uart_tx,
    output reg         sim_done,
    output reg  [31:0] sim_code
);
    // ------------------------------------------------------------------ core
    wire [31:0] imem_addr, imem_rdata;
    wire        imem_en;
    wire        dmem_re, dmem_we;
    wire [31:0] dmem_addr, dmem_wdata;
    wire [3:0]  dmem_wstrb;
    wire [31:0] bus_rdata;
    wire        retire;

    rv32_core u_core (
        .clk        (clk),
        .rst        (rst),
        .imem_addr  (imem_addr),
        .imem_en    (imem_en),
        .imem_rdata (imem_rdata),
        .dmem_re    (dmem_re),
        .dmem_we    (dmem_we),
        .dmem_addr  (dmem_addr),
        .dmem_wdata (dmem_wdata),
        .dmem_wstrb (dmem_wstrb),
        .dmem_rdata (bus_rdata),
        .retire     (retire)
    );

    // -------------------------------------------------------------- memories
    imem #(.WORDS(4096), .INIT_FILE(IMEM_INIT)) u_imem (
        .clk   (clk),
        .en    (imem_en),
        .addr  (imem_addr),
        .rdata (imem_rdata)
    );

    wire sel_dmem = (dmem_addr[31:28] == 4'h1);
    wire sel_io   = (dmem_addr[31:28] == 4'h2);
    wire [11:0] io_ofs = dmem_addr[11:0];

    wire [31:0] dmem_rdata;

    dmem #(.WORDS(4096), .INIT_FILE(DMEM_INIT)) u_dmem (
        .clk   (clk),
        .en    (sel_dmem && (dmem_re || dmem_we)),
        .we    (dmem_we),
        .wstrb (dmem_wstrb),
        .addr  (dmem_addr),
        .wdata (dmem_wdata),
        .rdata (dmem_rdata)
    );

    // ----------------------------------------------------------- peripherals
    wire io_we = dmem_we && sel_io;

    // UART
    wire uart_busy;
    uart_tx #(.CLKS_PER_BIT(UART_DIV)) u_uart (
        .clk   (clk),
        .rst   (rst),
        .start (io_we && (io_ofs == 12'h100)),
        .data  (dmem_wdata[7:0]),
        .busy  (uart_busy),
        .tx    (uart_tx)
    );

    // Cycle and retired-instruction counters (for performance measurement)
    reg [31:0] cycle_cnt, instret_cnt;
    always @(posedge clk) begin
        if (rst) begin
            cycle_cnt   <= 32'd0;
            instret_cnt <= 32'd0;
        end else begin
            cycle_cnt   <= cycle_cnt + 32'd1;
            instret_cnt <= instret_cnt + {31'd0, retire};
        end
    end

    // CAN CRC-15 accelerator
    reg  [5:0]  crc_nbits;
    wire        crc_busy;
    wire [14:0] crc_value;

    can_crc15 #(.BITS_PER_CYCLE(CRC_BPC)) u_crc (
        .clk   (clk),
        .rst   (rst),
        .clear (io_we && (io_ofs == 12'h300) && dmem_wdata[0]),
        .start (io_we && (io_ofs == 12'h304)),
        .nbits (crc_nbits),
        .data  (dmem_wdata),
        .busy  (crc_busy),
        .crc   (crc_value)
    );

    // Writable registers
    always @(posedge clk) begin
        if (rst) begin
            gpio_out  <= 16'd0;
            crc_nbits <= 6'd8;
            sim_done  <= 1'b0;
            sim_code  <= 32'd0;
        end else if (io_we) begin
            case (io_ofs)
                12'h000: gpio_out  <= dmem_wdata[15:0];
                12'h308: crc_nbits <= dmem_wdata[5:0];
                12'hF00: begin
                    sim_done <= 1'b1;
                    sim_code <= dmem_wdata;
                end
                default: ;
            endcase
        end
    end

    // I/O read multiplexer
    reg [31:0] io_rdata;
    always @(*) begin
        case (io_ofs)
            12'h000: io_rdata = {16'd0, gpio_out};
            12'h004: io_rdata = {16'd0, gpio_in};
            12'h104: io_rdata = {31'd0, uart_busy};
            12'h200: io_rdata = cycle_cnt;
            12'h204: io_rdata = instret_cnt;
            12'h308: io_rdata = {26'd0, crc_nbits};
            12'h30C: io_rdata = {31'd0, crc_busy};
            12'h310: io_rdata = {17'd0, crc_value};
            default: io_rdata = 32'd0;
        endcase
    end

    // Register the I/O read data and the source select (one-cycle latency)
    reg [31:0] io_rdata_q;
    reg        rd_from_io_q;
    always @(posedge clk) begin
        if (dmem_re) begin
            io_rdata_q   <= io_rdata;
            rd_from_io_q <= sel_io;
        end
    end

    assign bus_rdata = rd_from_io_q ? io_rdata_q : dmem_rdata;

endmodule
`default_nettype wire
