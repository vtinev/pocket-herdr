#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Lets a phone reach sshd inside WSL through this PC, for WSL's default (NAT) networking.

.DESCRIPTION
  Forwards a port on this PC to Windows' own 127.0.0.1, which WSL relays to sshd inside
  WSL. Because it never names WSL's own address, it keeps working when WSL restarts and
  gets a new one. Adds one firewall rule for that port, and checks the whole path by
  reading sshd's greeting through it.

  WSL must be running for the phone to connect. With mirrored networking you do not need
  this script: see "WSL on Windows" in the README.

.EXAMPLE
  .\wsl-ssh.ps1                          # port 2222, from this PC's local network
.EXAMPLE
  .\wsl-ssh.ps1 -AllowFrom 10.6.0.2      # only from one address, such as a VPN peer
.EXAMPLE
  .\wsl-ssh.ps1 -Remove                  # undo both
#>
param(
  # The port the phone connects to on this PC.
  [ValidateRange(1, 65535)][int]$Port = 2222,
  # sshd's port inside WSL.
  [ValidateRange(1, 65535)][int]$WslPort = 22,
  # Who may connect: LocalSubnet, an address, or a range such as 192.168.1.0/24.
  [string]$AllowFrom = 'LocalSubnet',
  [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$rule = "PocketDevDesk WSL SSH (port $Port)"

if ($Remove) {
  netsh interface portproxy delete v4tov4 listenaddress=0.0.0.0 listenport=$Port | Out-Null
  Get-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  Write-Host "Removed the forward and the firewall rule for port $Port."
  return
}

# The relay from Windows' 127.0.0.1 into WSL only exists while WSL runs.
& wsl.exe -e true
if ($LASTEXITCODE -ne 0) { throw 'Could not start WSL.' }
$sshd = Test-NetConnection 127.0.0.1 -Port $WslPort -InformationLevel Quiet -WarningAction SilentlyContinue
if (-not $sshd) {
  throw "Nothing answers on port $WslPort in WSL. Start sshd there: sudo systemctl enable --now ssh"
}

# Port forwarding is done by the IP Helper service.
Set-Service iphlpsvc -StartupType Automatic
Start-Service iphlpsvc

netsh interface portproxy set v4tov4 listenaddress=0.0.0.0 listenport=$Port connectaddress=127.0.0.1 connectport=$WslPort | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Could not set up forwarding for port $Port." }

Get-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName $rule -Direction Inbound -Protocol TCP -LocalPort $Port `
  -RemoteAddress $AllowFrom -Action Allow -Profile Any | Out-Null

# Check the whole path: this PC's address, the forward, the relay, sshd's greeting.
$address = Get-NetIPAddress -AddressFamily IPv4 |
  Where-Object { $_.PrefixOrigin -ne 'WellKnown' -and $_.InterfaceAlias -notmatch 'vEthernet|Loopback' } |
  Select-Object -First 1 -ExpandProperty IPAddress
$target = if ($address) { $address } else { '127.0.0.1' }
$greeting = $null
try {
  $client = [Net.Sockets.TcpClient]::new()
  if ($client.ConnectAsync($target, $Port).Wait(5000)) {
    $stream = $client.GetStream()
    $stream.ReadTimeout = 5000
    $greeting = [IO.StreamReader]::new($stream).ReadLine()
  }
} catch {
} finally {
  if ($client) { $client.Dispose() }
}

if ($greeting -like 'SSH-*') {
  Write-Host "Ready. In the app, use address $target, port $Port and your WSL user name."
  Write-Host "(Allowed from: $AllowFrom. Undo with: .\wsl-ssh.ps1 -Port $Port -Remove)"
} else {
  Write-Warning "Set up, but sshd did not answer through ${target}:$Port. Run it again, or use mirrored networking."
  exit 1
}
