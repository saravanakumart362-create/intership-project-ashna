# build.tcl - Vivado non-project build for the Basys 3
#
# From the repository root:
#     vivado -mode batch -source fpga/build.tcl
#
# Results go to build/vivado/: utilization, timing and power reports, and the
# bitstream rv32_can_soc.bit. Firmware: fpga/firmware_imem.mem and
# fpga/firmware_dmem.mem (prebuilt copies are included; 'make fpga-mem'
# regenerates them).

set root   [file normalize [file join [file dirname [info script]] ..]]
set part   xc7a35tcpg236-1
set outdir [file join $root build vivado]
file mkdir $outdir

# ---- sources ----------------------------------------------------------------
read_verilog [glob [file join $root rtl *.v]]
read_verilog [file join $root fpga basys3_top.v]
read_mem     [file join $root fpga firmware_imem.mem]
read_mem     [file join $root fpga firmware_dmem.mem]
read_xdc     [file join $root fpga basys3.xdc]

# $readmemh("firmware_*.mem") is resolved relative to the fpga/ folder
cd [file join $root fpga]

# ---- synthesis ----------------------------------------------------------------
synth_design -top basys3_top -part $part
report_utilization -hierarchical -file [file join $outdir post_synth_utilization.rpt]

# ---- implementation -----------------------------------------------------------
opt_design
place_design
phys_opt_design
route_design

report_utilization    -file [file join $outdir utilization.rpt]
report_utilization    -hierarchical -file [file join $outdir utilization_hier.rpt]
report_timing_summary -file [file join $outdir timing_summary.rpt]
report_power          -file [file join $outdir power.rpt]

# Worst negative slack must be >= 0 for the design to run at 50 MHz
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "Worst negative slack (setup): $wns ns"

write_bitstream -force [file join $outdir rv32_can_soc.bit]
puts "Bitstream: [file join $outdir rv32_can_soc.bit]"
