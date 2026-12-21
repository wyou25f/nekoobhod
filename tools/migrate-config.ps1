# Одноразовая миграция старого конфига NekoBход.
# В ранних сборках 3.0 автоподбор мог записать tcp_seq=-10000 в TLS-стратегию.
# На Ростелекоме это открывало YouTube/Google, но ломало Cloudflare-сервисы
# (Discord, X, CurseForge и др.). Убираем этот параметр, сохраняя остальные
# настройки и создавая резервную копию config\nekobhod.conf.bak.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$conf = Join-Path $root 'config\nekobhod.conf'
$stateFiles = @(
    (Join-Path $root 'config\autotune.state'),
    (Join-Path $root 'config\strategy.state')
)
$logFile = Join-Path $root 'logs\migration.log'
$changed = 0

function Remove-BadSeq([string]$path, [bool]$backup) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    if ($text.IndexOf('tcp_seq=-10000', [StringComparison]::Ordinal) -lt 0) { return $false }
    if ($backup) {
        try { Copy-Item -LiteralPath $path -Destination ($path + '.bak') -Force } catch { }
    }
    $fixed = $text.Replace(':tcp_seq=-10000', '').Replace('tcp_seq=-10000:', '')
    if ($fixed -eq $text) { $fixed = $text.Replace('tcp_seq=-10000', '') }
    [IO.File]::WriteAllText($path, $fixed, (New-Object Text.UTF8Encoding($false)))
    return $true
}

try {
    if (Remove-BadSeq $conf $true) {
        $script:changed++
        $dir = Split-Path -Parent $logFile
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $line = ('[{0}] config\nekobhod.conf: removed tcp_seq=-10000 from TLS strategy; backup: nekobhod.conf.bak' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
        [IO.File]::AppendAllText($logFile, ($line + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    }
    foreach ($sf in $stateFiles) {
        if (Remove-BadSeq $sf $false) { $script:changed++ }
    }
} catch {
    # Миграция не должна мешать запуску обхода.
    exit 1
}
if ($changed -gt 0) {
    Write-Host '  Старая стратегия с tcp_seq исправлена (резервная копия: config\nekobhod.conf.bak).'
}
exit 0
