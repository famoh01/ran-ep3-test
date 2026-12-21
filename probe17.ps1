param([string]$c = 'C:\ran\client')
# probe17: capture WHY the client aborts after the loading screen
#  - full text of the CRT modal (child controls, not just the caption)
#  - HackShield\hshield.log before/after the run
#  - WER report folder + any dump for MINIA.EXE
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$src = @'
using System;using System.Runtime.InteropServices;using System.Text;using System.Collections.Generic;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static List<IntPtr> ByPid(int pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Kids(IntPtr h) { var r = new List<IntPtr>(); EnumChildWindows(h, (c, l) => { r.Add(c); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Dialogs() { var r = new List<IntPtr>(); EnumWindows((h, l) => { if (IsWindowVisible(h) && Cls(h) == "#32770") r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(1024); GetWindowText(h, s, 1024); return s.ToString(); }
}
'@
Add-Type -TypeDefinition $src

function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
}

"=== 0) hackshield / wer inventory BEFORE"
$hs = Join-Path $c 'HackShield'
if (Test-Path $hs) { Get-ChildItem $hs -Recurse -File | Select-Object FullName, Length, LastWriteTime | Format-Table -AutoSize | Out-String -Width 200 }
$wer = 'C:\ProgramData\Microsoft\Windows\WER'
if (Test-Path $wer) { Get-ChildItem $wer -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 40 FullName, Length | Format-Table -AutoSize | Out-String -Width 200 }

"=== 1) run client"
$p = Start-Process -FilePath (Join-Path $c 'MiniA.exe') -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"pid = $($p.Id)"
$snapped = $false
for ($i = 1; $i -le 25; $i++) {
  Start-Sleep -Seconds 2
  $p.Refresh()
  if ($p.HasExited) { "  t=$($i*2)s EXITED code=$($p.ExitCode)" ; break }
  $dl = [W]::Dialogs()
  if ($dl.Count -gt 0 -and -not $snapped) {
    Snap "$out\p17_dialog.png"; $snapped = $true
    "  t=$($i*2)s dialog(s): $($dl.Count)"
    foreach ($h in $dl) {
      "   DIALOG '" + ([W]::Txt($h)) + "'  class=" + ([W]::Cls($h))
      foreach ($k in [W]::Kids($h)) {
        $t = [W]::Txt($k); if ($t) { "      child " + ([W]::Cls($k)) + " : " + $t }
      }
    }
  }
}
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
Start-Sleep -Seconds 2

"=== 2) hackshield log AFTER"
if (Test-Path $hs) {
  Get-ChildItem $hs -Recurse -File | Select-Object FullName, Length, LastWriteTime | Format-Table -AutoSize | Out-String -Width 200
  $log = Join-Path $hs 'hshield.log'
  if (Test-Path $log) {
    Copy-Item $log (Join-Path $out 'hshield.log') -Force
    "  hshield.log size = " + (Get-Item $log).Length
    "  --- head 40"
    Get-Content $log -TotalCount 40 | Out-String
    "  --- tail 120"
    Get-Content $log -Tail 120 | Out-String
    "  --- lines matching error/detect/abort/exit/fail"
    Select-String -LiteralPath $log -Pattern 'error|detect|abort|fail|exit|denied|block|invalid|hook' -SimpleMatch:$false |
      Select-Object -First 120 | ForEach-Object { "    " + $_.LineNumber + ': ' + $_.Line } | Out-String
  }
}

"=== 3) WER after"
if (Test-Path $wer) {
  Get-ChildItem $wer -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) } |
    Select-Object FullName, Length | Format-Table -AutoSize | Out-String -Width 200
  Get-ChildItem $wer -Recurse -Filter 'Report.wer' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) } |
    ForEach-Object { "--- " + $_.FullName; Get-Content $_.FullName | Out-String }
}

"=== 4) any dump / bugtrap file"
Get-ChildItem $c -Recurse -Include *.dmp,*.btf,*.txt,*.log -ErrorAction SilentlyContinue |
  Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-10) } |
  Select-Object FullName, Length | Format-Table -AutoSize | Out-String -Width 200
"done"
