param(
    [switch]$NoOpen,
    [switch]$Deploy,
    [switch]$Status,
    [string]$Url
)

# Telegram Web (webk.telegram.org) is served from Telegram IPs, and Russia
# blocks those IPs, so a browser cannot open the site even when DPI tricks
# work for other services. The only fix is to reach Telegram from outside the
# blocked range. This script deploys a small Cloudflare Worker
# (tools\tgweb\worker.js) that re-serves the same Telegram Web client from
# *.workers.dev and tunnels its MTProto WebSockets through Cloudflare.
#
# Traffic stays MTProto-encrypted: the Worker only relays bytes. A free
# Cloudflare account is required; the first run asks to log in in the browser.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root 'tools\tgweb'
$urlFile = Join-Path $dir 'url.txt'
$logFile = Join-Path $dir 'wrangler.log'
$workerName = 'nekobhod-tg'

New-Item -ItemType Directory -Path $dir -Force | Out-Null

function Write-Step([string]$text) {
    Write-Host ('  ' + $text)
}

function Get-SavedUrl {
    if (Test-Path $urlFile) {
        $v = (Get-Content -LiteralPath $urlFile -Raw).Trim()
        if ($v) { return $v.TrimEnd('/') }
    }
    return ''
}

function Test-Relay([string]$base) {
    if (-not $base) { return $false }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    try {
        if (Test-Path $curl) {
            $out = & $curl --ssl-no-revoke --noproxy '*' -s --max-time 12 "$base/__nb/health" 2>$null
            return (($out -join ' ') -match 'ok')
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
        $wc = New-Object Net.WebClient
        $wc.Headers.Add('User-Agent', 'NekoBhod')
        $res = $wc.DownloadString("$base/__nb/health")
        return ($res -match 'ok')
    } catch {
        return $false
    }
}

function Get-Tool([string]$name) {
    $p = Get-Command $name -ErrorAction SilentlyContinue
    if ($p) { return $p.Source }
    return ''
}

function Invoke-Wrangler([string]$argLine, [int]$timeoutSec = 900) {
    $npx = Get-Tool 'npx.cmd'
    if (-not $npx) { $npx = Get-Tool 'npx' }
    if (-not $npx) { return @{ ok = $false; text = 'npx not found'; code = -1 } }

    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/c ""{0}" --yes wrangler@4 {1}"' -f $npx, $argLine
    $psi.WorkingDirectory = $dir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = [Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $done = $proc.WaitForExit($timeoutSec * 1000)
    if (-not $done) { try { $proc.Kill() } catch { } }
    $text = ''
    try { $text = $stdout.Result } catch { }
    try { $text = $text + $stderr.Result } catch { }
    if (Test-Path $logFile) { Remove-Item $logFile -Force }
    [IO.File]::WriteAllText($logFile, $text, (New-Object Text.UTF8Encoding($false)))
    $code = if ($done) { $proc.ExitCode } else { -1 }
    return @{ ok = ($done -and $code -eq 0); text = $text; code = $code }
}

function Show-Manual {
    $worker = Join-Path $dir 'worker.js'
    if (Test-Path $worker) {
        try { Set-Clipboard -Value (Get-Content -LiteralPath $worker -Raw) } catch { }
    }
    Write-Step 'Автоматический деплой не получился. Можно сделать вручную за минуту:'
    Write-Step ''
    Write-Step '  1. Откройте https://dash.cloudflare.com/?to=/:account/workers-and-pages'
    Write-Step '  2. Create application -> Worker -> Deploy (Start with Hello World)'
    Write-Step '  3. Edit code, удалите всё и вставьте код из буфера (он уже скопирован)'
    Write-Step '  4. Deploy, скопируйте адрес вида https://имя.ЛОГИН.workers.dev'
    Write-Step '  5. Запустите: tg-web.ps1 -Url https://имя.ЛОГИН.workers.dev'
    Write-Step ''
    Write-Step ('  Файл с кодом: ' + $worker)
}

function Invoke-Deploy {
    $worker = Join-Path $dir 'worker.js'
    $toml = Join-Path $dir 'wrangler.toml'
    if (-not (Test-Path $worker) -or -not (Test-Path $toml)) {
        Write-Step 'Не найдены tools\tgweb\worker.js или wrangler.toml.'
        return $null
    }
    if (-not (Get-Tool 'node.exe')) {
        Write-Step 'Для деплоя нужен Node.js 20+ (https://nodejs.org). Без него — вручную:'
        Write-Step ''
        Show-Manual
        return $null
    }

    $env:NO_COLOR = '1'
    $env:WRANGLER_HIDE_BANNER = 'true'
    $env:WRANGLER_SEND_METRICS = 'false'
    $env:CI = '1'

    Write-Step 'Проверяю вход в Cloudflare (первый раз может занять минуту)...'
    $who = Invoke-Wrangler 'whoami' 240
    $logged = ($who.text -match 'You are logged in')

    if (-not $logged) {
        Write-Step 'Нужен вход в Cloudflare. Сейчас откроется браузер — подтвердите доступ.'
        $env:CI = ''
        $login = Invoke-Wrangler 'login' 600
        $env:CI = '1'
        if (-not ($login.text -match 'Successfully logged in|You are logged in')) {
            Write-Step 'Вход не выполнен.'
            Write-Step ''
            Show-Manual
            return $null
        }
    }

    Write-Step 'Загружаю Worker на Cloudflare...'
    $dep = Invoke-Wrangler 'deploy' 900
    $found = ''
    if ($dep.text) {
        $m = [regex]::Match($dep.text, 'https://[A-Za-z0-9._-]+\.workers\.dev')
        if ($m.Success) { $found = $m.Value.TrimEnd('/') }
    }
    if (-not $found) {
        Write-Step 'Не удалось получить адрес Worker. Последние строки лога:'
        if ($dep.text) {
            ($dep.text -split "`n" | Select-Object -Last 18) | ForEach-Object { Write-Host ('    ' + $_.TrimEnd()) }
        }
        Write-Step ''
        Show-Manual
        return $null
    }

    [IO.File]::WriteAllText($urlFile, $found + "`r`n", (New-Object Text.UTF8Encoding($false)))
    Write-Step ('Worker развёрнут: ' + $found)
    return $found
}

if ($Url) {
    $Url = $Url.Trim().TrimEnd('/')
    if ($Url -notmatch '^https://') { $Url = 'https://' + $Url }
    [IO.File]::WriteAllText($urlFile, $Url + "`r`n", (New-Object Text.UTF8Encoding($false)))
    if (Test-Relay $Url) {
        Write-Step ('Адрес сохранён и отвечает: ' + $Url)
    } else {
        Write-Step ('Адрес сохранён, но не отвечает: ' + $Url)
        Write-Step 'Проверьте, что Worker задеплоен и адрес скопирован полностью.'
        exit 2
    }
    exit 0
}

$current = Get-SavedUrl

if ($Status) {
    if (-not $current) {
        Write-Step 'Telegram Web через Cloudflare ещё не развёрнут.'
        Write-Step 'Запустите tg-web.ps1 (или пункт [T] в меню) — Worker создастся автоматически.'
        exit 3
    }
    if (Test-Relay $current) {
        Write-Host ('OK ' + $current)
        exit 0
    }
    Write-Host ('STALE ' + $current)
    exit 4
}

if (-not $Deploy -and $current -and (Test-Relay $current)) {
    Write-Step ('Telegram Web: ' + $current)
    if (-not $NoOpen) {
        Write-Step 'Открываю в браузере...'
        Start-Process $current
    }
    exit 0
}

if ($current -and -not $Deploy -and -not (Test-Relay $current)) {
    Write-Step 'Сохранённый адрес не отвечает, разворачиваю Worker заново...'
}

$url = Invoke-Deploy
if (-not $url) { exit 1 }

Write-Step 'Проверяю...'
for ($i = 0; $i -lt 10 -and -not (Test-Relay $url); $i++) { Start-Sleep -Seconds 2 }
if (-not (Test-Relay $url)) {
    Write-Step 'Worker создан, но пока не отвечает. Попробуйте открыть адрес вручную через минуту.'
    exit 1
}

if ($NoOpen) {
    Write-Step 'Готово. Адрес сохранён в tools\tgweb\url.txt.'
} else {
    Write-Step 'Готово. Открываю Telegram Web в браузере...'
    Start-Process $url
}
Write-Step ''
Write-Step 'Войдите по QR-коду с телефона или по номеру. Это официальный клиент'
Write-Step 'Telegram, трафик остаётся зашифрованным, посредника нет — только'
Write-Step 'Cloudflare, который передаёт байты.'
