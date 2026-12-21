param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
"cpus: " + (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors + " / " + [Environment]::ProcessorCount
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
  public static List<IntPtr> ByPid(int pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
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
function TryRun($tag, $affinity, $secs) {
  Write-Host "##### $tag affinity=$affinity"
  if ($affinity) {
    Start-Process -FilePath 'cmd.exe' -ArgumentList "/c cd /d $c && start /affinity $affinity MiniA.exe /app_run" -WindowStyle Hidden | Out-Null
  } else {
    Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' | Out-Null
  }
  $dlg = 0; $alive = 0
  for ($i = 1; $i -le $secs; $i++) {
    Start-Sleep -Seconds 2
    $pr = Get-Process -Name MiniA -ErrorAction SilentlyContinue
    if (-not $pr) { Write-Host "  t=$($i*2) process gone"; break }
    $alive = $i * 2
    foreach ($pp in $pr) {
      foreach ($h in [W]::ByPid($pp.Id)) {
        if ([W]::Cls($h) -eq '#32770') { if ($dlg -eq 0) { Write-Host "  t=$($i*2) DIALOG: " + [W]::Txt($h) }; $dlg++ }
      }
    }
  }
  Snap "$out\$tag.png"
  if ($affinity -and $pr) { "  affinity: " + ($pr | ForEach-Object { $_.ProcessorAffinity }) }
  Write-Host "  $tag dialogs=$dlg aliveTo=${alive}s"
  Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
  Start-Sleep -Seconds 3
}
TryRun 'A_none' $null 8
TryRun 'B_aff0F' '0F' 8
TryRun 'C_aff03' '03' 8
TryRun 'D_aff01' '01' 8
"done"
