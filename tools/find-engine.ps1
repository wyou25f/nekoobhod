# Finds the winws2.exe that belongs to this folder.
# Must work both elevated and non-elevated: a medium-integrity process cannot
# read Win32_Process.ExecutablePath of an elevated one, but it can query the
# image path through PROCESS_QUERY_LIMITED_INFORMATION.

$root = Split-Path -Parent $PSScriptRoot
$exe = $env:EXE
if (-not $exe) { $exe = Join-Path $root 'winws2.exe' }

$code = @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class NekoProcPath {
    [DllImport("kernel32.dll", SetLastError=true)]
    private static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    private static extern bool QueryFullProcessImageName(IntPtr handle, int flags, StringBuilder text, ref int size);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);
    public static string Get(int pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);
        if (h == IntPtr.Zero) return null;
        try {
            StringBuilder sb = new StringBuilder(1024);
            int size = sb.Capacity;
            if (QueryFullProcessImageName(h, 0, sb, ref size)) return sb.ToString(0, size);
            return null;
        } finally {
            CloseHandle(h);
        }
    }
}
"@
try { Add-Type -TypeDefinition $code -ErrorAction SilentlyContinue | Out-Null } catch { }

function Get-ImagePath([int]$procId) {
    try {
        $p = [NekoProcPath]::Get($procId)
        if ($p) { return $p }
    } catch { }
    try {
        $p = (Get-Process -Id $procId -ErrorAction Stop).Path
        if ($p) { return $p }
    } catch { }
    return $null
}

$match = $null
foreach ($proc in @(Get-Process -Name 'winws2' -ErrorAction SilentlyContinue)) {
    $path = Get-ImagePath $proc.Id
    if ($path -and $path -ieq $exe) { $match = $proc.Id; break }
}

# Fallback: pid file written by the launcher. Verify the process name and path.
if (-not $match) {
    $pidFile = Join-Path $root 'nekobhod.winpid'
    if (Test-Path -LiteralPath $pidFile) {
        $raw = (Get-Content -LiteralPath $pidFile -First 1 -ErrorAction SilentlyContinue)
        if ($raw) { $raw = $raw.Trim() }
        if ($raw -match '^\d+$') {
            $proc = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($proc -and $proc.ProcessName -ieq 'winws2') {
                $path = Get-ImagePath $proc.Id
                if (-not $path -or $path -ieq $exe) { $match = $proc.Id }
            }
        }
    }
}

if ($match) { $match }
