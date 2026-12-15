@echo off
REM Runs a simulation with waveform recording and opens it in GTKWave.
REM     view_waves.bat                  pipeline hazard tests (short, best to look at)
REM     view_waves.bat can_crc_demo     CAN CRC demo (long run, about 100 MB of waveforms)
REM Installs GTKWave into E:\msys64 the first time. Log: sim\view_log.txt
setlocal
cd /d "%~dp0"
set PATH=E:\msys64\clangarm64\bin;C:\msys64\clangarm64\bin;%PATH%
set PROG=%1
if "%PROG%"=="" set PROG=pipeline_hazards
set LOG=%~dp0view_log.txt
echo View started %DATE% %TIME% > "%LOG%"

where gtkwave >nul 2>&1
if errorlevel 1 (
  echo Installing GTKWave - first time only ...
  E:\msys64\usr\bin\bash.exe -lc "pacman -S --noconfirm --needed mingw-w64-clang-aarch64-gtkwave" >> "%LOG%" 2>&1
)
where gtkwave >> "%LOG%" 2>&1
if errorlevel 1 (echo GTKWave install failed >> "%LOG%" & goto fail)

echo Simulating %PROG% with waveform recording ...
iverilog -g2005 -o tb_soc.vvp ..\rtl\rv32_alu.v ..\rtl\rv32_decoder.v ..\rtl\rv32_regfile.v ..\rtl\rv32_core.v ..\rtl\imem.v ..\rtl\dmem.v ..\rtl\uart_tx.v ..\rtl\can_crc15.v ..\rtl\soc.v tb_soc.v >> "%LOG%" 2>&1
vvp -n tb_soc.vvp +imem=../sw/prebuilt/%PROG%/imem.mem +dmem=../sw/prebuilt/%PROG%/dmem.mem +vcd >> "%LOG%" 2>&1
if not exist tb_soc.vcd (echo no waveform file >> "%LOG%" & goto fail)
echo Opening GTKWave ... >> "%LOG%"
start "" gtkwave tb_soc.vcd waves.gtkw
exit /b 0

:fail
type "%LOG%"
pause
exit /b 1
