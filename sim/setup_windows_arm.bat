@echo off
REM One-time setup for Windows on ARM laptops (no Vivado needed):
REM   1. downloads the official MSYS2 installer for ARM64 from GitHub
REM   2. checks its SHA-256 checksum
REM   3. installs MSYS2 to E:\msys64
REM   4. installs Icarus Verilog (native ARM64 build)
REM   5. runs all simulations (run_all.bat)
REM Details are written to sim\setup_log.txt.
setlocal
cd /d "%~dp0"
set MSYSDIR=E:\msys64
set BUILDDIR=%~dp0..\build
set INST=%BUILDDIR%\msys2-arm64-20261120.exe
set URL=https://github.com/msys2/msys2-installer/releases/download/2026-11-20/msys2-arm64-20261120.exe
set SHA=727a09f3c010bacaaeb4af2f3a28f90893c3e7d6a632086dffa8d4eae2cc8759
set LOG=%~dp0setup_log.txt
echo Setup started %DATE% %TIME% > "%LOG%"

if exist "%MSYSDIR%\usr\bin\bash.exe" goto havemsys
if not exist "%BUILDDIR%" mkdir "%BUILDDIR%"

echo [1/5] Downloading the MSYS2 installer (76.6 MB) from GitHub ...
curl.exe -L --fail -o "%INST%" "%URL%"
if errorlevel 1 (echo download failed >> "%LOG%" & goto fail)
echo download ok >> "%LOG%"

echo [2/5] Checking the SHA-256 checksum ...
powershell -NoProfile -Command "if ((Get-FileHash -Algorithm SHA256 -LiteralPath '%INST%').Hash.ToLower() -ne '%SHA%') { exit 1 }"
if errorlevel 1 (echo checksum MISMATCH - installer not used >> "%LOG%" & goto fail)
echo checksum ok >> "%LOG%"

echo [3/5] Installing MSYS2 to %MSYSDIR% (click Yes if Windows asks) ...
"%INST%" in --confirm-command --accept-messages --root E:/msys64 >> "%LOG%" 2>&1
if not exist "%MSYSDIR%\usr\bin\bash.exe" (echo MSYS2 install failed >> "%LOG%" & goto fail)
echo MSYS2 installed >> "%LOG%"

:havemsys
echo [4/5] Updating MSYS2 and installing Icarus Verilog (this can take a few minutes) ...
"%MSYSDIR%\usr\bin\bash.exe" -lc "pacman -Syuu --noconfirm" >> "%LOG%" 2>&1
"%MSYSDIR%\usr\bin\bash.exe" -lc "pacman -Syuu --noconfirm" >> "%LOG%" 2>&1
"%MSYSDIR%\usr\bin\bash.exe" -lc "pacman -S --noconfirm --needed mingw-w64-clang-aarch64-iverilog" >> "%LOG%" 2>&1
if not exist "%MSYSDIR%\clangarm64\bin\iverilog.exe" (echo Icarus Verilog install failed >> "%LOG%" & goto fail)
echo Icarus Verilog installed >> "%LOG%"

echo [5/5] Running the simulations ...
echo Setup finished %DATE% %TIME% >> "%LOG%"
call "%~dp0run_all.bat"
exit /b 0

:fail
echo.
echo Setup stopped. Details:
type "%LOG%"
pause
exit /b 1
