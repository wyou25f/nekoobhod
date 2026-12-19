@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title NekoBhod SDK
cd /d "%~dp0"

rem NekoSDK.exe — основной запускатор SDK с иконкой «ящик с котиком».
rem Он сам запрашивает права администратора, а --no-elevate запускает без UAC.
if exist "%~dp0NekoSDK.exe" (
  "%~dp0NekoSDK.exe" %*
  exit /b %ERRORLEVEL%
)

rem --- резервный запуск без exe (только PowerShell) ---
set "SDKPS=%~dp0tools\sdk.ps1"
if not exist "%SDKPS%" (
  echo   Не найден tools\sdk.ps1 — SDK-консоль недоступна.
  echo.
  pause
  exit /b 2
)
if not "%~1"=="" goto sdk_args
fltmc >nul 2>&1
if not errorlevel 1 goto sdk_interactive
echo.
echo   Для полного доступа SDK нужны права администратора ^(hosts, движок^).
echo   Сейчас откроется запрос UAC. Нажмите "Да".
echo   Запуск без прав: NekoSDK.bat --no-elevate
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $q=[char]34; $a='-NoProfile -ExecutionPolicy Bypass -File ' + $q + $env:SDKPS + $q; Start-Process -FilePath 'powershell.exe' -ArgumentList $a -Verb RunAs } catch { Write-Host '  Не удалось получить права администратора. Запустите NekoSDK.bat --no-elevate или откройте PowerShell от имени администратора.' -ForegroundColor Yellow; Start-Sleep -Seconds 3 }"
exit /b
:sdk_interactive
powershell -NoProfile -ExecutionPolicy Bypass -File "%SDKPS%"
exit /b %ERRORLEVEL%
:sdk_args
if /I "%~1"=="--no-elevate" (
  set "SDKARGS=%~2"
) else (
  set "SDKARGS=%*"
)
set "SDKARGS=%SDKARGS:"=%"
if "%SDKARGS%"=="" goto sdk_interactive
powershell -NoProfile -ExecutionPolicy Bypass -File "%SDKPS%" -Exec "%SDKARGS%"
exit /b %ERRORLEVEL%
