param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path C:\ran\out | Out-Null
$cdb = 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x86\cdb.exe'
"cdb exists: " + (Test-Path $cdb)
if (-not (Test-Path $cdb)) { "NO CDB"; exit 1 }
$script = @'
.logopen /t C:\ran\out\cdb.txt
sxe -c "kb 40; q" 40000015
sxe -c "kb 40; q" e06d7363
bp msvcr71!abort "kb 40; q"
g
'@
Set-Content -Path 'C:\ran\out\dbg.txt' -Value $script -Encoding ASCII
$log = 'C:\ran\out\cdb_stdout.txt'
$p = Start-Process -FilePath $cdb -ArgumentList '-g','-G','-o','-cf','C:\ran\out\dbg.txt',"`"$c\MiniA.exe`"",'/app_run' -WorkingDirectory $c -RedirectStandardOutput $log -RedirectStandardError 'C:\ran\out\cdb_err.txt' -PassThru
"cdb pid=$($p.Id)"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
for ($i=1; $i -le 4; $i++) {
  Start-Sleep -Seconds 15
  $p.Refresh(); "  iter$i cdb alive=$(-not $p.HasExited)"
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0,0,0,0,$b.Size)
  $b.Save(("C:\ran\out\U{0:d2}.png" -f $i), [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
  if ($p.HasExited) { break }
}
foreach ($f in $log,'C:\ran\out\cdb.txt','C:\ran\out\cdb_err.txt') { if (Test-Path $f) { "=== $f ==="; Get-Content $f -Raw } }
Get-Process -Name cdb,MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
