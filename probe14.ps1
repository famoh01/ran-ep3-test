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
"### variant 1: watch outbound attempts"
$p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
$seen = @{}
$t0 = Get-Date
while (((Get-Date) - $t0).TotalSeconds -lt 25) {
  $cx = Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue
  foreach ($x in $cx) {
    $k = "$($x.RemoteAddress):$($x.RemotePort) $($x.State)"
    if (-not $seen.ContainsKey($k)) { $seen[$k] = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1) }
  }
  Start-Sleep -Milliseconds 200
}
"  connections:"
$seen.GetEnumerator() | Sort-Object Value | ForEach-Object { "   t=$($_.Value)s $($_.Key)" }
Snap "$out\v1_net.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"### variant 2: no network at all"
$nic = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
"  nic: $($nic.Name)"
try { Disable-NetAdapter -Name $nic.Name -Confirm:$false -ErrorAction Stop; "  nic disabled" } catch { "  disable failed: $($_.Exception.Message)" }
Start-Sleep -Seconds 3
$p2 = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
for ($i = 1; $i -le 8; $i++) { Start-Sleep -Seconds 2; Snap ("$out\v2_{0:d2}.png" -f $i) }
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
try { Enable-NetAdapter -Name $nic.Name -Confirm:$false -ErrorAction SilentlyContinue; "  nic enabled" } catch {}
Start-Sleep -Seconds 5
"done"
