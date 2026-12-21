param(
    [switch]$NoStart,
    [switch]$Toggle
)

# Трей-агент NekoBход: статус обхода и быстрые действия без консоли.
# Запускается скрыто через tools\tray.vbs, живёт в одном экземпляре.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$iconPath = Join-Path $root 'nekobhod.ico'
$enginePidFile = Join-Path $root 'nekobhod.winpid'
$trayPidFile = Join-Path $root 'nekobhod.traypid'
$bat = Join-Path $root 'nekobhod.bat'
$tgLink = Join-Path $root 'logs\tg-link.txt'
$tgWebUrl = Join-Path $root 'tools\tgweb\url.txt'
$trayVbs = Join-Path $root 'tools\tray.vbs'

function Get-TrayProcess {
    if (-not (Test-Path $trayPidFile)) { return $null }
    $saved = ''
    try { $saved = (Get-Content -LiteralPath $trayPidFile -Raw).Trim() } catch { return $null }
    $id = 0
    if (-not [int]::TryParse($saved, [ref]$id)) { return $null }
    $proc = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $proc) { return $null }
    if ($proc.ProcessName -eq 'tray') {
        try {
            if ($proc.Path -and $proc.Path -eq (Join-Path $root 'tools\tray.exe')) { return $proc }
        } catch { }
    }
    if ($proc.ProcessName -notmatch '^(powershell|pwsh)$') { return $null }
    $cmdLine = ''
    try {
        $ci = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $id) -ErrorAction SilentlyContinue
        if ($ci) { $cmdLine = [string]$ci.CommandLine }
    } catch { }
    if ($cmdLine -and $cmdLine -notmatch 'tray\.ps1') { return $null }
    return $proc
}

if ($Toggle) {
    $running = Get-TrayProcess
    if ($running) {
        try { Stop-Process -Id $running.Id -Force -ErrorAction Stop } catch { }
        Remove-Item -LiteralPath $trayPidFile -Force -ErrorAction SilentlyContinue
        Write-Host ('  Трей: выключен (был PID ' + $running.Id + ').')
        exit 0
    }
    Remove-Item -LiteralPath $trayPidFile -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path $trayVbs)) {
        Write-Host '  Не найден tools\tray.vbs — трей недоступен.'
        exit 2
    }
    Start-Process -FilePath 'wscript.exe' -ArgumentList ('//nologo "' + $trayVbs + '"') -WindowStyle Hidden
    $deadline = (Get-Date).AddSeconds(8)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        $started = Get-TrayProcess
        if ($started) {
            Write-Host ('  Трей: включён (PID ' + $started.Id + ').')
            exit 0
        }
    }
    Write-Host '  Трей: не удалось запустить. Проверьте лог и повторите.'
    exit 1
}

$mutex = New-Object Threading.Mutex($false, 'Local\NekoBhodTray')
if (-not $mutex.WaitOne(0)) { exit 0 }

[IO.File]::WriteAllText($trayPidFile, [string]$PID, (New-Object Text.UTF8Encoding($false)))

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function Test-Elevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-Engine {
    $any = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue)
    if (Test-Path $enginePidFile) {
        $saved = ''
        try { $saved = (Get-Content -LiteralPath $enginePidFile -Raw).Trim() } catch { }
        if ($saved) {
            $pidNum = 0
            if ([int]::TryParse($saved, [ref]$pidNum)) {
                $p = $any | Where-Object { $_.Id -eq $pidNum } | Select-Object -First 1
                if ($p) { return [pscustomobject]@{ State = 'running'; Pid = $p.Id } }
            }
        }
    }
    if ($any.Count -gt 0) { return [pscustomobject]@{ State = 'foreign'; Pid = $any[0].Id } }
    return [pscustomobject]@{ State = 'stopped'; Pid = 0 }
}

