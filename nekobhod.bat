@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1
title NekoBход · DPI bypass terminal
mode con: cols=100 lines=46 >nul 2>&1
cd /d "%~dp0"
color 07
set "UI_VT=0"
set "UI_ANIM=0"
set "BANNER_PLAYED=0"
set "MENU_PLAYED=0"

set "ROOT=%~dp0"
set "EXE=%ROOT%winws2.exe"
set "CONF=%ROOT%config\nekobhod.conf"
set "PIDFILE=%ROOT%nekobhod.winpid"
set "READYFILE=%ROOT%nekobhod.pid"
set "TRAYFILE=%ROOT%nekobhod.traypid"
set "LOGFILE=%ROOT%logs\nekobhod.log"
set "ERRLOGFILE=%ROOT%logs\nekobhod.err.log"
set "LAUNCHLOG=%ROOT%logs\launcher.err.log"
set "WORKDIR=%ROOT%"
if "%WORKDIR:~-1%"=="\" set "WORKDIR=%WORKDIR:~0,-1%"
set "NKB=%ROOT%tools\nkb.exe"

if not exist "%ROOT%logs" mkdir "%ROOT%logs" >nul 2>&1

rem ==== Разбор аргументов командной строки ====
rem   --start   запустить обход и выйти (без меню)
rem   --stop    остановить обход и выйти
rem   --restart перезапустить обход
rem   --status  показать состояние (0 = работает, 1 = остановлен)
set "ACTION="
set "NOELEV=0"
set "ELEVATED=0"
:parse_args
if "%~1"=="" goto args_done
if /I "%~1"=="--no-elevate" (
  set "NOELEV=1"
  shift
  goto parse_args
)
if /I "%~1"=="--elevated" (
  set "ELEVATED=1"
  shift
  goto parse_args
)
if /I "%~1"=="--start" (
  set "ACTION=start"
  shift
  goto parse_args
)
if /I "%~1"=="--stop" (
  set "ACTION=stop"
  shift
  goto parse_args
)
if /I "%~1"=="--restart" (
  set "ACTION=restart"
  shift
  goto parse_args
)
if /I "%~1"=="--status" (
  set "ACTION=status"
  shift
  goto parse_args
)
if /I "%~1"=="--sdk" (
  set "ACTION=sdk"
  shift
  goto parse_args
)
rem Неизвестный аргумент: пропускаем, чтобы не ломать запуск двойным щелчком.
shift
goto parse_args

:args_done

rem ==== Запрос прав администратора ====
if "%NOELEV%"=="1" goto after_admin
if /I "%ACTION%"=="status" goto after_admin
fltmc >nul 2>&1
if not errorlevel 1 goto after_admin
if /I "%ACTION%"=="sdk" (
  echo.
  echo   Для SDK нужны права администратора ^(hosts, списки, движок^).
  echo   Сейчас откроется запрос UAC. Нажмите "Да".
  echo   Запуск без прав: nekobhod.bat --sdk --no-elevate
  echo.
  set "SELF=%~f0"
  set "SELFDIR=%~dp0"
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:SELF -WorkingDirectory $env:SELFDIR -ArgumentList '--elevated --sdk' -Verb RunAs"
  if errorlevel 1 (
    echo.
    echo   Не удалось получить права администратора.
    echo   Запустите nekobhod.bat --sdk --no-elevate или откройте cmd от имени администратора.
  )
  exit /b
)
if defined ACTION (
  echo.
  echo   Для команды --%ACTION% нужны права администратора.
  echo   Откройте cmd от имени администратора и повторите команду.
  exit /b 5
)
echo.
echo   Для работы WinDivert нужны права администратора.
echo   Сейчас откроется запрос UAC. Нажмите "Да".
echo.
set "SELF=%~f0"
set "SELFDIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath $env:SELF -WorkingDirectory $env:SELFDIR -ArgumentList '--elevated' -Verb RunAs"
if errorlevel 1 (
  echo.
  echo   Не удалось получить права администратора.
  echo   Запустите nekobhod.bat от имени администратора вручную.
  pause
)
exit /b

:after_admin
if defined ACTION goto cli_dispatch
call :ui_init
call :startup_update
if "!ERRORLEVEL!"=="20" exit /b 0
cls
call :getpid
goto menu

rem ======================================================================
rem  КОМАНДНЫЙ РЕЖИМ (без меню)
rem ======================================================================
:cli_dispatch
if /I "%ACTION%"=="start" goto cli_start
if /I "%ACTION%"=="stop" goto cli_stop
if /I "%ACTION%"=="restart" goto cli_restart
if /I "%ACTION%"=="status" goto cli_status
if /I "%ACTION%"=="sdk" goto cli_sdk
goto menu

:cli_start
echo.
call :start_engine
set "RC=!ERRORLEVEL!"
exit /b !RC!

:cli_stop
echo.
call :stop_engine
set "RC=!ERRORLEVEL!"
exit /b !RC!

:cli_restart
echo.
call :stop_engine
call :start_engine
set "RC=!ERRORLEVEL!"
exit /b !RC!

:cli_status
call :getpid
if "%RUNNING%"=="1" (
  echo RUNNING PID %PID%
  exit /b 0
)
echo STOPPED
exit /b 1

