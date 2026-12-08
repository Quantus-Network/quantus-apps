# Starts the built Windows app and checks that it runs and draws its first
# screen. Before anything else the app loads its own DLLs and protects itself,
# after which Windows loads only code Microsoft signed (windows/runner/main.cpp);
# a DLL of its own it did not load first would stop it here. The first screen
# comes only after the app's Rust library has loaded. Keeps a screenshot.
#
# Usage: windows_app_start_check.ps1 -Exe <path to quantus_desktop_wallet.exe>
param([Parameter(Mandatory = $true)][string]$Exe)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class AppStartWindow {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out RECT rect);
}
"@

# A drawn first screen has well over a hundred; an empty window has one or two.
$minimumColours = 50
$timeoutSeconds = 120
$screens = Join-Path $env:RUNNER_TEMP 'app-start'
New-Item -ItemType Directory -Force $screens | Out-Null

# Counts the colours of |window|'s content, sampled every 8 pixels, and saves
# it as first-screen.png.
function Get-WindowColours([IntPtr]$window) {
  $rect = New-Object AppStartWindow+RECT
  if (-not [AppStartWindow]::GetWindowRect($window, [ref]$rect)) { return 0 }
  $width = $rect.Right - $rect.Left
  $height = $rect.Bottom - $rect.Top
  if ($width -le 0 -or $height -le 0) { return 0 }
  $bitmap = New-Object System.Drawing.Bitmap $width, $height
  try {
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $dc = $graphics.GetHdc()
    # PW_RENDERFULLCONTENT: includes what the GPU drew.
    $printed = [AppStartWindow]::PrintWindow($window, $dc, 2)
    $graphics.ReleaseHdc($dc)
    $graphics.Dispose()
    if (-not $printed) { return 0 }
    $colours = @{}
    for ($x = 0; $x -lt $width; $x += 8) {
      for ($y = 0; $y -lt $height; $y += 8) {
        $colours[$bitmap.GetPixel($x, $y).ToArgb()] = $true
      }
    }
    $bitmap.Save((Join-Path $screens 'first-screen.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    return $colours.Count
  } finally {
    $bitmap.Dispose()
  }
}

$app = Start-Process -FilePath $Exe -PassThru
$deadline = (Get-Date).AddSeconds($timeoutSeconds)
$result = $null
$colours = 0
$shown = $false
while ($null -eq $result -and (Get-Date) -lt $deadline) {
  Start-Sleep -Seconds 5
  $app.Refresh()
  if ($app.HasExited) {
    $result = "FAILED: the app ended with exit code $($app.ExitCode) before drawing its first screen"
    break
  }
  $window = $app.MainWindowHandle
  if ($window -eq [IntPtr]::Zero) { continue }
  $shown = $true
  $colours = Get-WindowColours $window
  if ($colours -ge $minimumColours) {
    $result = "passed"
  }
}
if (-not $app.HasExited) {
  Stop-Process -Id $app.Id -Force
}
if ($null -eq $result) {
  $result = "FAILED: within $timeoutSeconds s the app did not draw its first screen (window shown: $shown, $colours colours)"
}
if ($result -ne "passed") {
  Write-Output $result
  exit 1
}
Write-Output "The app runs and drew its first screen ($colours colours)"
