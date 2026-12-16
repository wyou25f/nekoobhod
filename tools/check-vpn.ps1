# Detects VPN, TUN adapters and a system proxy that make DPI bypass ineffective.
# Output is ASCII only: the batch file prints the Russian explanation.

$found = New-Object System.Collections.Generic.List[string]

$proxy = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
if ($proxy -and $proxy.ProxyEnable -eq 1 -and $proxy.ProxyServer) {
    $found.Add("PROXY: $($proxy.ProxyServer)")
}

$vpnPattern = 'TAP|TUN|WireGuard|VPN|Happ|Radmin|Tailscale|ZeroTier|OpenVPN|Wintun|Amnezia|Xray'

$defaults = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue
$best = $defaults | Sort-Object { [int]$_.RouteMetric + [int]$_.InterfaceMetric } | Select-Object -First 1
if ($best) {
    $adapter = Get-NetAdapter -InterfaceIndex $best.ifIndex -ErrorAction SilentlyContinue
    if ($adapter -and $adapter.InterfaceDescription -match $vpnPattern) {
        $found.Add("ROUTE: 0.0.0.0/0 via $($adapter.Name) [$($adapter.InterfaceDescription)]")
    }
}

# A VPN client process alone is not a problem: Happ/Radmin/WireGuard may be
# installed and running without an active tunnel. Only an actual default route
# through a VPN adapter or a system proxy changes the traffic, and those are
# checked above. This avoids false alarms.

if ($found.Count -gt 0) {
    $found | Select-Object -Unique | ForEach-Object { "DETECT: $_" }
    exit 1
}

exit 0
