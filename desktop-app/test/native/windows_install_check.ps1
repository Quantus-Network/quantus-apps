# Installs the Windows installer for all users, checks where it went and who
# may change the app's files, uninstalls it; then the same for only the
# current user. Runs on CI's Windows runner, whose user is an administrator,
# so the all-users install needs no prompt there.
#
# Usage: pwsh windows_install_check.ps1 -Setup <path of Quantus-Wallet-X.Y.Z-Setup.exe>

param(
  [Parameter(Mandatory = $true)][string]$Setup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$AppName = 'Quantus Wallet'
$ExeName = 'quantus_desktop_wallet.exe'
# AppId in quantus_wallet.iss, and the notification activator's GUID.
$UninstallKeyName = '{DA0E4B2E-0827-4AF6-9E0D-832E40D6C6FE}_is1'
$ActivatorClsid = '{745d2a45-cfdc-4f29-91c2-0c8a985a2e19}'

# Those allowed to change the app's files when it is installed for all users.
$AdminSids = @{
  'S-1-5-18'                                                       = 'SYSTEM'
  'S-1-5-32-544'                                                   = 'Administrators'
  'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464' = 'TrustedInstaller'
}
# Rights that change a file or folder: write data / add file, append data /
# add subfolder, write extended attributes, delete children, write
# attributes, delete, change permissions, take ownership, generic all,
# generic write.
$WriteRights = 0x2 -bor 0x4 -bor 0x10 -bor 0x40 -bor 0x100 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000

$script:failures = 0

function Check([bool]$ok, [string]$what) {
  if ($ok) {
    Write-Output "passed: $what"
  } else {
    Write-Output "FAILED: $what"
    $script:failures++
  }
}

function Install([string]$mode) {
  $log = Join-Path $env:RUNNER_TEMP "install-$mode.log"
  $process = Start-Process -FilePath $Setup -PassThru -Wait -ArgumentList @(
    '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/$mode", "/LOG=`"$log`""
  )
  if ($process.ExitCode -ne 0) {
    Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 40
    throw "Setup /$mode ended with exit code $($process.ExitCode)."
  }
}

# The uninstall key Setup wrote, in the machine's or the user's registry.
function UninstallKey {
  foreach ($hive in 'HKLM:', 'HKCU:') {
    $key = "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$UninstallKeyName"
    if (Test-Path $key) { return $key }
  }
  return $null
}

# Runs the uninstaller the uninstall key names and waits until the key is
# gone: the uninstaller starts a copy of itself from the temporary folder and
# ends at once.
function Uninstall {
  $key = UninstallKey
  if ($null -eq $key) { throw 'No uninstall key: nothing to uninstall.' }
  $uninstaller = (Get-ItemProperty $key).UninstallString.Trim('"')
  Start-Process -FilePath $uninstaller -Wait -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')
  $deadline = (Get-Date).AddMinutes(2)
  while ($null -ne (UninstallKey)) {
    if ((Get-Date) -gt $deadline) { throw "The uninstaller did not finish within 2 minutes ($uninstaller)." }
    Start-Sleep -Milliseconds 500
  }
  # Its last files go once the copy ends.
  Start-Sleep -Seconds 3
}

# The Allow rules that let someone other than SYSTEM, Administrators or
# TrustedInstaller change the path. Rules only handed down to children
# (InheritOnly) do not apply to the path itself and are left out.
function NonAdminWriters([string]$path) {
  $acl = Get-Acl -LiteralPath $path
  Write-Host "NOTE: owner of ${path}: $($acl.Owner)"
  $rules = $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])
  foreach ($rule in $rules) {
    if ($rule.AccessControlType -ne 'Allow') { continue }
    if ($rule.PropagationFlags -band [System.Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
    if (([int64]$rule.FileSystemRights -band $WriteRights) -eq 0) { continue }
    $sid = $rule.IdentityReference.Value
    if ($AdminSids.ContainsKey($sid)) { continue }
    "$sid ($($rule.FileSystemRights))"
  }
}

function CheckActivator([string]$hive, [string]$exe) {
  $key = "$hive\SOFTWARE\Classes\CLSID\$ActivatorClsid\LocalServer32"
  $value = if (Test-Path $key) { (Get-Item $key).GetValue('') } else { $null }
  Check ($value -eq "`"$exe`"") "the notification activator in $hive starts $exe (found: $value)"
}

$allUsersDir = Join-Path $env:ProgramFiles $AppName
$onlyMeDir = Join-Path $env:LOCALAPPDATA "Programs\$AppName"
$allUsersShortcut = Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\$AppName.lnk"
$onlyMeShortcut = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\$AppName.lnk"

if ($null -ne (UninstallKey) -or (Test-Path $allUsersDir) -or (Test-Path $onlyMeDir)) {
  throw 'Quantus Wallet is already installed on this machine: the checks need a clean one.'
}

# --- For all users ---
Install 'ALLUSERS'
$exe = Join-Path $allUsersDir $ExeName
Check (Test-Path $exe) "installed for all users at $exe"
Check (-not (Test-Path $onlyMeDir)) "nothing installed under $onlyMeDir"
Check (Test-Path $allUsersShortcut) "Start menu shortcut for all users at $allUsersShortcut"
Check ((UninstallKey) -like 'HKLM:*') "uninstall key in the machine's registry (found: $(UninstallKey))"
CheckActivator 'HKLM:' $exe
Check (-not (Test-Path "HKCU:\SOFTWARE\Classes\CLSID\$ActivatorClsid")) 'no notification activator in the user''s registry'
foreach ($path in @($allUsersDir, $exe)) {
  if (-not (Test-Path $path)) { continue }
  $writers = @(NonAdminWriters $path)
  Check ($writers.Count -eq 0) "only SYSTEM, Administrators and TrustedInstaller may change $path (others: $($writers -join ', '))"
}
Uninstall
Check (-not (Test-Path $allUsersDir)) "uninstalling for all users removes $allUsersDir"
Check (-not (Test-Path $allUsersShortcut)) "uninstalling for all users removes $allUsersShortcut"
Check (-not (Test-Path "HKLM:\SOFTWARE\Classes\CLSID\$ActivatorClsid")) 'uninstalling for all users removes the notification activator'

# --- For only the current user ---
Install 'CURRENTUSER'
$exe = Join-Path $onlyMeDir $ExeName
Check (Test-Path $exe) "installed for only the current user at $exe"
Check (-not (Test-Path $allUsersDir)) "nothing installed under $allUsersDir"
Check (Test-Path $onlyMeShortcut) "Start menu shortcut for the current user at $onlyMeShortcut"
Check ((UninstallKey) -like 'HKCU:*') "uninstall key in the user's registry (found: $(UninstallKey))"
CheckActivator 'HKCU:' $exe
Uninstall
Check (-not (Test-Path $onlyMeDir)) "uninstalling for the current user removes $onlyMeDir"
Check (-not (Test-Path $onlyMeShortcut)) "uninstalling for the current user removes $onlyMeShortcut"
Check (-not (Test-Path "HKCU:\SOFTWARE\Classes\CLSID\$ActivatorClsid")) 'uninstalling for the current user removes the notification activator'

if ($script:failures -gt 0) {
  Write-Output "$($script:failures) install checks failed."
  exit 1
}
Write-Output 'All install checks passed.'
