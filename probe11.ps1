param([string]$c = 'C:\ran\client', [string]$Compat = 'none', [string]$Tag = 'x')
$ErrorActionPreference = 'Continue'
$out = "C:\ran\out\$Tag"; New-Item -ItemType Directory -Force -Path $out | Out-Null
"os: " + (Get-CimInstance Win32_OperatingSystem).Caption + " build " + [Environment]::OSVersion.Version
"cpu: " + (Get-CimInstance Win32_Processor).Name
if ($Compat -ne 'none') {
  $k = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
  New-Item -Path $k -Force | Out-Null
  Set-ItemProperty -Path $k -Name "$c\MiniA.exe" -Value $Compat
  "compat set: " + (Get-ItemProperty -Path $k)."$c\MiniA.exe"
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0,0,0,0,$b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
}
$p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"started pid=$($p.Id)"
$errSeen = 0
for ($i=1; $i -le 15; $i++) {
  Start-Sleep -Seconds 2
  Snap ("$out\S{0:d2}.png" -f $i)
  $ws = Get-Process -Name MiniA -ErrorAction SilentlyContinue
  $dialogs = (Get-Process | Where-Object { $_.MainWindowTitle -like '*Microsoft Visual C++ Runtime*' -or $_.MainWindowTitle -like '*BugTrap*' })
  if ($dialogs) { $errSeen++; "  iter$i dialog: " + (($dialogs | ForEach-Object { $_.ProcessName + ':' + $_.MainWindowTitle }) -join '; ') }
  $p.Refresh(); if ($p.HasExited) { "EXITED iter$i code=$($p.ExitCode)"; break }
}
"errorDialogsSeen=$errSeen"
Snap "$out\final.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
