param([string]$c = 'C:\ran\client')
# probe16: is the crash caused by the earlier "server name" patch inside MiniA.exe?
# Arm A = MiniA.exe as shipped (42-byte name patch applied)  -> known crash
# Arm B = same EXE with those 42 bytes reverted to the original title string -> byte-identical to pristine
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$src = @'
using System;using System.Runtime.InteropServices;using System.Text;using System.Collections.Generic;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static List<IntPtr> ByPid(int pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> All() { var r = new List<IntPtr>(); EnumWindows((h, l) => { if (IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
}
'@
Add-Type -TypeDefinition $src

function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
}
function Md5($p) { (Get-FileHash -Algorithm MD5 -LiteralPath $p).Hash.ToLower() }

$exe = Join-Path $c 'MiniA.exe'
"=== environment"
"cpus = " + [Environment]::ProcessorCount
"client = $c"
"MiniA md5 (as shipped) = " + (Md5 $exe)

# ---- keep a copy of the shipped EXE, then build the pristine one -----------------
$keep = Join-Path $out 'MiniA_namepatched.exe'
Copy-Item -LiteralPath $exe -Destination $keep -Force

$bytes = [IO.File]::ReadAllBytes($exe)
$origTitle = [Text.Encoding]::ASCII.GetBytes('Omega Online EP7 | Omega.Astral-Gaming.net')
$patchedMark = [Text.Encoding]::ASCII.GetBytes('RAN Glory EP3')
$off = 4997568
$haveMark = $true
for ($i = 0; $i -lt $patchedMark.Length; $i++) { if ($bytes[$off + $i] -ne $patchedMark[$i]) { $haveMark = $false } }
"name-patch marker present at ${off}: $haveMark"
$pristine = Join-Path $out 'MiniA_pristine.exe'
$b2 = [byte[]]$bytes.Clone()
[Array]::Copy($origTitle, 0, $b2, $off, $origTitle.Length)
[IO.File]::WriteAllBytes($pristine, $b2)
"pristine md5 = " + (Md5 $pristine) + "  (expect d3b88465439867df8dea3a613f86c50d)"

function Arm($tag, $exePath) {
  "########## $tag : $exePath (md5 " + (Md5 $exePath) + ")"
  Copy-Item -LiteralPath $exePath -Destination $exe -Force
  "  installed md5 = " + (Md5 $exe)
  $p = Start-Process -FilePath $exe -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
  "  pid = $($p.Id)"
  $seen = @{}
  for ($i = 1; $i -le 30; $i++) {
    Start-Sleep -Seconds 2
    $p.Refresh()
    if ($p.HasExited) {
      "  t=$($i*2)s EXITED code=$($p.ExitCode) (0x{0:X8})" -f $p.ExitCode
      break
    }
    $ws = [W]::ByPid($p.Id)
    foreach ($h in $ws) {
      $k = ([W]::Cls($h)) + ' | ' + ([W]::Txt($h))
      if (-not $seen.ContainsKey($k)) { $seen[$k] = 1; "  t=$($i*2)s WINDOW $k" }
    }
    if ($i -in 2, 6, 12, 20) { Snap ("$out\$tag" + "_t{0:d2}.png" -f ($i * 2)) }
  }
  "  --- all visible windows after run"
  foreach ($h in [W]::All()) { "    " + ([W]::Cls($h)) + ' | ' + ([W]::Txt($h)) }
  "  --- tcp owned by pid"
  (Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue | Select-Object LocalPort, RemoteAddress, RemotePort, State | Format-Table -AutoSize | Out-String)
  "  --- GameLogs"
  if (Test-Path (Join-Path $c 'GameLogs')) { Get-ChildItem (Join-Path $c 'GameLogs') -Recurse | Select-Object Name, Length | Format-Table -AutoSize | Out-String } else { "  none" }
  "  --- client files touched in last 5 min"
  Get-ChildItem $c -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-5) } | Select-Object FullName, Length | Format-Table -AutoSize | Out-String
  Snap "$out\$tag"'_final.png'
  try { Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { $_.Kill() } } catch {}
  Start-Sleep -Seconds 3
}

Arm 'A_namepatch' $keep
Arm 'B_pristine' $pristine

Copy-Item -LiteralPath $keep -Destination $exe -Force
"restored shipped exe md5 = " + (Md5 $exe)
"done"
