param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
}
$p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
Start-Sleep -Seconds 15
Snap "$out\p13.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
Start-Sleep -Seconds 2
"### new dirs/files in client"
Get-ChildItem $c -Directory | Select-Object Name | Format-Table -AutoSize | Out-String
"### GameLogs"
$g = Join-Path $c 'Ran Online\GameLogs'
if (Test-Path $g) {
  Get-ChildItem $g | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
  foreach ($f in Get-ChildItem $g -File) { "===== $($f.Name)"; Get-Content $f.FullName -Raw }
} else { "no GameLogs dir" }
"### anything modified in last 4 min under client"
Get-ChildItem $c -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-4) } | Select-Object FullName, Length | Format-Table -AutoSize | Out-String
"done"
