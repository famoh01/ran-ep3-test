param([string]$c = 'C:\ran\client')
# probe19: the HackShield "Developer Version" modal is what blocks the client.
# Dismiss it (and any other HS modal) automatically and watch whether the game boots.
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
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public static List<IntPtr> All() { var r = new List<IntPtr>(); EnumWindows((h,l)=>{ if(IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static List<IntPtr> Kids(IntPtr h) { var r = new List<IntPtr>(); EnumChildWindows(h,(k,l)=>{ r.Add(k); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h,s,256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(2048); GetWindowText(h,s,2048); return s.ToString(); }
  public static string KidsText(IntPtr h) { var sb = new StringBuilder(); foreach (var k in Kids(h)) { var t = Txt(k); if (t.Length>0) sb.Append(t).Append(" | "); } return sb.ToString(); }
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

"=== dismiss any dialog that is already on screen"
foreach ($h in [U]::All()) {
  if ([U]::Cls($h) -eq '#32770') { "  dismissing '" + [U]::Txt($h) + "'"; [U]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
}

$exe = Join-Path $c 'MiniA.exe'
"=== launch (md5 " + (Md5 $exe) + ")"
$before = @(Get-ChildItem $c -Recurse -File -ErrorAction SilentlyContinue | Select-Object -Expand FullName)

$p = Start-Process -FilePath $exe -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
"pid = $($p.Id)"

$dismissed = @{}
$seenWin = @{}
$start = Get-Date
for ($i = 1; $i -le 90; $i++) {
  Start-Sleep -Seconds 2
  $p.Refresh()

  # dismiss every HackShield / CRT modal we can see, repeatedly
  foreach ($h in [U]::All()) {
    if ([U]::Cls($h) -ne '#32770') { continue }
    $cap = [U]::Txt($h)
    $kids = [U]::KidsText($h)
    $key = "$cap|$kids"
    if (-not $dismissed.ContainsKey($key)) {
      $dismissed[$key] = 1
      "  t=$($i*2)s MODAL '" + $cap + "' :: " + $kids
    }
    # click the first button child (OK) then close the dialog
    foreach ($k in [U]::Kids($h)) {
      if ([U]::Cls($k) -eq 'Button') {
        [U]::SendMessage($k, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null   # BM_CLICK
        "     clicked button '" + [U]::Txt($k) + "'"
      }
    }
    [U]::PostMessage($h, 0x0111, [IntPtr]1, [IntPtr]::Zero) | Out-Null   # WM_COMMAND IDOK
    [U]::PostMessage($h, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null  # WM_CLOSE
  }

  # remember every window that ever appeared
  foreach ($h in [U]::All()) {
    $cap = [U]::Txt($h); $cls = [U]::Cls($h)
    if ($cap.Length -gt 0 -and -not $seenWin.ContainsKey("$cls|$cap")) {
      $seenWin["$cls|$cap"] = 1
      "  t=$($i*2)s WINDOW [$cls] '$cap'"
    }
  }

  if ($i % 5 -eq 0) { Snap ("$out\p19_t{0:d3}.png" -f ($i * 2)) }
  if ($p.HasExited) { "  EXITED at t=$($i*2)s code=$($p.ExitCode)"; break }
}

"=== GameLogs"
$gl = Join-Path $c 'GameLogs'
if (Test-Path $gl) { Get-ChildItem $gl -Recurse -File | Select-Object FullName, Length | Format-Table -AutoSize | Out-String } else { "  (no GameLogs folder)" }
"=== files created during the run"
$after = @(Get-ChildItem $c -Recurse -File -ErrorAction SilentlyContinue | Select-Object -Expand FullName)
Compare-Object $before $after | Where-Object { $_.SideIndicator -eq '=>' } | Select-Object -First 30 -Expand InputObject | Out-String
"=== tcp"
(Get-NetTCPConnection -OwningProcess $p.Id -ErrorAction SilentlyContinue | Select-Object LocalPort, RemoteAddress, RemotePort, State | Format-Table -AutoSize | Out-String)
Snap "$out\p19_final.png"
Get-Process -Name MiniA -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill() } catch {} }
"done"
