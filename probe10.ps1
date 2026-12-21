param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path C:\ran\out | Out-Null
"### installing debugging tools"
$sd = 'C:\ran\sdk.exe'
if (-not (Test-Path 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x86\cdb.exe')) {
  Invoke-WebRequest -Uri 'https://go.microsoft.com/fwlink/?linkid=2293312' -OutFile $sd -UseBasicParsing
  "downloaded: " + (Get-Item $sd).Length
  Start-Process -FilePath $sd -ArgumentList '/features','OptionId.WindowsDesktopDebuggers','/quiet','/norestart','/ceip','off' -Wait
}
$cdb = 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x86\cdb.exe'
"cdb exists: " + (Test-Path $cdb)
if (-not (Test-Path $cdb)) {
  Get-ChildItem 'C:\Program Files (x86)\Windows Kits' -ErrorAction SilentlyContinue | Select-Object Name
  "NO CDB"; exit 1
}
"### running client under cdb"
$cmds = '.logopen /t C:\ran\out\cdb.txt; sxe -c "kb 40; lm; q" 40000015; bp msvcr71!abort "kb 40; q"; bp msvcr71!_abort "kb 40; q"; g'
$log = 'C:\ran\out\cdb_stdout.txt'
$p = Start-Process -FilePath $cdb -ArgumentList '-g','-G','-o','-c',$cmds,"`"$c\MiniA.exe`"",'/app_run' -WorkingDirectory $c -RedirectStandardOutput $log -RedirectStandardError 'C:\ran\out\cdb_err.txt' -PassThru
"cdb pid=$($p.Id)"
Start-Sleep -Seconds 45
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
$b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
$g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0,0,0,0,$b.Size)
$b.Save('C:\ran\out\U01.png', [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
$p.Refresh()
"cdb alive=$(-not $p.HasExited)"
if (-not $p.HasExited) { Start-Sleep -Seconds 20; $p.Refresh(); "cdb alive2=$(-not $p.HasExited)" }
if (Test-Path $log) { "=== cdb stdout ==="; Get-Content $log -Raw }
foreach ($f in 'C:\ran\out\cdb.txt','C:\ran\out\cdb_err.txt') { if (Test-Path $f) { "=== $f ==="; Get-Content $f -Raw } }
Get-Process -Name cdb,MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
