param([string]$c = 'C:\ran\client')
# probe20: same goal as probe19 (dismiss the HackShield "Developer Version" modal and see if
# the client boots) but *asynchronous only*: SendMessage deadlocks when the target window
# belongs to a process that is not pumping messages, which is exactly what probe19 hit.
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
  [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint c);
  public static List<IntPtr> All() { var r = new List<IntPtr>(); EnumWindows((h,l)=>{ if(IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Kids(IntPtr h) { var r = new List<IntPtr>(); EnumChildWindows(h,(k,l)=>{ r.Add(k); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h,s,256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(2048); GetWindowText(h,s,2048); return s.ToString(); }
  public static string KidsText(IntPtr h) { var sb = new StringBuilder(); foreach (var k in Kids(h)) { var t = Txt(k); if (t.Length>0) sb.Append(t).Append(" | "); } return sb.ToString(); }
}
'@
Add-Type -TypeDefinition $src

function Snap($p) {
  try {
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
    $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
    $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
  } catch { "  snap failed: $_" }
}
function Md5($p) { (Get-FileHash -Algorithm MD5 -LiteralPath $p).Hash.ToLower() }

"=== 0) clear dialogs already on screen"
foreach ($h in [U]::All()) { if ([U]::Cls($h) -eq '#32770') { "  '" + [U]::Txt($h) + "'"; [U]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null } }

$exe = Join-Path $c 'MiniA.exe'
"=== 1) launch (md5 " + (Md5 $exe) + ")"
$p = Start-Process -FilePath $exe -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"pid = $($p.Id)  started " + (Get-Date -Format HH:mm:ss)

$dismissed = @{}; $seenWin = @{}; $clicked = @{}
for ($i = 1; $i -le 120; $i++) {
  Start-Sleep -Seconds 2
  $p.Refresh()

  foreach ($h in [U]::All()) {
    if ([U]::Cls($h) -ne '#32770') { continue }
    $cap = [U]::Txt($h); $kids = [U]::KidsText($h); $key = "$cap|$kids"
    if (-not $dismissed.ContainsKey($key)) { $dismissed[$key] = 1; "  t=$($i*2)s MODAL '" + $cap + "' :: " + $kids }
    foreach ($k in [U]::Kids($h)) {
      if ([U]::Cls($k) -eq 'Button' -and -not $clicked.ContainsKey($k.ToInt64())) {
        $clicked[$k.ToInt64()] = 1
        [U]::PostMessage($k, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null   # BM_CLICK
        "     BM_CLICK on '" + [U]::Txt($k) + "'"
      }
    }
    [U]::PostMessage($h, 0x0111, [IntPtr]1, [IntPtr]::Zero) | Out-Null   # WM_COMMAND IDOK
  }

  foreach ($h in [U]::All()) {
    $cap = [U]::Txt($h); $cls = [U]::Cls($h)
    if ($cap.Length -gt 0 -and $cls -ne '#32770' -and -not $seenWin.ContainsKey("$cls|$cap")) {
      $seenWin["$cls|$cap"] = 1; "  t=$($i*2)s WINDOW [$cls] '$cap'"
    }
  }

  if ($i % 4 -eq 0) { Snap ("$out\p20_t{0:d3}.png" -f ($i * 2)) }
  if ($p.HasExited) { "  EXITED t=$($i*2)s code=$($p.ExitCode)"; break }
}
if (-not $p.HasExited) { "  still alive after the watch window" }
Start-Sleep -Seconds 2

"=== 2) children of the client's own windows (find the login/game window)"
$kids = @()
foreach ($h in [U]::All()) {
  $pid2 = 0; [U]::GetWindowThreadProcessId($h, [ref]$pid2) | Out-Null
  if ($pid2 -eq $p.Id) { "  own window [" + [U]::Cls($h) + "] '" + [U]::Txt($h) + "'" }
}
"=== 3) GameLogs"
$gl = Join-Path $c 'GameLogs'
if (Test-Path $gl) { Get-ChildItem $gl -Recurse -File -ErrorAction SilentlyContinue | Select-Object FullName, Length | Format-Table -AutoSize | Out-String } else { "  (no GameLogs)" }
"=== 4) tcp"
try { Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue | Select-Object LocalPort, RemoteAddress, RemotePort, State | Format-Table -AutoSize | Out-String } catch { "  tcp query failed" }
Snap "$out\p20_final.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
