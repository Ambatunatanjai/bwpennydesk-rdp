# BWPennyDesk - plain PowerShell, nothing else needed.
$ErrorActionPreference = "Stop"
$wallpaperUrl = "https://base44.app/api/apps/6b180e6b59828c52726c22d9/files/mp/public/6b180e6b59828c52726c22d9/c7f8accc418456ce742a394ea6932a56_penny-wallpaper.jpg"

function Write-Step($message) {
  Write-Host ""
  Write-Host "==> $message" -ForegroundColor Cyan
}

Write-Step "Creating the desktop account"

$user = $env:RDP_USER

if ([string]::IsNullOrWhiteSpace($user)) {
    throw "RDP_USER is empty. Check GitHub Actions Secrets."
}

if ([string]::IsNullOrWhiteSpace($env:RDP_PASSWORD)) {
    throw "RDP_PASSWORD is empty. Check GitHub Actions Secrets."
}

$secure = ConvertTo-SecureString $env:RDP_PASSWORD -AsPlainText -Force

if (-not (Get-LocalUser -Name $user -ErrorAction SilentlyContinue)) {
    New-LocalUser -Name $user -Password $secure -FullName "Penny" -PasswordNeverExpires | Out-Null
} else {
    Set-LocalUser -Name $user -Password $secure
}

Add-LocalGroupMember -Group "Administrators" -Member $user -ErrorAction SilentlyContinue
Add-LocalGroupMember -Group "Remote Desktop Users" -Member $user -ErrorAction SilentlyContinue

Write-Host "Desktop account '$user' is ready."

Write-Step "Turning on Remote Desktop"
Set-ItemProperty -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name "fDenyTSConnections" -Value 0
Set-ItemProperty -Path "HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp" -Name "UserAuthentication" -Value 0
Enable-NetFirewallRule -DisplayGroup "Remote Desktop"
Set-Service -Name TermService -StartupType Automatic
Start-Service TermService
Write-Host "Remote Desktop is listening on port 3389."

Write-Step "Setting Penny's wallpaper"
$wallpaper = "C:\Users\Public\penny-wallpaper.jpg"
Invoke-WebRequest -Uri $wallpaperUrl -OutFile $wallpaper -UseBasicParsing
$personal = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP"
New-Item -Path $personal -Force | Out-Null
Set-ItemProperty -Path $personal -Name "DesktopImagePath" -Value $wallpaper
Set-ItemProperty -Path $personal -Name "DesktopImageUrl" -Value $wallpaper
Set-ItemProperty -Path $personal -Name "DesktopImageStatus" -Value 1 -Type DWord
Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "Wallpaper" -Value $wallpaper
Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "WallpaperStyle" -Value "10"
Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name "TileWallpaper" -Value "0"
Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public class PennyWall { [DllImport("user32.dll")] public static extern int SystemParametersInfo(int action, int param, string value, int update); }'
[void][PennyWall]::SystemParametersInfo(20, 0, $wallpaper, 3)
Write-Host "Wallpaper applied."

Write-Step "Joining your Tailscale network"
$tailscale = "C:\Program Files\Tailscale\tailscale.exe"
if (-not (Test-Path $tailscale)) {
  Invoke-WebRequest -Uri "https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe" -OutFile "$env:TEMP\tailscale-setup.exe" -UseBasicParsing
  Start-Process -FilePath "$env:TEMP\tailscale-setup.exe" -ArgumentList "/quiet" -Wait
}
$hostName = "penny-$env:GITHUB_RUN_ID"
& $tailscale up --authkey $env:TS_AUTHKEY --hostname $hostName --unattended --accept-dns=false
if ($LASTEXITCODE -ne 0) { throw "Tailscale could not join your network. Check that the auth key is still valid." }
$ip = (& $tailscale ip -4 | Select-Object -First 1).Trim()
Write-Host "Tailnet address: $ip"

$minutes = [int]$env:SESSION_MINUTES
$started = (Get-Date).ToUniversalTime()
$expires = $started.AddMinutes($minutes)

Write-Step "Publishing connection details"
@{
  ready = $true
  hostname = $hostName
  ip = $ip
  username = $user
  port = 3389
  started_at = $started.ToString("o")
  expires_at = $expires.ToString("o")
  run_id = $env:GITHUB_RUN_ID
} | ConvertTo-Json | Set-Content "connection.json"

git config user.name "Penny"
git config user.email "penny@bwpennydesk.local"
git add connection.json
git commit -m "Penny: desktop ready on $ip"
git push
Write-Host "Connection details saved to the repository."

Write-Step "Desktop is live for $minutes minutes"
while ((Get-Date).ToUniversalTime() -lt $expires) {
  $left = [int]($expires - (Get-Date).ToUniversalTime()).TotalMinutes
  Write-Host "[Penny] session alive, $left minute(s) left"
  Start-Sleep -Seconds 300
}
Write-Step "Session finished. Penny is going home."