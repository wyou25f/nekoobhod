param(
    [ValidateSet('status', 'apply', 'remove', 'probe')]
    [string]$Action = 'status',
    [ValidateSet('x', 'modrinth', 'curseforge')]
    [string]$Site = 'x'
)

# Some providers block the Cloudflare anycast IP that DNS returns for a site
# (for example 172.66.0.227 for x.com) or poison its DNS answer.
# Other Cloudflare edge IPs still work. This tool tests them through the
# running NekoBход engine and pins a working address in the Windows hosts
# file. Fully reversible, one marker block per site.

$ErrorActionPreference = 'Stop'
$hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'winws2.exe'
$pidFile = Join-Path $root 'nekobhod.winpid'

$sites = @{
    'x' = @{
        Title    = 'x.com'
        Marker   = 'x.com'
        Domains  = @('x.com', 'www.x.com')
        Probe    = 'x.com'
        Url      = 'https://x.com'
        Needle   = $null
    }
    'modrinth' = @{
        Title    = 'Modrinth'
        Marker   = 'modrinth'
        Domains  = @(
            'modrinth.com', 'www.modrinth.com', 'api.modrinth.com',
            'cdn.modrinth.com', 'cdn-raw.modrinth.com',
            'launcher.modrinth.com', 'launcher-files.modrinth.com'
        )
        Probe    = 'api.modrinth.com'
        Url      = 'https://api.modrinth.com/v2/tag/category'
        Needle   = 'minecraft'
    }
    'curseforge' = @{
        Title    = 'CurseForge'
        Marker   = 'curseforge'
        Domains  = @(
            'curseforge.com', 'www.curseforge.com', 'api.curseforge.com',
            'edge.forgecdn.net', 'mediafilez.forgecdn.net'
        )
        Probe    = 'api.curseforge.com'
        Url      = 'https://api.curseforge.com/'
        Needle   = $null
    }
}

if (-not $sites.ContainsKey($Site)) { Write-Host 'ERROR: unknown site'; exit 2 }
$cfg = $sites[$Site]
$markBegin = '# NekoBhod ' + $cfg.Marker + ' begin'
$markEnd = '# NekoBhod ' + $cfg.Marker + ' end'

# Cloudflare edge addresses that are usually reachable even when the address
# from DNS is blocked. Order matters: the first working one wins.
$candidates = @(
    '104.18.32.7', '104.18.33.7', '104.16.0.1', '104.21.0.1',
    '172.67.0.1', '172.64.80.1', '162.159.140.229', '188.114.96.1',
    '104.17.0.1', '162.159.36.1'
)

function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-OwnPids {
    $ids = New-Object System.Collections.Generic.List[int]
    if (Test-Path $pidFile) {
        $raw = (Get-Content -LiteralPath $pidFile -First 1 -ErrorAction SilentlyContinue)
        if ($raw) { $raw = $raw.Trim() }
        if ($raw -match '^\d+$') {
            $p = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -ieq 'winws2') { $ids.Add([int]$raw) }
        }
    }
    foreach ($p in (Get-CimInstance Win32_Process -Filter "Name='winws2.exe'" -ErrorAction SilentlyContinue)) {
        if ($p.ExecutablePath -and $p.ExecutablePath -ieq $exe -and -not $ids.Contains([int]$p.ProcessId)) {
            $ids.Add([int]$p.ProcessId)
        }
    }
    return $ids
}

function Test-OwnEngine {
    if ((Get-OwnPids).Count -gt 0) { return $true }
    return (@(Get-Process -Name 'winws2' -ErrorAction SilentlyContinue).Count -gt 0)
}

function Get-HostsWithoutBlock {
    $kept = New-Object System.Collections.Generic.List[string]
    $inside = $false
    foreach ($line in (Get-Content -LiteralPath $hosts -ErrorAction SilentlyContinue)) {
        if ($line -eq $markBegin) { $inside = $true; continue }
        if ($line -eq $markEnd) { $inside = $false; continue }
        if (-not $inside) { $kept.Add($line) }
    }
    return $kept
}

function Get-FixedIp {
    $inside = $false
    foreach ($line in (Get-Content -LiteralPath $hosts -ErrorAction SilentlyContinue)) {
        if ($line -eq $markBegin) { $inside = $true; continue }
        if ($line -eq $markEnd) { $inside = $false; continue }
        if ($inside -and $line -match '^\s*([0-9.]+)\s+\S') { return $Matches[1] }
    }
    return $null
}

if ($Action -eq 'status') {
    $ip = Get-FixedIp
    if ($ip) { Write-Host "FIXED $ip"; exit 0 }
    Write-Host 'NOT FIXED'
    exit 1
}

if ($Action -eq 'remove') {
    if (-not (Test-Admin)) { Write-Host 'ERROR: administrator rights are required'; exit 5 }
    $kept = Get-HostsWithoutBlock
    [IO.File]::WriteAllLines($hosts, $kept, [Text.Encoding]::ASCII)
    & ipconfig /flushdns 2>$null | Out-Null
    Write-Host 'REMOVED'
    exit 0
}

function Find-WorkingIp {
    foreach ($ip in $candidates) {
        $raw = & $curl --ssl-no-revoke --noproxy '*' --resolve "$($cfg.Probe):443:$ip" `
            -s -o NUL -w '%{http_code}' --connect-timeout 4 --max-time 8 $cfg.Url 2>$null
        if ($raw -match '^[23][0-9][0-9]$') {
            if ($cfg.Needle) {
                $body = & $curl --ssl-no-revoke --noproxy '*' --resolve "$($cfg.Probe):443:$ip" `
                    -s --connect-timeout 4 --max-time 8 $cfg.Url 2>$null
                if (-not ($body -match $cfg.Needle)) { continue }
            }
            return $ip
        }
    }
    return $null
}

if ($Action -eq 'probe') {
    $ip = Find-WorkingIp
    if ($ip) { Write-Host "FIXED $ip"; exit 0 }
    Write-Host 'ERROR: no working Cloudflare IP found right now.'
    exit 1
}

if ($Action -eq 'apply') {
    if (-not (Test-Admin)) { Write-Host 'ERROR: administrator rights are required'; exit 5 }

    if (-not (Test-OwnEngine)) {
        Write-Host 'ERROR: NekoBход is not running. Start it with [1] first.'
        exit 3
    }

    $chosen = Find-WorkingIp
    if (-not $chosen) {
        Write-Host 'ERROR: no working Cloudflare IP found right now.'
        exit 1
    }

    $rest = Get-HostsWithoutBlock
    $block = New-Object System.Collections.Generic.List[string]
    $block.Add($markBegin)
    foreach ($d in $cfg.Domains) { $block.Add("$chosen $d") }
    $block.Add($markEnd)
    [IO.File]::WriteAllLines($hosts, ($block + $rest), [Text.Encoding]::ASCII)
    & ipconfig /flushdns 2>$null | Out-Null
    Write-Host "FIXED $chosen"
    exit 0
}
