@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
cd /d "%~dp0"
title NekoBход - WinDivert для Windows 7

fltmc >nul 2>&1
if errorlevel 1 (
  echo.
  echo   Нужны права администратора.
  echo   Закройте окно и запустите этот файл от имени администратора.
  echo.
  pause
  exit /b 5
)

echo.
echo   Установка WinDivert 2.2.0-C для Windows 7 SP1 x64.
echo   Текущие файлы в корне NekoBход будут заменены.
echo.
pause

copy /y "%~dp0WinDivert64.sys" "%~dp0..\WinDivert64.sys" >nul
copy /y "%~dp0WinDivert.dll"   "%~dp0..\WinDivert.dll"   >nul

if errorlevel 1 (
  echo   Не удалось скопировать файлы.
) else (
  echo.
  echo   Готово. Перезапустите NekoBход: nekobhod.bat -^> [3] Перезапустить.
  echo   Если драйвер всё равно не стартует, установите обновления ESU для Windows 7
  echo   или используйте Windows 10/11 x64.
)
echo.
pause
