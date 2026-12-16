@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
cd /d "%~dp0"
title NekoBход - WinDivert для Windows 11 ARM64

if /I not "%PROCESSOR_ARCHITECTURE%"=="ARM64" (
  echo.
  echo   Этот скрипт только для Windows 11 ARM64.
  echo   На x64-системах ничего менять не нужно.
  echo.
  pause
  exit /b 1
)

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
echo   ВНИМАНИЕ: используется НЕПОДПИСАННЫЙ драйвер WinDivert для ARM64.
echo   Для его загрузки будет включён режим тестовой подписи (testsigning).
echo   После перезагрузки в углу рабочего стола появится надпись "Тестовый режим".
echo   Это нормально. Отключить: bcdedit /set {current} testsigning off
echo.
pause

net stop windivert >nul 2>&1
bcdedit /set {current} testsigning on
if errorlevel 1 (
  echo   Не удалось включить testsigning.
  pause
  exit /b 1
)

copy /y "%~dp0WinDivert64.sys" "%~dp0..\WinDivert64.sys" >nul
if errorlevel 1 (
  echo   Не удалось скопировать драйвер.
  pause
  exit /b 1
)

echo.
echo   Готово. Перезагрузите Windows, затем запустите nekobhod.bat.
echo   winws2.exe работает как x64-приложение через эмуляцию.
echo.
pause
