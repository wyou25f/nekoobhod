param(
    [ValidateSet('status', 'apply', 'remove')]
    [string]$Action = 'status',
    # только для тестов/отладки: работать с копией hosts
    [string]$HostsFile = ''
)

# Тонкая обёртка для пункта [D] (ускорение Discord).
# Вся логика теперь в tools\fastping.ps1: он замеряет все адреса,
# которые DNS выдаёт для хостов Discord, выбирает самый быстрый рабочий
# и закрепляет его в hosts блоком "# NekoBhod fast Discord begin/end".
# Контракт вывода сохранён: status -> "FIXED n hosts, first ip host"
# или "NOT FIXED"; коды выхода 0/1/3/5.

$fp = Join-Path $PSScriptRoot 'fastping.ps1'
if (-not (Test-Path -LiteralPath $fp)) {
    Write-Host 'ERROR: не найден tools\fastping.ps1'
    exit 3
}
if ($HostsFile) {
    & $fp -Action $Action -Set discord -HostsFile $HostsFile
} else {
    & $fp -Action $Action -Set discord
}
exit $LASTEXITCODE
