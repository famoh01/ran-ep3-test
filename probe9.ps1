param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path C:\ran\out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$src = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static List<IntPtr> ByPid(int pid) {
    var r = new List<IntPtr>();
    EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero);
    return r;
  }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
}
'@
Add-Type -TypeDefinition $src
function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png)
  $g.Dispose(); $b.Dispose()
}
$p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"started pid=$($p.Id)"
$dismissed = 0
for ($i = 1; $i -le 40; $i++) {
  Start-Sleep -Seconds 2
  Snap ("C:\ran\out\S{0:d2}.png" -f $i)
  foreach ($h in [W]::ByPid($p.Id)) {
    if ([W]::Cls($h) -eq '#32770') {
      "  iter$i dialog text='" + [W]::Txt($h) + "'"
      [W]::PostMessage($h, 0x0111, [IntPtr]1, [IntPtr]::Zero) | Out-Null
      $dismissed++
      Start-Sleep -Seconds 2
      Snap ("C:\ran\out\D{0:d2}.png" -f $i)
    }
  }
  $p.Refresh()
  if ($p.HasExited) { "MiniA EXITED at iter $i code=$($p.ExitCode)"; break }
}
$p.Refresh()
"dismissed=$dismissed alive=$(-not $p.HasExited)"
if (-not $p.HasExited) {
  $ms = [W]::ByPid($p.Id) | Where-Object { [W]::Cls($_) -ne '#32770' }
  "client windows: " + (($ms | ForEach-Object { [W]::Cls($_) + '|' + [W]::Txt($_) }) -join ' ; ')
  $main = $ms | Select-Object -First 1
  if ($main) { [W]::SetForegroundWindow($main) | Out-Null; Start-Sleep -Seconds 1 }
  Snap 'C:\ran\out\T00_before_typing.png'
  [System.Windows.Forms.SendKeys]::SendWait('test01')
  Start-Sleep -Milliseconds 800
  Snap 'C:\ran\out\T01_after_id.png'
  [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
  [System.Windows.Forms.SendKeys]::SendWait('test1234')
  Start-Sleep -Milliseconds 500
  Snap 'C:\ran\out\T02_after_pw.png'
  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  for ($j = 1; $j -le 10; $j++) { Start-Sleep -Seconds 2; Snap ("C:\ran\out\T{0:d2}.png" -f ($j + 2)) }
  $p.Refresh(); "after login attempt alive=$(-not $p.HasExited)"
}
Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue | Select-Object LocalPort, RemoteAddress, RemotePort, State | Format-Table -AutoSize | Out-String
"done"
