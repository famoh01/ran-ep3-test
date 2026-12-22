param([string]$c = 'C:\ran\client')
# play.ps1 - drop the freshly built client binaries into the prepared client folder and run them.
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$src = @'
using System;using System.Runtime.InteropServices;using System.Text;using System.Collections.Generic;
public class U {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static List<IntPtr> All() { var r = new List<IntPtr>(); EnumWindows((h,l)=>{ if(IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Kids(IntPtr h) { var r = new List<IntPtr>(); EnumChildWindows(h,(k,l)=>{ r.Add(k); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h,s,256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(2048); GetWindowText(h,s,2048); return s.ToString(); }
  public static string KidsText(IntPtr h) { var sb = new StringBuilder(); foreach (var k in Kids(h)) { var t = Txt(k); if (t.Length>0) sb.Append(t).Append(" | "); } return sb.ToString(); }
  public static int PidOf(IntPtr h) { int p = 0; GetWindowThreadProcessId(h, out p); return p; }
}
'@
Add-Type -TypeDefinition $src

function Snap($p) {
  try {
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
    $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
    $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
    "  snap -> $p"
  } catch { "  snap failed: $_" }
}

"=== 0) fetch the newest clientbin artifact"
$repo = $env:GITHUB_REPOSITORY
$dl = Join-Path $env:RUNNER_TEMP 'cb'
New-Item -ItemType Directory -Force -Path $dl | Out-Null
$rid = (gh run list -R $repo --workflow=build.yml --limit 5 --json databaseId,conclusion | ConvertFrom-Json |
        Where-Object { $_.conclusion -eq 'success' } | Select-Object -First 1).databaseId
"  using build run $rid"
if ($rid) { gh run download $rid -R $repo -n build -D $dl 2>&1 | Out-String }
$zip = Get-ChildItem $dl -Recurse -Filter clientbin.zip | Select-Object -First 1
if (-not $zip) { "  !! clientbin.zip not found - aborting"; exit 1 }
"  " + $zip.FullName + " (" + $zip.Length + " bytes)"

"=== 1) stage the binaries"
$exe = Join-Path $c 'MiniA.exe'
if (Test-Path $exe) {
  if (-not (Test-Path (Join-Path $c 'MiniA_shipped.exe'))) { Copy-Item $exe (Join-Path $c 'MiniA_shipped.exe') }
  Rename-Item $exe 'MiniA_old.exe' -Force -ErrorAction SilentlyContinue
}
Expand-Archive -Path $zip.FullName -DestinationPath $c -Force
Get-ChildItem $c -Filter '*.exe' | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
Get-ChildItem $c -Filter '*.dll' | Where-Object { $_.Name -match 'BugTrap|MFC|msvcp|vcruntime' } | Select-Object Name, Length | Format-Table -AutoSize | Out-String

if (-not (Test-Path $exe)) { "  !! MiniA.exe missing after extraction"; Get-ChildItem $c | Select-Object Name | Out-String; exit 1 }
"  exe md5 " + (Get-FileHash -Algorithm MD5 -LiteralPath $exe).Hash.ToLower()

"=== 2) run it"
$p = Start-Process -FilePath $exe -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"  pid = $($p.Id)"
$seen = @{}
for ($i = 1; $i -le 60; $i++) {
  Start-Sleep -Seconds 2
  $p.Refresh()
  foreach ($h in [U]::All()) {
    if ([U]::PidOf($h) -ne $p.Id) { continue }          # only dialogs owned by the client
    if ([U]::Cls($h) -ne '#32770') { continue }
    $k = [U]::Txt($h) + '|' + [U]::KidsText($h)
    if (-not $seen.ContainsKey($k)) { $seen[$k] = 1; "  t=$($i*2)s MODAL '" + [U]::Txt($h) + "' :: " + [U]::KidsText($h) }
    foreach ($b in [U]::Kids($h)) { if ([U]::Cls($b) -eq 'Button') { [U]::PostMessage($b, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null } }
  }
  foreach ($h in [U]::All()) {
    if ([U]::PidOf($h) -ne $p.Id) { continue }
    $cap = [U]::Txt($h)
    if ($cap.Length -gt 0 -and -not $seen.ContainsKey('w' + $cap)) { $seen['w' + $cap] = 1; "  t=$($i*2)s WINDOW [" + [U]::Cls($h) + "] '$cap'" }
  }
  if ($i % 3 -eq 0) { Snap ("$out\play_t{0:d3}.png" -f ($i * 2)) }
  if ($p.HasExited) { "  EXITED t=$($i*2)s code=$($p.ExitCode)"; break }
}

"=== 3) leftovers"
$gl = Join-Path $c 'GameLogs'
if (Test-Path $gl) { Get-ChildItem $gl -Recurse -File | Select-Object FullName, Length | Format-Table -AutoSize | Out-String } else { "  (no GameLogs)" }
Get-ChildItem $c -Filter '*.txt' | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) } | Select-Object Name, Length | Format-Table -AutoSize | Out-String
try { Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue | Select-Object LocalPort, RemoteAddress, RemotePort, State | Format-Table -AutoSize | Out-String } catch {}
Snap "$out\play_final.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