:cli_sdk
if not exist "%ROOT%tools\sdk.ps1" (
  echo   Не найден tools\sdk.ps1 — SDK-консоль недоступна.
  exit /b 2
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\sdk.ps1"
set "RC=!ERRORLEVEL!"
exit /b !RC!

rem ======================================================================
rem  ГЛАВНОЕ МЕНЮ
rem ======================================================================
:menu
call :getpid
if "!UI_VT!"=="1" goto menu_vt
cls
call :banner
echo.
call :statusline
echo.
echo   +---------------------------- ДЕЙСТВИЯ -----------------------------+
echo   ^|  [1]  Запустить обход                                             ^|
echo   ^|  [2]  Остановить обход                                            ^|
echo   ^|  [3]  Перезапустить                                               ^|
echo   ^|  [4]  Проверить пинг (TCP RTT)                                    ^|
echo   ^|  [5]  Проверить доступ к сайтам (HTTPS)                           ^|
echo   ^|  [6]  Проверить конфигурацию                                      ^|
echo   ^|  [7]  Показать лог                                                ^|
echo   ^|  [8]  Открыть папку NekoBход                                      ^|
echo   ^|  [9]  О программе                                                 ^|
echo   ^|  [S]  Скорость и стратегии (замер и перебор)                      ^|
echo   ^|  [C]  Покрытие сайтов (входит ли сайт в обход)                    ^|
echo   ^|  [X]  Починить сайт (x.com, моды)                                 ^|
echo   ^|  [D]  Ускорить Discord (быстрые IP)                               ^|
echo   ^|  [G]  Игры: профиль и пинг                                        ^|
echo   ^|  [P]  Где тормозит: DNS/TCP/TLS                                   ^|
echo   ^|  [F]  Автофикс: починить всё                                      ^|
echo   ^|  [U]  Проверить обновления                                        ^|
echo   ^|  [L]  Списки: обновить и проверить                                ^|
echo   ^|  [K]  Трей-иконка (вкл/выкл)                                      ^|
echo   ^|  [T]  Telegram (приложение, браузер)                              ^|
echo   ^|  [A]  Автозапуск при входе (вкл/выкл)                             ^|
echo   ^|  [N]  SDK-консоль: NekoScript                                     ^|
echo   ^|  [0]  Выход                                                       ^|
echo   +-------------------------------------------------------------------+
echo.
set "MENUCHOICE="
set /p "MENUCHOICE=   Выберите пункт: "
goto menu_after_choice

:menu_vt
cls
call :pick main MENUCHOICE
if errorlevel 1 goto menu_vt_drop
if not defined MENUCHOICE goto menu
goto menu_after_choice
:menu_vt_drop
set "UI_VT=0"
goto menu

:menu_after_choice
if not defined MENUCHOICE goto menu
set "MENUCHOICE=%MENUCHOICE: =%"
if not defined MENUCHOICE goto menu
>>"%ROOT%logs\startup.log" echo [%DATE% %TIME%] menu=%MENUCHOICE%
if "%MENUCHOICE%"=="1" goto do_start
if "%MENUCHOICE%"=="2" goto do_stop
if "%MENUCHOICE%"=="3" goto do_restart
if "%MENUCHOICE%"=="4" goto do_ping
if "%MENUCHOICE%"=="5" goto do_http
if "%MENUCHOICE%"=="6" goto do_check
if "%MENUCHOICE%"=="7" goto do_log
if "%MENUCHOICE%"=="8" goto do_folder
if "%MENUCHOICE%"=="9" goto do_about
if /I "%MENUCHOICE%"=="S" goto do_speedtest
if /I "%MENUCHOICE%"=="C" goto do_coverage
if /I "%MENUCHOICE%"=="X" goto do_fixx
if /I "%MENUCHOICE%"=="D" goto do_fixfast
if /I "%MENUCHOICE%"=="G" goto do_games
if /I "%MENUCHOICE%"=="P" goto do_latency
if /I "%MENUCHOICE%"=="F" goto do_autofix
if /I "%MENUCHOICE%"=="U" goto do_update
if /I "%MENUCHOICE%"=="L" goto do_lists
if /I "%MENUCHOICE%"=="K" goto do_tray
if /I "%MENUCHOICE%"=="T" goto do_telegram
if /I "%MENUCHOICE%"=="A" goto do_autostart
if /I "%MENUCHOICE%"=="N" goto do_sdk
if "%MENUCHOICE%"=="0" goto do_exit
echo.
echo   Неизвестный пункт. Введите 0-9, S, C, X, D, T, G, P, U, K, L, F, A или N.
timeout /t 1 >nul 2>&1
goto menu

rem ======================================================================
rem  ДЕЙСТВИЯ
rem ======================================================================
:do_start
cls
call :banner
echo.
call :start_engine
echo.
pause
goto menu

:do_stop
cls
call :banner
echo.
call :stop_engine
echo.
pause
goto menu

:do_restart
cls
call :banner
echo.
call :stop_engine
call :start_engine
echo.
pause
goto menu

:do_ping
cls
call :banner
echo.
call :check_env
echo   TCP RTT: время соединения по порту 443, медиана из 3 замеров.
echo   Это честнее ICMP: провайдеры часто режут ping, а TCP идёт через обход.
echo.
if not exist "%NKB%" goto do_ping_legacy
if "!UI_ANIM!"=="1" goto do_ping_spin
"%NKB%" ping
goto do_ping_done
:do_ping_spin
"%NKB%" ping spin
goto do_ping_done
:do_ping_legacy
powershell -NoProfile -ExecutionPolicy Bypass -Command "$hosts=@('www.youtube.com','discord.com','web.telegram.org','www.google.com','www.cloudflare.com','github.com'); foreach($h in $hosts){$sw=[Diagnostics.Stopwatch]::StartNew(); $ok=$false; try{$c=New-Object Net.Sockets.TcpClient; $ar=$c.BeginConnect($h,443,$null,$null); if($ar.AsyncWaitHandle.WaitOne(1800)){ $c.EndConnect($ar); $ok=$true }; $c.Close()}catch{}; $sw.Stop(); if($ok){Write-Host ('  {0,-22} {1,5} ms' -f $h,$sw.ElapsedMilliseconds)}else{Write-Host ('  {0,-22} нет' -f $h)}}"
:do_ping_done
echo.
echo   TCP RTT — физический минимум сети до сервера. Открытие сайта
echo   добавляет TLS и ответ сервера: подробная разбивка — пункт [P].
echo.
pause
goto menu

:do_http
cls
call :banner
echo.
call :check_env
call :getpid
if "!RUNNING!"=="0" (
  echo   ВНИМАНИЕ: обход сейчас НЕ запущен. Результаты ниже показывают,
  echo   что доступно без NekoBход — напрямую или через VPN/прокси.
  echo.
) else (
  echo   Обход запущен. PID !PID!.
  echo.
)
echo   Проверка HTTPS-доступа через curl (реальный запрос):
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$curl=Join-Path $env:SystemRoot 'System32\curl.exe'; $urls=@(@{n='YouTube';u='https://www.youtube.com/generate_204'},@{n='Twitch';u='https://www.twitch.tv'},@{n='Discord';u='https://discord.com/api/v10/gateway'},@{n='X/Twitter';u='https://x.com'},@{n='Telegram';u='https://telegram.org'},@{n='Google';u='https://www.google.com/generate_204'},@{n='Cloudflare';u='https://www.cloudflare.com/cdn-cgi/trace'},@{n='OpenAI';u='https://chatgpt.com'},@{n='GitHub';u='https://github.com'},@{n='GitHub Pages';u='https://pages.github.com'},@{n='Reddit';u='https://www.reddit.com'},@{n='AWS';u='https://aws.amazon.com'},@{n='WordPress';u='https://wordpress.org'},@{n='TikTok';u='https://www.tiktok.com'},@{n='DeepSeek';u='https://chat.deepseek.com'},@{n='Qwen';u='https://chat.qwen.ai'},@{n='HuggingFace';u='https://huggingface.co'},@{n='Modrinth';u='https://modrinth.com'},@{n='CurseForge';u='https://www.curseforge.com'},@{n='Steam';u='https://store.steampowered.com'},@{n='Epic';u='https://www.epicgames.com'},@{n='Minecraft';u='https://minecraft.net'},@{n='Hypixel';u='https://hypixel.net'},@{n='Faceit';u='https://www.faceit.com'},@{n='Radmin VPN';u='https://www.radmin-vpn.com'},@{n='Geode';u='https://geode-sdk.org'},@{n='GeometryDash';u='https://www.boomlings.com'}); foreach($x in $urls){$code=& $curl --ssl-no-revoke --noproxy '*' -s -o NUL -w '%%{http_code}' --connect-timeout 6 --max-time 12 $x.u 2>$null; $ok=($code -match '^[1-5][0-9][0-9]$'); if($ok){$st='OK'}else{$st='FAIL'}; Write-Host ('  {0,-12} {1,-4} HTTP {2}' -f $x.n,$st,$code)}"
echo.
echo   Любой HTTP-код означает, что соединение дошло до сервера.
echo   FAIL означает, что соединение не установилось.
echo   Если включён VPN/прокси, тест показывает доступность через них,
echo   а не работу NekoBход.
echo   Telegram может блокироваться по IP: тогда DPI-обход не поможет,
echo   нужен MTProto-прокси (пункт [T]) или VPN.
echo.
pause
goto menu

:do_check
cls
call :banner
echo.
call :check_env
echo   Проверка параметров конфигурации и наличия файлов...
echo   (создаётся временный конфиг с --dry-run, перехват не включается)
echo.
if not exist "%CONF%" (
  echo   ОШИБКА: не найден "%CONF%"
  echo.
  pause
  goto menu
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -Raw -LiteralPath '%CONF%'; Set-Content -LiteralPath '%ROOT%logs\selftest.conf' -Value ('--dry-run' + [Environment]::NewLine + $c) -Encoding ASCII"
if errorlevel 1 (
  echo   Не удалось подготовить тестовый конфиг.
  echo.
  pause
  goto menu
)
"%EXE%" @logs/selftest.conf
set "CHECKRC=%ERRORLEVEL%"
del /q "%ROOT%logs\selftest.conf" >nul 2>&1
del /q "%ROOT%logs\selftest.pid" >nul 2>&1
echo.
if "%CHECKRC%"=="0" (
  echo   Проверка завершена. Код возврата: 0
  echo   Если выше не было красных сообщений об ошибках — конфиг корректен.
) else (
  echo   Проверка НЕ ПРОЙДЕНА. Код возврата: %CHECKRC%
  echo   Смотрите сообщения выше.
)
echo.
pause
goto menu

:do_log
cls
call :banner
echo.
if exist "%LOGFILE%" (
  echo   Последние строки logs\nekobhod.log:
  echo   ------------------------------------------------------------------
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Content -LiteralPath '%LOGFILE%' -Tail 40 -ErrorAction SilentlyContinue"
  echo   ------------------------------------------------------------------
) else (
  echo   Лог пока отсутствует: logs\nekobhod.log
)
echo.
if exist "%ERRLOGFILE%" (
  echo   Последние строки logs\nekobhod.err.log:
  echo   ------------------------------------------------------------------
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Content -LiteralPath '%ERRLOGFILE%' -Tail 30 -ErrorAction SilentlyContinue"
  echo   ------------------------------------------------------------------
)
echo.
if exist "%LAUNCHLOG%" (
  echo   Последние строки logs\launcher.err.log:
  echo   ------------------------------------------------------------------
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Content -LiteralPath '%LAUNCHLOG%' -Tail 30 -ErrorAction SilentlyContinue"
  echo   ------------------------------------------------------------------
)
echo.
pause
goto menu

:do_folder
start "" "%ROOT%"
goto menu

:do_about
cls
call :banner
echo.
echo   NekoBход v3.0 — уютный терминальный запуск обхода DPI для Windows.
echo.
echo   Движок:      zapret2 / winws2 (bol-van)
echo   Драйвер:     WinDivert
echo   Назначение:  YouTube, Discord, Telegram, Cloudflare, Google,
echo                Wikipedia, облака и хостинги, GitHub, TikTok,
echo                нейросети, Steam, Epic Games, Minecraft и моды.
echo.
echo   Что нового в v3.0:
echo     - Меню на стрелках в стиле Windows Terminal: выбор пункта стрелками
echo       и Enter, быстрый ввод цифрой или буквой, подсказки и статус-бар.
echo       В Windows 7 или без VT автоматически включается текстовое меню.
echo     - Честный пинг [4]: TCP RTT по порту 443 (медиана из 3 замеров)
echo       вместо ICMP, который часто врёт нулём. [P] показывает DNS, TCP,
echo       TLS и TTFB по отдельности; [S] меряет и рукопожатие, и тёплый ответ.
echo     - Покрытие сайтов [C]: проверяет, входит ли домен в активные списки,
echo       не исключён ли он, и -Fix дописывает пробелы в hostlist-auto.
echo     - Проверка обновлений приложения при запуске: вопрос «да/нет»,
echo       загрузка установщика с проверкой SHA-256 и запуск мастера.
echo     - Трей: быстрые действия, пинг, скорость, обновления и статус.
echo     - SDK: стрелки, история команд и Tab-подсказки; команды update и
echo       coverage. Сайт проекта стал самостоятельным: свои загрузки,
echo       руководство, версии и version.json для проверки обновлений.
echo     - Сохранено из v2.9: NekoScript, NekoSDK.exe, автофикс YouTube.
echo.
echo   Windows:
echo     - Windows 7 SP1 x64: нужны ESU-обновления или WinDivert 2.2.0-C
echo     - Windows 8 / 8.1 / 10 / 11 x64: работает штатно
echo     - Windows 11 ARM64: только через x64-эмуляцию и testsigning
echo     - 32-битные Windows не поддерживаются
echo.
echo   Файлы:
echo     config\nekobhod.conf     — стратегия и параметры
echo     config\nekobhod.template.conf — шаблон, из него [S] собирает конфиг
echo     config\sdk.macros        — макросы NekoBhod SDK
echo     lists\ipset-*.txt        — IP-подсети (Cloudflare/Google/CDN/Steam)
echo     lists\hostlist-*.txt     — домены (общие, YouTube, облака, игры, AI)
echo     lists\hostlist-auto.txt  — домены, которые обход выучил сам
echo     logs\nekobhod.log        — журнал работы
echo.
echo   Обновление списков: пункт [L] (Cloudflare, Telegram, Google,
echo   CloudFront, Fastly, FlowSeal: общий и Google/YouTube).
echo   При запуске [1] — не чаще раза в 7 дней.
echo.
echo   Важно:
echo     - WinDivert может реагировать антивирус. Добавьте папку в исключения.
echo     - Обход не является VPN и не меняет ваш IP-адрес.
echo     - Не запускайте одновременно другой zapret/winws/winws2.
echo     - При проблемах запустите пункт [6] и посмотрите лог [7].
echo     - Превью YouTube не грузятся? Пункт [F] закрепит рабочий адрес в hosts,
echo       после чего обновите вкладку (Ctrl+F5) или перезапустите браузер.
echo     - Автозапуск при входе включается пунктом [A].
echo     - Трей-иконка: пункт [K], запускается и с автозапуском.
echo.
echo   Оригинальный проект: https://github.com/bol-van/zapret2
echo   Windows-сборка:     https://github.com/bol-van/zapret-win-bundle
echo.
pause
goto menu

:do_speedtest
if "!UI_VT!"=="1" goto do_speedtest_vt
:do_speedtest_menu
cls
call :banner
echo.
echo   Скорость и стратегии обхода
echo.
echo   [1]  Замер скорости сайтов (обход не перезапускается)
echo   [2]  Перебор стратегий по цифрам (TCP+TLS+TTFB, 1-3 минуты)
echo   [3]  Показать текущую стратегию
echo   [0]  Назад
echo.
echo   Перебор сам останавливает обход, гоняет варианты desync и выбирает
echo   тот, что открывает больше сервисов с меньшей задержкой. Потом
echo   возвращает обход в работу.
echo.
set "SCHOICE="
set /p "SCHOICE=   Выберите вариант: "
:speed_choice
if not defined SCHOICE goto menu
set "SCHOICE=%SCHOICE: =%"
if "%SCHOICE%"=="1" goto do_speedtest_sites
if "%SCHOICE%"=="2" goto do_strategy_test
if "%SCHOICE%"=="3" goto do_strategy_show
if "%SCHOICE%"=="0" goto menu
goto do_speedtest
:do_speedtest_vt
call :pick speed SCHOICE
if errorlevel 1 goto do_speedtest_dropvt
if not defined SCHOICE goto menu
goto speed_choice
:do_speedtest_dropvt
set "UI_VT=0"
goto do_speedtest_menu

:do_strategy_show
echo.
if not exist "%ROOT%tools\strategy-test.ps1" (
  echo   Не найден tools\strategy-test.ps1 — показ недоступен.
  echo.
  pause
  goto do_speedtest
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\strategy-test.ps1" -Status
echo.
pause
goto do_speedtest

:do_strategy_test
cls
call :banner
echo.
if not exist "%ROOT%tools\strategy-test.ps1" (
  echo   Не найден tools\strategy-test.ps1 — перебор недоступен.
  echo.
  pause
  goto do_speedtest
)
call :getpid
set "WAS_RUNNING=!RUNNING!"
echo   Перебор стратегий: обход будет остановлен, затем запущен снова.
echo   Меряется TCP + TLS + первый байт до Discord, YouTube, Modrinth,
echo   X, Twitch, GitHub и Steam. Это 1-3 минуты. Окно не закрывайте.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\strategy-test.ps1"
set "STRC=!ERRORLEVEL!"
echo.
if "!WAS_RUNNING!"=="1" (
  echo   Возвращаю обход в работу...
  call :start_engine
) else (
  echo   Готово. Запустите обход пунктом [1].
)
echo.
if "!STRC!"=="5" echo   UAC отменён — стратегия не менялась.
if "!STRC!"=="1" echo   Рабочая стратегия не найдена — конфиг не изменён.
if "!STRC!"=="2" echo   Не хватает файлов пакета — проверьте целостность.
pause
goto do_speedtest

:do_speedtest_sites
cls
call :banner
echo.
call :getpid
set "WAS_RUNNING=!RUNNING!"
if not exist "%ROOT%tools\speedtest.ps1" (
  echo   Не найден tools\speedtest.ps1 — ускорение недоступно.
  echo.
  pause
  goto menu
)
echo   Замер скорости: движок несколько раз перезапустится с разными
echo   вариантами стратегии. Для каждого варианта измеряется установка
echo   соединения и скорость ответа на уже открытом соединении.
echo   Это занимает 1-3 минуты. Окно не закрывайте.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\speedtest.ps1"
echo.
if "!WAS_RUNNING!"=="1" (
  echo   Возвращаю обход в рабочее состояние...
  call :start_engine
) else (
  echo   Готово. Запустите обход пунктом [1].
)
echo.
pause
goto menu

:do_fixx
if "!UI_VT!"=="1" goto do_fixx_vt
:do_fixx_menu
cls
call :banner
echo.
if not exist "%ROOT%tools\fix-x.ps1" (
  echo   Не найден tools\fix-x.ps1 — правка hosts недоступна.
  echo.
  pause
  goto menu
)
call :getpid
if "!RUNNING!"=="0" (
  echo   Сначала запустите обход пунктом [1].
  echo   Проверка рабочих IP идёт через NekoBход.
  echo.
  pause
  goto menu
)
echo   Если сайт не открывается, а DNS отдаёт заблокированный IP Cloudflare,
echo   NekoBход подберёт рабочий адрес и пропишет его в hosts. Обратимо.
echo   Помогает, когда провайдер режет IP, а не только имя сайта.
echo.
echo   [1]  x.com
echo   [2]  Modrinth
echo   [3]  CurseForge
echo   [0]  Назад
echo.
set "XCHOICE="
set /p "XCHOICE=   Выберите сайт: "
:fixx_choice
if not defined XCHOICE goto do_fixx
set "XCHOICE=%XCHOICE: =%"
if "%XCHOICE%"=="1" goto do_fixx_x
if "%XCHOICE%"=="2" goto do_fixx_modrinth
if "%XCHOICE%"=="3" goto do_fixx_curseforge
if "%XCHOICE%"=="0" goto menu
goto do_fixx
:do_fixx_vt
call :pick fixx XCHOICE
if errorlevel 1 goto do_fixx_dropvt
if not defined XCHOICE goto menu
goto fixx_choice
:do_fixx_dropvt
set "UI_VT=0"
goto do_fixx_menu

:do_fixx_x
call :fix_site x "x.com"
goto menu

:do_fixx_modrinth
call :fix_site modrinth "Modrinth"
goto menu

:do_fixx_curseforge
call :fix_site curseforge "CurseForge"
goto menu

:fix_site
cls
call :banner
echo.
echo   Сайт: %~2
echo.
set "FSTATE="
for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-x.ps1" status -Site %~1 2^>nul`) do set "FSTATE=%%A"
if /I "!FSTATE:~0,5!"=="FIXED" (
  echo   Адрес уже закреплён: !FSTATE:~6!. Отключаю...
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-x.ps1" remove -Site %~1
) else (
  echo   Проверяю рабочие IP Cloudflare...
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-x.ps1" apply -Site %~1
)
echo.
echo   Изменения в hosts действуют сразу, но браузер может держать старое
echo   соединение: закройте вкладку и откройте сайт заново.
echo   Вернуть как было: пункт [X] и тот же сайт.
echo.
pause
exit /b

:do_fixfast
cls
call :banner
echo.
if not exist "%ROOT%tools\fix-fast.ps1" (
  echo   Не найден tools\fix-fast.ps1 — ускорение Discord недоступно.
  echo.
  pause
  goto menu
)
call :getpid
if "!RUNNING!"=="0" (
  echo   Сначала запустите обход пунктом [1].
  echo.
  pause
  goto menu
)
set "DSTATE="
for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-fast.ps1" status 2^>nul`) do set "DSTATE=%%A"
if /I "!DSTATE:~0,5!"=="FIXED" (
  echo   Ускорение Discord сейчас ВКЛЮЧЕНО. Отключаю...
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-fast.ps1" remove
) else (
  echo   Проверяю адреса Cloudflare, которые DNS выдаёт для Discord.
  echo   Часть из них провайдер не пропускает, из-за этого картинки,
  echo   вложения и магазин открываются с задержкой. Будет выбран
  echo   самый быстрый рабочий адрес и прописан в hosts.
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\fix-fast.ps1" apply
)
echo.
echo   Проверьте Discord. Отключить можно снова пунктом [D].
echo.
pause
goto menu

:do_games
if "!UI_VT!"=="1" goto do_games_vt
:do_games_menu
cls
call :banner
echo.
if not exist "%ROOT%tools\games.ps1" (
  echo   Не найден tools\games.ps1 — игровой профиль недоступен.
  echo.
  pause
  goto menu
)
echo   Игровой профиль: проверяет, что игровые сервисы в обходе, и меряет
echo   пинг до их серверов. UDP игр (CS, Fortnite, Minecraft) движок не
echo   трогает специально: вставка пакетов в UDP добавляет задержку.
echo   Оптимизация пинга закрепляет один быстрый IP для доменов сервисов.
echo.
echo   [1]  Статус профиля и покрытие доменов
echo   [2]  Добавить недостающие игровые домены
echo   [3]  Пинг до игровых серверов
echo   [4]  Не трогать IP сервера (исключить из обхода)
echo   [5]  Оптимизировать пинг: закрепить быстрые IP (Faceit/Radmin/MC)
echo   [6]  Снять закрепление быстрых IP
echo   [0]  Назад
echo.
set "GCHOICE="
set /p "GCHOICE=   Выберите вариант: "
:games_choice
if not defined GCHOICE goto menu
set "GCHOICE=%GCHOICE: =%"
if "%GCHOICE%"=="1" goto do_games_status
if "%GCHOICE%"=="2" goto do_games_add
if "%GCHOICE%"=="3" goto do_games_ping
if "%GCHOICE%"=="4" goto do_games_exclude
if "%GCHOICE%"=="5" goto do_games_opt
if "%GCHOICE%"=="6" goto do_games_unopt
if "%GCHOICE%"=="0" goto menu
goto do_games
:do_games_vt
call :pick games GCHOICE
if errorlevel 1 goto do_games_dropvt
if not defined GCHOICE goto menu
goto games_choice
:do_games_dropvt
set "UI_VT=0"
goto do_games_menu

:do_games_status
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Status
echo.
pause
goto do_games

:do_games_add
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Coverage
echo.
pause
goto do_games

:do_games_ping
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Ping
echo.
pause
goto do_games

:do_games_exclude
cls
call :banner
echo.
echo   Если пинг до сервера игры вырос из-за обхода, IP этого сервера
echo   можно полностью вывести из-под desync. Пинг станет обычным,
echo   как без NekoBход. Подходят IP и подсети (203.0.113.0/24).
echo.
set "GIP="
set /p "GIP=   IP или подсеть (Enter — отмена): "
if not defined GIP goto do_games
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Exclude "!GIP!"
echo.
echo   Чтобы исключение заработало, перезапустите обход: пункт [3].
echo.
pause
goto do_games

:do_games_opt
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Optimize
echo.
pause
goto do_games

:do_games_unopt
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\games.ps1" -Unpin
echo.
pause
goto do_games

:do_latency
cls
call :banner
echo.
if not exist "%ROOT%tools\latency.ps1" (
  echo   Не найден tools\latency.ps1 — замер недоступен.
  echo.
  pause
  goto menu
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\latency.ps1" -Set key
echo.
pause
goto menu

:do_update
cls
call :banner
echo.
if not exist "%ROOT%tools\update.ps1" (
  echo   Не найден tools\update.ps1 — проверка обновлений недоступна.
  echo.
  pause
  goto menu
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update.ps1"
set "URC=!ERRORLEVEL!"
echo.
if "!URC!"=="20" exit /b 0
pause
goto menu

:do_coverage
cls
call :banner
echo.
if not exist "%ROOT%tools\coverage.ps1" (
  echo   Не найден tools\coverage.ps1 — проверка покрытия недоступна.
  echo.
  pause
  goto menu
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\coverage.ps1"
set "CRC=!ERRORLEVEL!"
echo.
if "!CRC!"=="1" (
  set "COVFIX="
  set /p "COVFIX=   Добавить недостающие домены в обход? (y/N): "
  if /I "!COVFIX!"=="y" (
    cls
    call :banner
    echo.
    powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\coverage.ps1" -Fix
    echo.
    echo   Если обход запущен, перезапустите его пунктом [3], чтобы применить списки.
    echo.
  )
)
pause
goto menu

:do_lists
if "!UI_VT!"=="1" goto do_lists_vt
:do_lists_menu
cls
call :banner
echo.
if not exist "%ROOT%tools\update-lists.ps1" (
  echo   Не найден tools\update-lists.ps1 — обновление списков недоступно.
  echo.
  pause
  goto menu
)
echo   Списки обновляются из официальных источников: Cloudflare, Telegram,
echo   Google, CloudFront (AWS), Fastly и списки доменов FlowSeal
echo   (общий и Google/YouTube).
echo   Каждая строка проверяется: только домены и подсети, без посторонних
echo   символов. Ручные правки в файлах сохраняются.
echo.
echo   [1]  Обновить списки сейчас
echo   [2]  Проверить целостность (хэши)
echo   [3]  Забыть выученные домены (hostlist-auto)
echo   [0]  Назад
echo.
set "LCHOICE="
set /p "LCHOICE=   Выберите пункт: "
:lists_choice
if not defined LCHOICE goto menu
set "LCHOICE=%LCHOICE: =%"
if "%LCHOICE%"=="1" goto do_lists_update
if "%LCHOICE%"=="2" goto do_lists_verify
if "%LCHOICE%"=="3" goto do_lists_reset
if "%LCHOICE%"=="0" goto menu
goto do_lists
:do_lists_vt
call :pick lists LCHOICE
if errorlevel 1 goto do_lists_dropvt
if not defined LCHOICE goto menu
goto lists_choice
:do_lists_dropvt
set "UI_VT=0"
goto do_lists_menu

:do_lists_update
cls
call :banner
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update-lists.ps1"
echo.
echo   Движок перечитывает списки автоматически. Если обход запущен и сайт
echo   всё ещё не открылся — выберите [3] Перезапустить.
echo.
pause
goto do_lists

:do_lists_verify
cls
call :banner
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update-lists.ps1" -Verify
echo.
pause
goto do_lists

:do_lists_reset
cls
call :banner
echo.
echo   Очистить список доменов, которые движок выучил сам?
echo   Обход перестанет применяться к ним, пока они снова не провалятся.
echo.
set "LRESET="
set /p "LRESET=   Очистить? (y/N): "
if /I not "%LRESET%"=="y" goto do_lists
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update-lists.ps1" -ResetAuto
echo.
pause
goto do_lists

:do_tray
cls
call :banner
echo.
if not exist "%ROOT%tools\tray.vbs" (
  echo   Не найден tools\tray.vbs — трей недоступен.
  echo.
  pause
  goto menu
)
echo   Трей: иконка возле часов. Из неё можно запустить и остановить обход,
echo   включить Telegram и посмотреть пинг, не открывая это меню.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\tray.ps1" -Toggle
echo.
echo   Автозапуск [A] поднимает трей вместе с обходом при входе в Windows.
echo.
pause
goto menu
:do_autofix
if "!UI_VT!"=="1" goto do_autofix_vt
:do_autofix_menu
cls
call :banner
echo.
if not exist "%ROOT%tools\autofix.ps1" (
  echo   Не найден tools\autofix.ps1 — автофикс недоступен.
  echo.
  pause
  goto menu
)
echo   Автофикс сам проверяет превью YouTube, Modrinth, CurseForge, Discord,
echo   X, GitHub, Twitch и Steam. Медленный или недоступный адрес заменяется
echo   на быстрый (поиск через DNS-over-HTTPS). Для превью YouTube адреса
echo   i.ytimg.com, s.ytimg.com и yt3.ggpht.com проверяются тем же TLS, что
echo   и в браузере, и рабочий адрес закрепляется в hosts — это лечит
echo   картинки, когда провайдер режет часть адресов Google.
echo   Modrinth и CurseForge не исключаются никогда: они должны идти через
echo   обход. Остальные проблемные домены исключаются из desync, после чего
echo   обход перезапускается сам.
echo.
echo   [1]  Проверить и починить всё
echo   [2]  Показать журнал
echo   [3]  Сбросить добавленное (базовые исключения остаются)
echo   [4]  Только Modrinth и его CDN
echo   [5]  Только превью YouTube
echo   [0]  Назад
echo.
set "FCHOICE="
set /p "FCHOICE=   Выберите вариант: "
:autofix_choice
if not defined FCHOICE goto menu
set "FCHOICE=%FCHOICE: =%"
if "%FCHOICE%"=="1" goto do_autofix_run
if "%FCHOICE%"=="2" goto do_autofix_log
if "%FCHOICE%"=="3" goto do_autofix_reset
if "%FCHOICE%"=="4" goto do_autofix_modrinth
if "%FCHOICE%"=="5" goto do_autofix_youtube
if "%FCHOICE%"=="0" goto menu
goto do_autofix
:do_autofix_vt
call :pick autofix FCHOICE
if errorlevel 1 goto do_autofix_dropvt
if not defined FCHOICE goto menu
goto autofix_choice
:do_autofix_dropvt
set "UI_VT=0"
goto do_autofix_menu

:do_autofix_run
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autofix.ps1"
echo.
pause
goto do_autofix

:do_autofix_log
echo.
if exist "%ROOT%logs\autofix.log" (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-Content -LiteralPath '%ROOT%logs\autofix.log' -Tail 40 -Encoding UTF8"
) else (
  echo   Журнал пуст: автофикс ещё не запускался.
)
echo.
pause
goto do_autofix

:do_autofix_reset
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autofix.ps1" -Reset
echo.
pause
goto do_autofix
:do_autofix_modrinth
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autofix.ps1" -Only Modrinth
echo.
pause
goto do_autofix
:do_autofix_youtube
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autofix.ps1" -Only YouTube
echo.
pause
goto do_autofix
:do_telegram
if "!UI_VT!"=="1" goto do_telegram_vt
:do_telegram_menu
cls
call :banner
echo.
echo   Telegram блокируют по IP: и браузер, и приложение не могут соединиться
echo   с серверами Telegram напрямую. Оба варианта ниже идут через Cloudflare,
echo   трафик остаётся зашифрованным, посредника нет.
echo.
echo   [1]  Приложение  —  TgWsProxy, локальный MTProto-прокси (~21 МБ)
echo   [2]  Браузер     —  Telegram Web через Cloudflare Worker (без загрузки)
echo   [0]  Назад
echo.
set "TGCHOICE="
set /p "TGCHOICE=   Выберите вариант: "
:telegram_choice
if not defined TGCHOICE goto menu
set "TGCHOICE=%TGCHOICE: =%"
if "%TGCHOICE%"=="1" goto do_telegram_app
if "%TGCHOICE%"=="2" goto do_telegram_web
if "%TGCHOICE%"=="0" goto menu
goto do_telegram
:do_telegram_vt
call :pick telegram TGCHOICE
if errorlevel 1 goto do_telegram_dropvt
if not defined TGCHOICE goto menu
goto telegram_choice
:do_telegram_dropvt
set "UI_VT=0"
goto do_telegram_menu

:do_telegram_app
cls
call :banner
echo.
if not exist "%ROOT%tools\tg-proxy.ps1" (
  echo   Не найден tools\tg-proxy.ps1 — прокси для Telegram недоступен.
  echo.
  pause
  goto menu
)
echo   Приложение: TgWsProxy поднимает прокси на 127.0.0.1:1443 и отправляет
echo   Telegram через Cloudflare. Первый запуск скачает ~21 МБ.
echo.
echo   Если Telegram Desktop не установлен, скрипт предложит скачать
echo   портативную версию (~88 МБ).
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\tg-proxy.ps1"
echo.
echo   В Telegram нажмите "Включить прокси". Управление — в трее
echo   (Open in Telegram, Copy Link, Exit).
echo.
pause
goto menu

:do_telegram_web
cls
call :banner
echo.
if not exist "%ROOT%tools\tg-web.ps1" (
  echo   Не найден tools\tg-web.ps1 — веб-версия недоступна.
  echo.
  pause
  goto menu
)
echo   Браузер: тот же Telegram Web открывается с домена Cloudflare, поэтому
echo   блокировка по IP не мешает. Скачивать ничего не нужно.
echo.
echo   Нужен бесплатный аккаунт Cloudflare. Если его ещё нет, регистрация
echo   займёт минуту; при первом запуске откроется браузер для входа.
echo   Дальше адрес запоминается, и [T] ^> [2] просто открывает Telegram.
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\tg-web.ps1"
echo.
pause
goto menu

:do_autostart
cls
call :banner
echo.
if not exist "%ROOT%tools\autostart.ps1" (
  echo   Не найден tools\autostart.ps1 — автозапуск недоступен.
  echo.
  pause
  goto menu
)
set "ASTATE="
for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autostart.ps1" status 2^>nul`) do set "ASTATE=%%A"
if /I "!ASTATE:~0,9!"=="INSTALLED" (
  echo   Автозапуск сейчас ВКЛЮЧЁН. Отключаю...
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autostart.ps1" remove
) else (
  echo   Автозапуск сейчас ВЫКЛЮЧЕН. Включаю...
  echo   Обход будет стартовать при входе в Windows с правами администратора,
  echo   вместе с прокси Telegram и трей-иконкой — без окон.
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\autostart.ps1" install
)
echo.
echo   Управление: Планировщик задач Windows - задача "NekoBhod".
echo.
pause
goto menu

:do_sdk
cls
if not exist "%ROOT%tools\sdk.ps1" (
  echo   Не найден tools\sdk.ps1 — SDK-консоль недоступна.
  echo.
  pause
  goto menu
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\sdk.ps1"
echo.
pause
goto menu

:do_exit
color 07
cls
echo.
echo   Выход. Если обход был запущен, он продолжит работать.
echo   Остановить его можно снова через nekobhod.bat или диспетчер задач.
echo.
timeout /t 2 >nul 2>&1
exit /b 0

rem ======================================================================
rem  ПОДПРОГРАММЫ
rem ======================================================================
:startup_update
if not exist "%ROOT%tools\update.ps1" exit /b 0
if /I "%NEKO_NO_UPDATE%"=="1" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update.ps1" -Startup
exit /b !ERRORLEVEL!

:pick
set "PICKRC=1"
set "PICKVAL="
if not exist "%NKB%" exit /b 1
set "PICKFILE=%TEMP%\nekobhod-pick-%RANDOM%.txt"
if exist "%PICKFILE%" del /q "%PICKFILE%" >nul 2>&1
"%NKB%" ui pick %1 "%PICKFILE%"
set "PICKRC=!ERRORLEVEL!"
if exist "%PICKFILE%" (
  set /p PICKVAL=<"%PICKFILE%"
  del /q "%PICKFILE%" >nul 2>&1
)
if not "!PICKRC!"=="0" exit /b 1
if not defined PICKVAL exit /b 1
set "%~2=!PICKVAL!"
exit /b 0

:ui_init
set "UI_VT=0"
set "UI_ANIM=0"
set "BANNER_PLAYED=0"
set "MENU_PLAYED=0"
if not exist "%NKB%" goto ui_init_plain
rem Each nkb process enables VT on its own stdout handle; check answers 0/1.
"%NKB%" ui check
if errorlevel 1 goto ui_init_plain
set "UI_VT=1"
set "UI_ANIM=1"
exit /b 0
:ui_init_plain
color 0D
exit /b 0

:banner
if "!UI_VT!"=="0" goto banner_plain
if "!BANNER_PLAYED!"=="0" goto banner_vt_anim
"%NKB%" ui header
exit /b
:banner_vt_anim
set "BANNER_PLAYED=1"
"%NKB%" ui banner anim
exit /b
:banner_plain
echo.
echo   ==============================================================================
echo      /\_/\        N E K O B H O D
echo     ( o.o )       DPI bypass: YouTube, Discord, Cloudflare, cloud, games
echo      ^> ^^ ^<        engine: winws2 + WinDivert  ^|  admin mode
echo     /  =  \       lists: lists\hostlist-*.txt, lists\ipset-*.txt
echo   ==============================================================================
exit /b

:statusline
if "!UI_VT!"=="0" goto statusline_plain
"%NKB%" ui status "!RUNNING!" "!PID!" "!ANY!"
exit /b
:statusline_plain
if "!RUNNING!"=="1" (
  echo    Статус: [ РАБОТАЕТ ]   PID !PID!   ^|   движок winws2
) else (
  if "!ANY!"=="1" (
    echo    Статус: [ ОСТАНОВЛЕН ]   ^|   запущен другой winws2.exe ^(не из этой папки^)
  ) else (
    echo    Статус: [ ОСТАНОВЛЕН ]
  )
)
exit /b

:check_env
set "VPN_FOUND=0"
if not exist "%NKB%" goto check_env_legacy
for /f "usebackq delims=" %%A in (`call "%NKB%" vpn 2^>nul`) do (
  set "VPN_FOUND=1"
  echo   %%A
)
goto check_env_done
:check_env_legacy
if not exist "%ROOT%tools\check-vpn.ps1" goto check_env_done
for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\check-vpn.ps1" 2^>nul`) do (
  set "VPN_FOUND=1"
  echo   %%A
)
:check_env_done
if "!VPN_FOUND!"=="1" (
  echo.
  echo   ВАЖНО: обнаружен VPN или системный прокси.
  echo   Пока он включён, NekoBход не видит реальный TLS-трафик:
  echo   он уже зашифрован в туннеле. YouTube может работать через VPN,
  echo   а Discord/Telegram/Twitter — нет.
  echo   Для проверки отключите VPN/прокси и запустите обход заново.
  echo.
)
exit /b

:start_tray
set "TPID="
if exist "%TRAYFILE%" set /p TPID=<"%TRAYFILE%"
if defined TPID tasklist /FI "PID eq !TPID!" /NH 2>nul | findstr /I "tray.exe" >nul && exit /b 0
if not exist "%ROOT%tools\tray.vbs" exit /b 0
start "" /b wscript.exe //nologo "%ROOT%tools\tray.vbs" -NoStart
exit /b 0
:getpid
set "PID="
set "RUNNING=0"
set "ANY=0"
if not exist "%NKB%" goto getpid_legacy
for /f "usebackq tokens=1,2" %%A in (`call "%NKB%" status 2^>nul`) do (
  if /I "%%A"=="RUNNING" (
    set "RUNNING=1"
    set "PID=%%B"
  )
  if /I "%%A"=="FOREIGN" set "ANY=1"
)
if "!RUNNING!"=="0" if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
exit /b
:getpid_legacy
call :check_pid
if "!RUNNING!"=="0" (
  if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
  set "ANY=0"
  tasklist /FI "IMAGENAME eq winws2.exe" /NH 2>nul | findstr /I "winws2.exe" >nul && set "ANY=1"
  if "!ANY!"=="1" call :find_engine
)
exit /b

:check_pid
set "PID="
set "RUNNING=0"
if not exist "%PIDFILE%" exit /b
set /p PID=<"%PIDFILE%"
if not defined PID exit /b
for /f "tokens=2" %%A in ('tasklist /FI "PID eq !PID!" /NH 2^>nul ^| findstr /I "winws2.exe"') do set "RUNNING=1"
exit /b

:find_engine
set "PID="
set "RUNNING=0"
for /f "usebackq delims=" %%A in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\find-engine.ps1"`) do set "PID=%%A"
if not defined PID exit /b
set "RUNNING=1"
>"%PIDFILE%" echo !PID!
exit /b

:start_engine
set "FALLBACK="
>>"%ROOT%logs\startup.log" echo [%DATE% %TIME%] start_engine
call :check_env
call :getpid
if "!RUNNING!"=="1" (
  rem PID из файла указывает на живой winws2.exe — считаем его своим.
  rem Раньше здесь проверялся путь через WMI, но из обычного процесса путь
  rem elevated-процесса не читается, и запускалась вторая копия.
  echo   Обход уже запущен. PID !PID!.
  echo   Сначала остановите его пунктом [2].
  exit /b 1
)
if "!ANY!"=="1" (
  echo   Найден другой winws2.exe. Остановите его перед запуском.
  exit /b 1
)
if not exist "%EXE%" (
  echo   ОШИБКА: не найден winws2.exe в папке NekoBход.
  exit /b 2
)
if not exist "%CONF%" (
  echo   ОШИБКА: не найден config\nekobhod.conf.
  exit /b 2
)
findstr /C:"tcp_seq=-10000" "%CONF%" >nul 2>&1
if not errorlevel 1 if exist "%ROOT%tools\migrate-config.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\migrate-config.ps1"
rem Автообновление списков: не чаще раза в 7 дней, тихо и без задержки запуска.
if exist "%NKB%" "%NKB%" autolists >nul 2>&1
if not exist "%NKB%" if exist "%ROOT%tools\update-lists.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\update-lists.ps1" -Auto >nul 2>&1
if not exist "%ROOT%config\autotune.state" (
  set "AUTOTUNE_PS=%ROOT%tools\strategy-test.ps1"
  set "AUTOTUNE_ARG=-FirstRun"
  if not exist "!AUTOTUNE_PS!" (
    set "AUTOTUNE_PS=%ROOT%tools\autotune.ps1"
    set "AUTOTUNE_ARG="
  )
  if exist "!AUTOTUNE_PS!" (
    echo.
    echo   Первый запуск: перебираю стратегии по цифрам ^(TCP+TLS+TTFB^).
    echo   Это занимает 1-3 минуты. Окно не закрывайте.
    echo.
    powershell -NoProfile -ExecutionPolicy Bypass -File "!AUTOTUNE_PS!" !AUTOTUNE_ARG!
    if errorlevel 2 (
      echo.
      echo   Автоподбор не смог проверить стратегии. Используется текущий конфиг.
    )
    if errorlevel 1 (
      if not errorlevel 2 (
        echo.
        echo   Рабочая стратегия не найдена. Используется текущий конфиг.
        echo   Смотрите logs\strategy.log и logs\autotune.log.
      )
    )
    echo.
  )
)
if not exist "%ROOT%config\speedtest.state" (
  if exist "%ROOT%tools\speedtest.ps1" (
    echo.
    echo   Первый запуск: выбираю самый быстрый рабочий вариант стратегии.
    echo   Это ещё 1-3 минуты. Окно не закрывайте.
    echo.
    powershell -NoProfile -ExecutionPolicy Bypass -File "%ROOT%tools\speedtest.ps1"
    echo.
  )
)
if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
if exist "%LOGFILE%" move /y "%LOGFILE%" "%LOGFILE%.old" >nul 2>&1
if exist "%ERRLOGFILE%" move /y "%ERRLOGFILE%" "%ERRLOGFILE%.old" >nul 2>&1
if exist "%LAUNCHLOG%" move /y "%LAUNCHLOG%" "%LAUNCHLOG%.old" >nul 2>&1
set "PID="
echo   Запуск winws2...
if exist "%NKB%" "%NKB%" start "@config/nekobhod.conf" >nul 2>>"%LAUNCHLOG%"
if not exist "%NKB%" powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=Start-Process -FilePath $env:EXE -ArgumentList '@config/nekobhod.conf' -WorkingDirectory $env:WORKDIR -WindowStyle Hidden -PassThru -RedirectStandardOutput $env:LOGFILE -RedirectStandardError $env:ERRLOGFILE; if($p){ Set-Content -LiteralPath $env:PIDFILE -Value $p.Id -Encoding ASCII }" 2>>"%LAUNCHLOG%"
if not exist "%PIDFILE%" (
  echo.
  echo   ОШИБКА: не удалось запустить winws2.exe.
  echo   Смотрите logs\launcher.err.log и logs\nekobhod.err.log.
  exit /b 3
)
set /p PID=<"%PIDFILE%"
if not defined PID (
  echo.
  echo   ОШИБКА: не удалось определить PID winws2.exe.
  exit /b 3
)
if exist "%LAUNCHLOG%" for %%A in ("%LAUNCHLOG%") do if %%~zA==0 del /q "%LAUNCHLOG%" >nul 2>&1
call :wait_engine
set "WAITRC=%ERRORLEVEL%"
if "%WAITRC%"=="0" (
  if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
  echo.
  if defined STARTNOTE echo   !STARTNOTE!
  echo   Готово. Обход запущен. PID %PID%.
  echo   Лог: logs\nekobhod.log
  call :start_tray
  if "!VPN_FOUND!"=="1" (
    echo.
    echo   ВНИМАНИЕ: VPN/прокси включён — обход может не действовать.
    echo   Для чистой проверки отключите VPN/прокси и выберите [3].
  )
  exit /b 0
)
if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
if not defined FALLBACK (
  if exist "%CONF%.bak" (
    set "FALLBACK=1"
    echo.
    echo   Новый конфиг не запустился. Пробую предыдущий рабочий конфиг...
    call :start_engine_fallback
    if not errorlevel 1 exit /b 0
    echo   Предыдущий конфиг тоже не запустился.
  )
)
echo.
echo   ОШИБКА: winws2 не запустился или не начал перехват.
echo   Проверьте:
echo     - запущено ли окно от имени администратора;
echo     - не блокирует ли антивирус WinDivert;
echo     - нет ли другого winws2.exe;
echo     - logs\nekobhod.log, logs\nekobhod.err.log, logs\launcher.err.log.
exit /b 3

:start_engine_fallback
del /q "%PIDFILE%" >nul 2>&1
echo   Запуск winws2 с config\nekobhod.conf.bak...
if exist "%NKB%" "%NKB%" start "@config/nekobhod.conf.bak" >nul 2>>"%LAUNCHLOG%"
if not exist "%NKB%" powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=Start-Process -FilePath $env:EXE -ArgumentList '@config/nekobhod.conf.bak' -WorkingDirectory $env:WORKDIR -WindowStyle Hidden -PassThru -RedirectStandardOutput $env:LOGFILE -RedirectStandardError $env:ERRLOGFILE; if($p){ Set-Content -LiteralPath $env:PIDFILE -Value $p.Id -Encoding ASCII }" 2>>"%LAUNCHLOG%"
if not exist "%PIDFILE%" exit /b 3
call :wait_engine
if errorlevel 1 (
  if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
  if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
  exit /b 3
)
echo.
echo   Обход запущен на предыдущем конфиге: config\nekobhod.conf.bak
echo   Новый конфиг этому движку не подошёл, но интернет и обход работают.
echo   Вернитесь в меню и напишите об этом: шаблоны проверят и починят.
call :start_tray
exit /b 0

:stop_engine
rem Сначала пробуем PID из файла (он принадлежит нам), затем — поиск по пути.
rem Путь ищется через QueryFullProcessImageName, поэтому работает и без прав.
call :getpid
if "!RUNNING!"=="1" goto stop_running
if not "!ANY!"=="1" goto stop_engine_idle
echo   Процесс NekoBход не найден, но запущен другой winws2.exe.
echo   Он не будет остановлен, чтобы не затронуть чужой экземпляр.
goto stop_engine_idle
:stop_running
echo   Остановка обхода PID !PID!...
taskkill /PID !PID! /T /F >nul 2>&1
if exist "%NKB%" goto stop_wait_nkb
timeout /t 1 >nul 2>&1
goto stop_after_wait
:stop_wait_nkb
if "!UI_ANIM!"=="1" goto stop_wait_spin
"%NKB%" waitgone !PID! 2500 >nul 2>&1
goto stop_after_wait
:stop_wait_spin
"%NKB%" waitgone !PID! 2500 spin 2>nul
:stop_after_wait
if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
call :getpid
if "!RUNNING!"=="1" (
  echo   Не удалось остановить процесс. Попробуйте диспетчер задач.
  exit /b 1
)
echo   Обход остановлен.
exit /b 0
:stop_engine_idle
if exist "%PIDFILE%" del /q "%PIDFILE%" >nul 2>&1
if exist "%READYFILE%" del /q "%READYFILE%" >nul 2>&1
echo   Обход не запущен.
exit /b 0

:wait_engine
set "STARTNOTE="
if not exist "%NKB%" goto wait_engine_legacy
if "!UI_ANIM!"=="1" goto wait_engine_spin
"%NKB%" wait 8000 >nul 2>&1
set "WRC=!ERRORLEVEL!"
goto wait_engine_parse
:wait_engine_spin
rem No stdout redirect here: nkb draws the spinner on the console itself.
"%NKB%" wait 8000 spin 2>nul
set "WRC=!ERRORLEVEL!"
:wait_engine_parse
if "!WRC!"=="2" (
  set "STARTNOTE=Процесс работает (маркер перехвата в логе не найден)."
  exit /b 0
)
if not "!WRC!"=="0" exit /b 1
exit /b 0
:wait_engine_legacy
set "RUNNING=0"
set "READY=0"
set /a TRY=0
:wait_engine_loop
call :check_pid
if "!RUNNING!"=="0" exit /b 1
call :check_ready
if "!READY!"=="1" exit /b 0
set /a TRY+=1
rem Процесс живёт уже достаточно долго. Маркер в логе может быть не виден
rem из-за буферизации stdout, поэтому это не считается ошибкой запуска.
if !TRY! GEQ 8 (
  set "STARTNOTE=Процесс работает (маркер перехвата в логе не найден)."
  exit /b 0
)
ping -n 2 -w 1000 127.0.0.1 >nul 2>&1
goto wait_engine_loop

:check_ready
set "READY=0"
if exist "%READYFILE%" set "READY=1"
if exist "%LOGFILE%" (
  findstr /C:"windivert initialized. capture is started." "%LOGFILE%" >nul 2>&1
  if not errorlevel 1 set "READY=1"
)
exit /b
