# Opt-in application-scoped guard. Never changes the machine-wide default policy.
# Run as Administrator. The listed browser/apps must use Sohrabi's local HTTP
# proxy or remote-DNS SOCKS. All their non-loopback traffic (including LAN/STUN)
# is blocked even after Sohrabi crashes. DNS Client service is outside this scope.
[CmdletBinding()]
param(
 [string[]]$ProgramPaths = @(),
 [switch]$Remove,
 [ValidatePattern('^[A-Za-z0-9_-]{1,40}$')][string]$PolicyId = 'Sohrabi-Guard'
)
$ErrorActionPreference='Stop'
$admin=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $admin.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
 throw 'Run this script as Administrator. No policy was changed.'
}
if ($Remove) {
 Get-NetFirewallRule -Group $PolicyId -ErrorAction SilentlyContinue | Remove-NetFirewallRule
 Write-Output "Removed only the application rules in $PolicyId."; exit
}
if ($ProgramPaths.Count -eq 0) {throw 'Supply explicit browser/application .exe paths with -ProgramPaths.'}
# Validate every path before adding the first rule (no partial invalid input).
$paths=@($ProgramPaths | ForEach-Object {
 $resolved=(Resolve-Path -LiteralPath $_).Path
 if (-not (Test-Path -LiteralPath $resolved -PathType Leaf) -or [IO.Path]::GetExtension($resolved) -ne '.exe') {throw "Not an exe: $resolved"}
 if ([IO.Path]::GetFileName($resolved) -match '^(sohrabi|sohrabi-core|aether|psiphon-tunnel-core)\.exe$') {throw 'Do not block the tunnel engine or its native helpers.'}
 $resolved
})
$created=@()
try {
 foreach($program in $paths) {
  $hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($program.ToLowerInvariant()))).Replace('-','').Substring(0,16)
  $name="$PolicyId-$hash"
  if (Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue) {continue}
  New-NetFirewallRule -Name $name -DisplayName "Sohrabi guard: $([IO.Path]::GetFileName($program))" -Group $PolicyId `
   -Direction Outbound -Action Block -Program $program -Profile Any -Enabled True `
   -RemoteAddress @('0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff') | Out-Null
  $created+=$name
 }
} catch {
 foreach($name in $created) {Remove-NetFirewallRule -Name $name -ErrorAction SilentlyContinue}
 throw
}
Write-Output 'Application guard installed. It blocks direct IPv4/IPv6/STUN for these exes, not other programs or the system DNS Client. Use remote DNS through the local proxy. Remove with -Remove.'
