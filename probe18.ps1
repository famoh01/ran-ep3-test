param([string]$c = 'C:\ran\client')
# probe18: gather everything needed to fake the HackShield service DLL
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
$vs = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsPath = & $vs -latest -products * -property installationPath
$dumpbin = Join-Path $vsPath 'VC\Tools\MSVC'
$dumpbin = (Get-ChildItem $dumpbin -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName + '\bin\Hostx86\x86\dumpbin.exe'
"dumpbin = $dumpbin (" + (Test-Path $dumpbin) + ")"

$hs = Join-Path $c 'HackShield'
"=== 1) HackShield folder"
Get-ChildItem $hs -File | Select-Object Name, Length | Format-Table -AutoSize | Out-String

"=== 2) exports of EhSvc.dll"
& $dumpbin /exports (Join-Path $hs 'EhSvc.dll') 2>&1 | Out-String

"=== 3) exports of hsinst.dll / ahnupgs.dll / asc_main.dll"
foreach ($d in @('hsinst.dll','ahnupgs.dll','asc_main.dll','v3hunt.dll','v3pro32s.dll')) {
  $f = Join-Path $hs $d
  if (Test-Path $f) { "--- $d"; & $dumpbin /exports $f 2>&1 | Select-String -Pattern '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]+\s+\w' | ForEach-Object { "   " + $_.Line.Trim() } }
}

"=== 4) does the client import anything from HackShield DLLs?"
& $dumpbin /imports (Join-Path $c 'MINIA.EXE') 2>&1 | Select-String -Pattern 'EhSvc|HShield|hsinst|ahnup|asc_' | Out-String

"=== 5) HShield.lib members"
$lib = 'C:\src\ep7\=Library\HShield.lib'
if (Test-Path $lib) { & $dumpbin /linkermember:1 $lib 2>&1 | Select-Object -First 40 | Out-String }
"=== 6) HSUpChk.lib members"
$lib2 = 'C:\src\ep7\=Library\HSUpChk.lib'
if (Test-Path $lib2) { & $dumpbin /linkermember:1 $lib2 2>&1 | Select-Object -First 30 | Out-String }

"=== 7) HShield.h API (from the source tree) that the client calls"
$h = 'C:\src\ep7\=Include\HShield.h'
if (Test-Path $h) { Select-String -LiteralPath $h -Pattern 'AhnHS_|HS_ERR_|HSAPI' | Select-Object -First 40 | ForEach-Object { "   " + $_.Line.Trim() } }

"=== 8) run the client once, dismissing stray dialogs, and read the real modal text"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$src = @'
using System;using System.Runtime.InteropServices;using System.Text;using System.Collections.Generic;
public class W2 {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static List<IntPtr> Dialogs() { var r = new List<IntPtr>(); EnumWindows((h, l) => { if (IsWindowVisible(h) && Cls(h) == "#32770") r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Kids(IntPtr h) { var r = new List<IntPtr>(); EnumChildWindows(h, (c, l) => { r.Add(c); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> ByPid(int pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(2048); GetWindowText(h, s, 2048); return s.ToString(); }
}
'@
Add-Type -TypeDefinition $src
foreach ($h in [W2]::Dialogs()) {
  "  pre-existing dialog '" + [W2]::Txt($h) + "' -> dismissing"
  [W2]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
}
Start-Sleep -Seconds 2
$p = Start-Process -FilePath (Join-Path $c 'MiniA.exe') -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"pid = $($p.Id)"
$reported = $false
for ($i = 1; $i -le 30; $i++) {
  Start-Sleep -Seconds 2
  $p.Refresh()
  foreach ($h in [W2]::ByPid($p.Id)) {
    if ([W2]::Cls($h) -eq '#32770') {
      $cap = [W2]::Txt($h)
      "  t=$($i*2)s MODAL '" + $cap + "'"
      foreach ($k in [W2]::Kids($h)) {
        $t = [W2]::Txt($k)
        if ($t) { "     child: " + $t }
      }
      $reported = $true
    }
  }
  if ($reported) { break }
  if ($p.HasExited) { "  process exited code=$($p.ExitCode)"; break }
}
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
