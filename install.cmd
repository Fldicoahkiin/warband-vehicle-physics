@echo off
rem Drag the game folder onto this file, or run it and paste the path. Add -Uninstall to restore.
setlocal
set "GAME=%~1"
if "%GAME%"=="" set /p "GAME=Warband folder (the one with mb_warband_wse2.exe): "
set "GAME=%GAME:"=%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\install.ps1" -GameDir "%GAME%" -Module Native %2
pause
