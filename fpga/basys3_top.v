`timescale 1ns / 1ps
`default_nettype none
// -----------------------------------------------------------------------------
// basys3_top.v - FPGA top level for the Digilent Basys 3 (Artix-7 XC7A35T)
//
//   * 100 MHz board clock -> MMCM -> 50 MHz system clock
//   * btnC                -> reset (synchronised, held until the MMCM locks)
//   * sw[15:0]            -> GPIO IN
//   * led[15:0]           <- GPIO OUT (all on = every CRC check passed)
//   * RsTx                <- UART TX, 115200 baud 8N1 (USB-UART on the board)
//
// The firmware (fpga/firmware_imem.mem, fpga/firmware_dmem.mem) is loaded
// into the block RAMs as part of the bitstream.
// -----------------------------------------------------------------------------
module basys3_top (
    input  wire        clk,        // 100 MHz
    input  wire        btnC,       // reset
    input  wire [15:0] sw,
    output wire [15:0] led,
    output wire        RsTx
);
    // ---------------------------------------------------------- clocking
    wire clk_fb, clk50_unbuf, clk50, locked;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),     // 100 MHz input
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (10.0),     // VCO = 1000 MHz
        .CLKOUT0_DIVIDE_F (20.0)      // 50 MHz
    ) u_mmcm (
        .CLKIN1   (clk),
        .CLKFBIN  (clk_fb),
        .CLKFBOUT (clk_fb),
        .CLKOUT0  (clk50_unbuf),
        .LOCKED   (locked),
        .PWRDWN   (1'b0),
        .RST      (1'b0)
    );

    BUFG u_bufg (.I(clk50_unbuf), .O(clk50));

    // ------------------------------------------------------------- reset
    reg [3:0] rst_sync = 4'hF;
    always @(posedge clk50)
        rst_sync <= {rst_sync[2:0], (btnC | ~locked)};
    wire rst = rst_sync[3];

    // --------------------------------------------------------------- SoC
    wire        sim_done;
    wire [31:0] sim_code;

    soc #(
        .UART_DIV  (434),                         // 50 MHz / 115200
        .CRC_BPC   (4),
        .IMEM_INIT ("firmware_imem.mem"),
        .DMEM_INIT ("firmware_dmem.mem")
    ) u_soc (
        .clk      (clk50),
        .rst      (rst),
        .gpio_in  (sw),
        .gpio_out (led),
        .uart_tx  (RsTx),
        .sim_done (sim_done),                     // simulation only
        .sim_code (sim_code)
    );
endmodule
`default_nettype wire
