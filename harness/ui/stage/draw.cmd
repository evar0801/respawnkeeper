@echo off
REM Double-click this after saving frames into stage\draw\ .
REM One PNG per frame, named after the frame: run.0.png, run.1.png, care.0.png ...
REM Paint the status-light pixels in #FF00FF (bright) or #FF80FF (dimmed).
REM Runs the script on PowerShell 7 (pwsh).
setlocal
cd /d "%~dp0"
pwsh -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0rk-draw.ps1" %*
echo.
pause
