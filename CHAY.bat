@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0toolkit.ps1"
set "LTHN_EXIT=%ERRORLEVEL%"
echo.
if not "%LTHN_EXIT%"=="0" echo Toolkit ket thuc voi ma loi %LTHN_EXIT%. Xem thong bao phia tren.
pause
exit /b %LTHN_EXIT%
