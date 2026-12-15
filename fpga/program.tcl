# program.tcl - load the bitstream into a connected Basys 3
#
#     vivado -mode batch -source fpga/program.tcl
#
# Then open a serial terminal (115200 8N1) on the board's USB-UART port and
# press the centre button (btnC) to restart the program.

set root [file normalize [file join [file dirname [info script]] ..]]
set bit  [file join $root build vivado rv32_can_soc.bit]

open_hw_manager
connect_hw_server
open_hw_target
set dev [lindex [get_hw_devices xc7a35t_0] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
close_hw_manager
