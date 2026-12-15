@echo off
REM Runs all three simulations with Icarus Verilog and saves the output
REM to sim\results.txt. Double-click this file, or run it from Command Prompt.
cd /d "%~dp0"
set PATH=E:\msys64\clangarm64\bin;C:\msys64\clangarm64\bin;E:\iverilog\bin;C:\iverilog\bin;%PATH%
set LOG=%~dp0results.txt

echo RV32-CAN-SoC simulation results > "%LOG%"
echo %DATE% %TIME% >> "%LOG%"
where iverilog >> "%LOG%" 2>&1
if errorlevel 1 goto noiverilog

echo. >> "%LOG%"
echo ===== 1. CAN CRC demo ===== >> "%LOG%"
iverilog -g2005 -o tb_soc.vvp ..\rtl\rv32_alu.v ..\rtl\rv32_decoder.v ..\rtl\rv32_regfile.v ..\rtl\rv32_core.v ..\rtl\imem.v ..\rtl\dmem.v ..\rtl\uart_tx.v ..\rtl\can_crc15.v ..\rtl\soc.v tb_soc.v >> "%LOG%" 2>&1
vvp -n tb_soc.vvp +imem=../sw/prebuilt/can_crc_demo/imem.mem +dmem=../sw/prebuilt/can_crc_demo/dmem.mem >> "%LOG%" 2>&1

echo. >> "%LOG%"
echo ===== 2. Pipeline hazard tests ===== >> "%LOG%"
vvp -n tb_soc.vvp +imem=../sw/prebuilt/pipeline_hazards/imem.mem +dmem=../sw/prebuilt/pipeline_hazards/dmem.mem >> "%LOG%" 2>&1

echo. >> "%LOG%"
echo ===== 3. CRC accelerator unit test ===== >> "%LOG%"
iverilog -g2005 -o tb_can_crc15.vvp ..\rtl\can_crc15.v tb_can_crc15.v >> "%LOG%" 2>&1
vvp -n tb_can_crc15.vvp >> "%LOG%" 2>&1

echo. >> "%LOG%"
echo ===== Finished ===== >> "%LOG%"
type "%LOG%"
pause
exit /b 0

:noiverilog
echo ERROR: iverilog was not found. Install Icarus Verilog first. >> "%LOG%"
type "%LOG%"
pause
exit /b 1
