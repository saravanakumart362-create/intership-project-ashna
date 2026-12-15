@echo off
REM Run the simulations with Icarus Verilog on Windows (no Vivado needed).
REM Install Icarus Verilog for Windows first, open Command Prompt,
REM cd into this sim\ folder and run:
REM     run_iverilog.bat                    CAN CRC demo
REM     run_iverilog.bat pipeline_hazards   pipeline hazard tests
REM     run_iverilog.bat crc                CRC accelerator unit test
set PROG=%1
if "%PROG%"=="" set PROG=can_crc_demo
if "%PROG%"=="crc" goto crc

iverilog -g2005 -o tb_soc.vvp ..\rtl\rv32_alu.v ..\rtl\rv32_decoder.v ..\rtl\rv32_regfile.v ..\rtl\rv32_core.v ..\rtl\imem.v ..\rtl\dmem.v ..\rtl\uart_tx.v ..\rtl\can_crc15.v ..\rtl\soc.v tb_soc.v
if errorlevel 1 exit /b 1
vvp -n tb_soc.vvp +imem=../sw/prebuilt/%PROG%/imem.mem +dmem=../sw/prebuilt/%PROG%/dmem.mem
goto end

:crc
iverilog -g2005 -o tb_can_crc15.vvp ..\rtl\can_crc15.v tb_can_crc15.v
if errorlevel 1 exit /b 1
vvp -n tb_can_crc15.vvp

:end
