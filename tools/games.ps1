param(
    [switch]$Ping,
    [switch]$Coverage,
    [switch]$Status,
    [string]$Exclude = ''
)

# Игровой профиль NekoBход: следит, чтобы самые ходовые игровые домены были в
# обходе, и меряет пинг до игровых сервисов. Игровой UDP-трафик движок даже не
# захватывает: --wf-udp-out ограничен 443 и голосом Discord, поэтому CS,
# Fortnite и Minecraft идут мимо обхода с нулевой добавленной задержкой.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$listFile = Join-Path $root 'lists\hostlist-games.txt'
$confFile = Join-Path $root 'config\nekobhod.conf'
$excludeFile = Join-Path $root 'lists\ipset-exclude.txt'

$domains = @(
    # Riot Games
    'riotgames.com', 'auth.riotgames.com', 'leagueoflegends.com',
    'valorant.com', 'playvalorant.com',
    # EA
    'ea.com', 'origin.com', 'eaassets-a.akamaihd.net',
    # Ubisoft
    'ubisoft.com', 'ubi.com', 'ubisoftconnect.com',
    # Blizzard / Battle.net
    'battle.net', 'blizzard.com', 'actual.battle.net',
    # Roblox
    'roblox.com', 'rbxcdn.com',
    # Wargaming
    'wargaming.net',
    # HoYoverse
    'hoyoverse.com', 'mihoyo.com',
    # Rockstar
    'rockstargames.com'
)

function Write-Step([string]$text) {
    Write-Host ('  ' + $text)
}

if ($Exclude) {
    $ip = $Exclude.Trim()
    if ($ip -notmatch '^[0-9a-fA-F:.]+(/[0-9]{1,3})?$') {
        Write-Step 'Не похоже на IP или подсеть. Пример: 203.0.113.7 или 203.0.113.0/24'
        exit 2
    }
    if (-not (Test-Path $excludeFile)) {
        Write-Step 'Нет lists\ipset-exclude.txt — переустановите пакет.'
        exit 2
    }
    $known = @([IO.File]::ReadAllLines($excludeFile, [Text.Encoding]::UTF8) | ForEach-Object { $_.Trim() })
    if ($known -contains $ip) {
        Write-Step ('Адрес ' + $ip + ' уже исключён из обхода.')
        exit 0
    }
    Copy-Item $excludeFile ($excludeFile + '.bak') -Force
    [IO.File]::AppendAllText($excludeFile, ($ip + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    Write-Step ('Исключено из обхода: ' + $ip)
    Write-Step 'Резервная копия: lists\ipset-exclude.txt.bak'
    Write-Step 'Чтобы применить, перезапустите обход: пункт [3].'
    exit 0
}

if ($Status -or (-not $Ping -and -not $Coverage)) {
    Write-Host ''
    Write-Step 'Игровой профиль'
    Write-Host ''
    if (Test-Path $listFile) {
        $lines = [IO.File]::ReadAllLines($listFile, [Text.Encoding]::UTF8)
        $known = @($lines | Where-Object { $_ -and -not $_.StartsWith('#') })
        Write-Step ('доменов в обходе: ' + $known.Count)
        $missing = @($domains | Where-Object { $known -notcontains $_ })
        if ($missing.Count -eq 0) {
            Write-Step 'все популярные игровые сервисы покрыты'
        } else {
            $sample = ($missing | Select-Object -First 5) -join ', '
            Write-Step ('не хватает ' + $missing.Count + ': ' + $sample)
            Write-Step 'добавить: пункт [G] -> [2]'
        }
    } else {
        Write-Step 'нет lists\hostlist-games.txt — переустановите пакет'
    }
    if ((Test-Path $confFile) -and (Select-String -LiteralPath $confFile -Pattern 'hostlist-games' -Quiet)) {
        Write-Step 'конфиг использует этот список: да'
    } else {
        Write-Step 'конфиг НЕ использует этот список — проверьте config\nekobhod.conf'
    }
    Write-Host ''
    Write-Step 'UDP игр (CS, Fortnite, Minecraft) движок не захватывает вообще:'
    Write-Step '--wf-udp-out ограничен 443 и голосом Discord, поэтому игры идут мимо.'
    if ((Test-Path $confFile) -and (Select-String -LiteralPath $confFile -Pattern '^--wf-udp-out=443,19294-19344,50000-50100' -Quiet)) {
        Write-Step 'ограничение UDP в конфиге: да (игровой UDP не трогается)'
    } else {
        Write-Step 'ограничение UDP в конфиге: НЕТ — движок смотрит весь UDP, проверьте config\nekobhod.conf'
    }
    if (Test-Path $excludeFile) {
        $ipLines = @([IO.File]::ReadAllLines($excludeFile, [Text.Encoding]::UTF8) |
            Where-Object { $_ -and -not $_.TrimStart().StartsWith('#') })
        Write-Step ('IP в исключениях обхода: ' + $ipLines.Count)
        if ($ipLines.Count -gt 0) {
            foreach ($l in ($ipLines | Select-Object -First 5)) { Write-Host ('      ' + $l) }
        } else {
            Write-Step 'если пинг игры вырос — добавьте IP сервера: пункт [G] -> [4]'
        }
    }
    Write-Host ''
    exit 0
}

if ($Ping) {
    & (Join-Path $PSScriptRoot 'latency.ps1') -Set games
    exit $LASTEXITCODE
}

if ($Coverage) {
    if (-not (Test-Path $listFile)) {
        Write-Step 'Не найден lists\hostlist-games.txt.'
        exit 2
    }
    $lines = [IO.File]::ReadAllLines($listFile, [Text.Encoding]::UTF8)
    $known = @($lines | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { $_.Trim().ToLower() })
    $missing = @($domains | Where-Object { $known -notcontains $_.ToLower() })

    Write-Host ''
    if ($missing.Count -eq 0) {
        Write-Step 'Все игровые домены уже в списке — добавлять нечего.'
        Write-Host ''
        exit 0
    }

    Copy-Item $listFile ($listFile + '.bak') -Force
    $block = New-Object Collections.Generic.List[string]
    $block.Add('')
    $block.Add('# === ДОБАВЛЕНО NekoBход: игровой профиль ===')
    foreach ($d in $missing) { $block.Add($d) }
    [IO.File]::AppendAllText($listFile, (($block -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))

    Write-Step ('Добавлено доменов: ' + $missing.Count)
    foreach ($d in $missing) { Write-Host ('    + ' + $d) }
    Write-Step ('Резервная копия: lists\hostlist-games.txt.bak')
    Write-Host ''
    Write-Step 'Чтобы список заработал, перезапустите обход: пункт [3].'
    Write-Host ''
    exit 0
}
