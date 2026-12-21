param(
    [string]$OutFile = '',
    [switch]$KeepPayload
)

# Сборка NekoBhod-Setup.exe.
# 1. payload.bin — gzip-архив всех файлов программы (без сайта, исходников
#    установщика и самого установщика).
# 2. setup-core.exe — управляемый установщик (Setup.cs, WinForms, .NET 4.x)
#    со встроенным payload.bin и иконкой «котик в каске с гаечным ключом».
# 3. NekoBhod-Setup.exe — нативный лаунчер (launcher.c, без CRT), который
#    проверяет .NET Framework 4.x, при отсутствии предлагает скачать и
#    поставить .NET Framework 4.8, а затем запускает встроенный setup-core.exe.
#
# Использование: powershell -NoProfile -ExecutionPolicy Bypass -File installer\build-setup.ps1
# Для сборки нужны csc.exe из .NET Framework 4.x и gcc/windres (MinGW-w64).

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
if (-not $OutFile) { $OutFile = Join-Path $root 'NekoBhod-Setup.exe' }

$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) {
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc)) { throw 'Не найден csc.exe из .NET Framework 4.x' }

$gcc = Get-Command gcc -ErrorAction SilentlyContinue
$windres = Get-Command windres -ErrorAction SilentlyContinue
if (-not $gcc -or -not $windres) {
    throw 'Для сборки NekoBhod-Setup.exe нужны gcc и windres (MinGW-w64) в PATH'
}

function Test-PayloadExcluded([string]$rel) {
    $r = $rel -replace '\\', '/'
    if ($r -eq '.gitignore' -or $r -eq '.gitattributes') { return $true }
    if ($r -eq 'NekoBhod-Setup.exe') { return $true }
    if ($r -match '^installer/') { return $true }
    if ($r -match '^docs/(.+\.html|\.nojekyll|robots\.txt|sitemap\.xml|assets/)') { return $true }
    if ($r -match '^docs/download/') { return $true }
    if ($r -eq 'docs/version.json') { return $true }
    if ($r -match '(^|/)(Thumbs\.db|desktop\.ini)$') { return $true }
    if ($r -match '\.(bak|state|log|winpid|pid|traypid)$') { return $true }
    if ($r -eq 'config/sdk.macros') { return $true }
    return $false
}

function ConvertTo-RcPath([string]$p) {
    return ($p -replace '\\', '/')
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

    $ico = Join-Path $root 'nekobhod-setup.ico'
    $manifest = Join-Path $here 'setup.manifest'
    $source = Join-Path $here 'Setup.cs'
    $core = Join-Path $tmp 'setup-core.exe'

    # 1. Управляемый установщик (запускается нативным лаунчером).
    $cscArgs = @(
        '/nologo', '/optimize+', '/target:winexe', '/platform:anycpu', '/codepage:65001',
        ('/win32icon:' + $ico),
        ('/win32manifest:' + $manifest),
        ('/resource:' + $payload + ',payload.bin'),
        ('/resource:' + $ico + ',nekobhod-setup.ico'),
        '/r:System.Windows.Forms.dll',
        '/r:System.Drawing.dll',
        ('/out:' + $core),
        $source
    )
    & $csc @cscArgs
    if ($LASTEXITCODE -ne 0) { throw ('csc.exe завершился с кодом ' + $LASTEXITCODE) }
    Write-Host ('  управляемое ядро: ' + (Get-Item -LiteralPath $core).Length + ' байт')

    # 2. Ресурсы нативного лаунчера: иконка, манифест, версия и встроенное ядро.
    $rcPath = Join-Path $tmp 'launcher.rc'
    $rcText = @"
#pragma code_page(65001)
1 ICON "$(ConvertTo-RcPath $ico)"
1 24 "$(ConvertTo-RcPath $manifest)"
101 RCDATA "$(ConvertTo-RcPath $core)"
1 VERSIONINFO
FILEVERSION 3,0,0,0
PRODUCTVERSION 3,0,0,0
FILEFLAGSMASK 0x3fL
FILEFLAGS 0x0L
FILEOS 0x40004L
FILETYPE 0x1L
FILESUBTYPE 0x0L
BEGIN
  BLOCK "StringFileInfo"
  BEGIN
    BLOCK "040904b0"
    BEGIN
      VALUE "CompanyName", "NekoBход"
      VALUE "FileDescription", "Установщик NekoBход"
      VALUE "FileVersion", "3.0.0.0"
      VALUE "InternalName", "NekoBhod-Setup"
      VALUE "OriginalFilename", "NekoBhod-Setup.exe"
      VALUE "ProductName", "NekoBход"
      VALUE "ProductVersion", "3.0"
    END
  END
  BLOCK "VarFileInfo"
  BEGIN
    VALUE "Translation", 0x409, 1200
  END
END
"@
    [IO.File]::WriteAllText($rcPath, $rcText.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))

    $launcherObj = Join-Path $tmp 'launcher.o'
    $resObj = Join-Path $tmp 'launcher-res.o'
    & $gcc.Source '-c' '-nostdlib' '-ffreestanding' '-fno-builtin' '-fno-stack-protector' '-fno-asynchronous-unwind-tables' '-fno-ident' '-finput-charset=UTF-8' '-fexec-charset=UTF-8' '-Os' '-Wall' '-Wextra' '-o' $launcherObj (Join-Path $here 'launcher.c')
    if ($LASTEXITCODE -ne 0) { throw ('gcc: launcher.c завершился с кодом ' + $LASTEXITCODE) }
    & $windres.Source '--codepage=65001' '-O' 'coff' '-i' $rcPath '-o' $resObj
    if ($LASTEXITCODE -ne 0) { throw ('windres завершился с кодом ' + $LASTEXITCODE) }

    if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }
    & $gcc.Source '-nostdlib' '-s' '-Wl,-e,WinMainCRTStartup' '-Wl,--subsystem,windows' '-Wl,--nxcompat' '-Wl,--dynamicbase' '-o' $OutFile $launcherObj $resObj '-lkernel32' '-luser32' '-ladvapi32' '-lshell32' '-lurlmon' '-lole32' '-lcomctl32' '-lgcc'
    if ($LASTEXITCODE -ne 0) { throw ('gcc: компоновка завершилась с кодом ' + $LASTEXITCODE) }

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
