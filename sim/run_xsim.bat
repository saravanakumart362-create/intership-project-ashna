@echo off
REM Run the SoC testbench in the Vivado simulator (xsim) on Windows.
REM Open a "Vivado Tcl Shell" (or a cmd window with Vivado on the PATH),
REM cd into the sim\ folder and run:
REM     run_xsim.bat                    (CAN CRC demo)
REM     run_xsim.bat pipeline_hazards   (hazard tests)
set PROG=%1
if "%PROG%"=="" set PROG=can_crc_demo

call xvlog ..\rtl\rv32_alu.v ..\rtl\rv32_decoder.v ..\rtl\rv32_regfile.v ..\rtl\rv32_core.v ^
           ..\rtl\imem.v ..\rtl\dmem.v ..\rtl\uart_tx.v ..\rtl\can_crc15.v ..\rtl\soc.v tb_soc.v
if errorlevel 1 exit /b 1
call xelab -debug typical tb_soc -s tb_soc_sim
if errorlevel 1 exit /b 1
call xsim tb_soc_sim -R -testplusarg imem=../sw/prebuilt/%PROG%/imem.mem -testplusarg dmem=../sw/prebuilt/%PROG%/dmem.mem
