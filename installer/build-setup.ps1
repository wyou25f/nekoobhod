param(
    [string]$OutFile = '',
    [switch]$KeepPayload
)

# Сборка NekoBhod-Setup.exe: в установщик встраивается gzip-архив всех файлов
# программы (без сайта, исходников установщика и самого установщика).
# Использование: powershell -NoProfile -ExecutionPolicy Bypass -File installer\build-setup.ps1

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
if (-not $OutFile) { $OutFile = Join-Path $root 'NekoBhod-Setup.exe' }

$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc)) { throw 'Не найден csc.exe из .NET Framework 4.x' }

function Test-PayloadExcluded([string]$rel) {
    $r = $rel -replace '\\', '/'
    if ($r -eq '.gitignore' -or $r -eq '.gitattributes') { return $true }
    if ($r -eq 'NekoBhod-Setup.exe') { return $true }
    if ($r -match '^installer/') { return $true }
    if ($r -match '^docs/(.+\.html|\.nojekyll|robots\.txt|sitemap\.xml|assets/)') { return $true }
    if ($r -match '(^|/)(Thumbs\.db|desktop\.ini)$') { return $true }
    if ($r -match '\.(bak|state|log|winpid|pid|traypid)$') { return $true }
    if ($r -eq 'config/sdk.macros') { return $true }
    return $false
}

$gitFiles = @(& git -C $root -c core.quotepath=false ls-files --cached --others --exclude-standard)
if ($LASTEXITCODE -ne 0) { throw 'Не удалось получить список файлов через git ls-files' }

$files = @()
$totalRaw = [long]0
foreach ($rel in ($gitFiles | Sort-Object -Unique)) {
    if (-not $rel) { continue }
    if (Test-PayloadExcluded $rel) { continue }
    $src = Join-Path $root ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
    $files += $rel
    $totalRaw += (Get-Item -LiteralPath $src).Length
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('nekobhod-setup-build-' + $PID)
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$payload = Join-Path $tmp 'payload.bin'

try {
    $fs = [IO.File]::Create($payload)
    $bw = New-Object System.IO.BinaryWriter($fs)
    try {
        $bw.Write([Text.Encoding]::ASCII.GetBytes('NKBHOOD1'))
        $bw.Write([int]$files.Count)
        foreach ($rel in $files) {
            $src = Join-Path $root ($rel -replace '/', '\')
            $raw = [IO.File]::ReadAllBytes($src)
            $ms = New-Object System.IO.MemoryStream
            $gz = [System.IO.Compression.GZipStream]::new($ms, [System.IO.Compression.CompressionMode]::Compress, $true)
            try { $gz.Write($raw, 0, $raw.Length) } finally { $gz.Dispose() }
            $cmp = $ms.ToArray()
            $ms.Dispose()
            $nameBytes = [Text.Encoding]::UTF8.GetBytes(($rel -replace '\\', '/'))
            $bw.Write([int]$nameBytes.Length)
            $bw.Write($nameBytes)
            $bw.Write([int]$raw.Length)
            $bw.Write([int]$cmp.Length)
            $bw.Write($cmp)
        }
    } finally {
        $bw.Dispose()
        $fs.Dispose()
    }

    $payloadInfo = Get-Item -LiteralPath $payload
    Write-Host ('  файлов в архиве: ' + $files.Count + ', исходный размер: ' + [Math]::Round($totalRaw / 1MB, 2) + ' МБ, архив: ' + [Math]::Round($payloadInfo.Length / 1MB, 2) + ' МБ')

    $ico = Join-Path $root 'nekobhod.ico'
    $manifest = Join-Path $here 'setup.manifest'
    $source = Join-Path $here 'Setup.cs'
    if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }

    $cscArgs = @(
        '/nologo', '/optimize+', '/target:winexe', '/platform:anycpu', '/codepage:65001',
        ('/win32icon:' + $ico),
        ('/win32manifest:' + $manifest),
        ('/resource:' + $payload + ',payload.bin'),
        ('/resource:' + $ico + ',nekobhod.ico'),
        '/r:System.Windows.Forms.dll',
        '/r:System.Drawing.dll',
        ('/out:' + $OutFile),
        $source
    )
    & $csc @cscArgs
    if ($LASTEXITCODE -ne 0) { throw ('csc.exe завершился с кодом ' + $LASTEXITCODE) }

    $out = Get-Item -LiteralPath $OutFile
    $hash = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash
    Write-Host ('  готово: ' + $out.FullName)
    Write-Host ('  размер: ' + $out.Length + ' байт (' + [Math]::Round($out.Length / 1MB, 2) + ' МБ)')
    Write-Host ('  SHA-256: ' + $hash)
} finally {
    if (-not $KeepPayload -and (Test-Path -LiteralPath $tmp)) {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