function Test-TgProxy {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', 1443, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne(400)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Invoke-Bat([string]$arg) {
    if (Test-Elevated) {
        Start-Process -FilePath $bat -ArgumentList $arg, '--elevated' -WindowStyle Hidden
    } else {
        Start-Process -FilePath $bat -ArgumentList $arg -Verb RunAs -WindowStyle Hidden
    }
}

function Start-TgProxy {
    $script = Join-Path $root 'tools\tg-proxy.ps1'
    if (-not (Test-Path $script)) { return }
    Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-NoOpen' -WindowStyle Hidden
}

function Open-ConsoleScript([string]$script, [string]$argLine) {
    if (-not (Test-Path $script)) { return }
    $line = '/k powershell -NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $script, $argLine
    Start-Process -FilePath $env:ComSpec -ArgumentList $line
}

function Show-Balloon([string]$text, [string]$title = 'NekoBход') {
    $notify.ShowBalloonTip(3000, $title, $text, [Windows.Forms.ToolTipIcon]::Info)
}

$notify = New-Object Windows.Forms.NotifyIcon
if (Test-Path $iconPath) {
    $notify.Icon = New-Object Drawing.Icon($iconPath)
} else {
    $notify.Icon = [Drawing.SystemIcons]::Application
}
$notify.Text = 'NekoBход'
$notify.Visible = $true

$menu = New-Object Windows.Forms.ContextMenuStrip
$miStatus = New-Object Windows.Forms.ToolStripMenuItem('Обход: проверяю...')
$miStatus.Enabled = $false
[void]$menu.Items.Add($miStatus)
$miStart = New-Object Windows.Forms.ToolStripMenuItem('Запустить обход')
$miStop = New-Object Windows.Forms.ToolStripMenuItem('Остановить обход')
$miRestart = New-Object Windows.Forms.ToolStripMenuItem('Перезапустить')
[void]$menu.Items.Add($miStart)
[void]$menu.Items.Add($miStop)
[void]$menu.Items.Add($miRestart)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$miTg = New-Object Windows.Forms.ToolStripMenuItem('Telegram: проверяю...')
[void]$menu.Items.Add($miTg)
$miTgWeb = New-Object Windows.Forms.ToolStripMenuItem('Telegram Web в браузере')
[void]$menu.Items.Add($miTgWeb)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$miPing = New-Object Windows.Forms.ToolStripMenuItem('Пинг ключевых сайтов (TCP RTT)')
$miSpeed = New-Object Windows.Forms.ToolStripMenuItem('Замер скорости и стратегий')
$miGames = New-Object Windows.Forms.ToolStripMenuItem('Игры: пинг до серверов')
$miLat = New-Object Windows.Forms.ToolStripMenuItem('Пинг: где тормозит (DNS/TCP/TLS)')
$miCoverage = New-Object Windows.Forms.ToolStripMenuItem('Покрытие сайтов (что в обходе)')
$miUpd = New-Object Windows.Forms.ToolStripMenuItem('Проверить обновления')
[void]$menu.Items.Add($miPing)
[void]$menu.Items.Add($miSpeed)
[void]$menu.Items.Add($miGames)
[void]$menu.Items.Add($miLat)
[void]$menu.Items.Add($miCoverage)
[void]$menu.Items.Add($miUpd)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$miMenu = New-Object Windows.Forms.ToolStripMenuItem('Открыть меню NekoBход')
$miFolder = New-Object Windows.Forms.ToolStripMenuItem('Открыть папку')
$miExit = New-Object Windows.Forms.ToolStripMenuItem('Выход')
[void]$menu.Items.Add($miMenu)
[void]$menu.Items.Add($miFolder)
[void]$menu.Items.Add($miExit)
$notify.ContextMenuStrip = $menu

