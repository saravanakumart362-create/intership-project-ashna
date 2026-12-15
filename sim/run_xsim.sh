#!/usr/bin/env bash
# Run the SoC testbench in the Vivado simulator (xsim) on Linux.
#   cd sim && ./run_xsim.sh [can_crc_demo|pipeline_hazards]
set -e
PROG=${1:-can_crc_demo}
xvlog ../rtl/rv32_alu.v ../rtl/rv32_decoder.v ../rtl/rv32_regfile.v ../rtl/rv32_core.v \
      ../rtl/imem.v ../rtl/dmem.v ../rtl/uart_tx.v ../rtl/can_crc15.v ../rtl/soc.v tb_soc.v
xelab -debug typical tb_soc -s tb_soc_sim
xsim tb_soc_sim -R -testplusarg imem=../sw/prebuilt/$PROG/imem.mem -testplusarg dmem=../sw/prebuilt/$PROG/dmem.mem