function Update-Ui {
    $engine = Get-Engine
    switch ($engine.State) {
        'running' { $miStatus.Text = ('Обход: работает (PID ' + $engine.Pid + ')') }
        'foreign' { $miStatus.Text = ('Обход: работает другой winws2 (PID ' + $engine.Pid + ')') }
        default { $miStatus.Text = 'Обход: остановлен' }
    }
    $miStart.Enabled = ($engine.State -ne 'running')
    $miStop.Enabled = ($engine.State -ne 'stopped')

    if (Test-TgProxy) { $miTg.Text = 'Telegram: прокси работает (127.0.0.1:1443)' }
    else { $miTg.Text = 'Telegram: прокси выключен — нажмите, чтобы включить' }

    $tip = if ($engine.State -eq 'running') { 'NekoBход — обход работает' } else { 'NekoBход — обход остановлен' }
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }
    $notify.Text = $tip
}

$miStart.Add_Click({
    Invoke-Bat '--start'
    Show-Balloon 'Запускаю обход...'
})

$miStop.Add_Click({
    Invoke-Bat '--stop'
    Show-Balloon 'Останавливаю обход...'
})

$miRestart.Add_Click({
    Invoke-Bat '--restart'
    Show-Balloon 'Перезапускаю обход...'
})

$miTg.Add_Click({
    if (Test-TgProxy) {
        if (Test-Path $tgLink) {
            $url = ((Get-Content -LiteralPath $tgLink -Raw) -split "`r?`n" | Where-Object { $_ -match '^tg://' } | Select-Object -First 1)
            if ($url) { Start-Process $url; return }
        }
        Show-Balloon 'Прокси работает. Ссылка: logs\tg-link.txt'
    } else {
        Start-TgProxy
        Show-Balloon 'Запускаю прокси Telegram...'
    }
})

$miTgWeb.Add_Click({
    $url = ''
    if (Test-Path $tgWebUrl) {
        try { $url = (Get-Content -LiteralPath $tgWebUrl -Raw).Trim() } catch { }
    }
    if ($url -match '^https://') {
        Start-Process $url
    } else {
        Show-Balloon 'Telegram Web ещё не настроен: меню [T] -> [2].'
    }
})

$miPing.Add_Click({
    $nkbExe = Join-Path $root 'tools\nkb.exe'
    if (Test-Path -LiteralPath $nkbExe) {
        Start-Process -FilePath $env:ComSpec -ArgumentList ('/k ""{0}" ping' -f $nkbExe)
    }
})
$miSpeed.Add_Click({ Open-ConsoleScript (Join-Path $root 'tools\speedtest.ps1') '' })
$miGames.Add_Click({ Open-ConsoleScript (Join-Path $root 'tools\games.ps1') '-Ping' })
$miLat.Add_Click({ Open-ConsoleScript (Join-Path $root 'tools\latency.ps1') '-Set key' })
$miCoverage.Add_Click({ Open-ConsoleScript (Join-Path $root 'tools\coverage.ps1') '' })
$miUpd.Add_Click({ Open-ConsoleScript (Join-Path $root 'tools\update.ps1') '' })

$miMenu.Add_Click({ Start-Process -FilePath $bat })
$miFolder.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $root + '"') })
$miExit.Add_Click({
    try { Remove-Item -LiteralPath $trayPidFile -Force -ErrorAction SilentlyContinue } catch { }
    $notify.Visible = $false
    $notify.Dispose()
    [Windows.Forms.Application]::Exit()
})

$notify.Add_DoubleClick({
    $engine = Get-Engine
    $text = if ($engine.State -eq 'running') { 'Обход работает.' } else { 'Обход остановлен. Меню — правой кнопкой по иконке.' }
    Show-Balloon $text
})

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 2000
$timer.Add_Tick({ Update-Ui })
$timer.Start()

Update-Ui

if (-not $NoStart) {
    $engine = Get-Engine
    if ($engine.State -eq 'stopped' -and (Test-Path $bat)) {
        Invoke-Bat '--start'
    }
}

[Windows.Forms.Application]::Run()
