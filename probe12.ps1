param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$src = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static List<IntPtr> ByPid(int pid) {
    var r = new List<IntPtr>();
    EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero);
    return r;
  }
  public static string Dump(IntPtr h) {
    var sb = new StringBuilder();
    sb.Append("[" + Cls(h) + "] " + Txt(h));
    EnumChildWindows(h, (ch, l) => { sb.Append(" | " + Cls(ch) + "=" + Txt(ch)); return true; }, IntPtr.Zero);
    return sb.ToString();
  }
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
function RunVariant($tag, $seconds) {
  "##### variant $tag"
  $p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
  "pid=$($p.Id)"
  for ($i = 1; $i -le $seconds; $i++) {
    Start-Sleep -Seconds 2
    $wins = [W]::ByPid($p.Id)
    foreach ($h in $wins) {
      $d = [W]::Dump($h)
      if ($d -match 'Runtime|Error|Hack|crash|BugTrap') { "  t=$($i*2)s $d" }
    }
    $p.Refresh(); if ($p.HasExited) { "  EXITED at $($i*2)s code=$($p.ExitCode)"; break }
  }
  Snap ("$out\$tag.png")
  "  windows: " + (($wins | ForEach-Object { [W]::Cls($_) + '|' + [W]::Txt($_) }) -join ' ; ')
  return $p
}
"### A baseline"
$p = @(RunVariant 'A_baseline' 10)[-1]
$p.Refresh()
if (-not $p.HasExited) {
  "  dumping hung process for offline stack analysis"
  $pd = 'C:\ran\procdump.exe'
  if (-not (Test-Path $pd)) {
    Invoke-WebRequest 'https://download.sysinternals.com/files/Procdump.zip' -OutFile 'C:\ran\procdump.zip' -UseBasicParsing
    Expand-Archive 'C:\ran\procdump.zip' -DestinationPath 'C:\ran\pd' -Force
    Copy-Item 'C:\ran\pd\procdump.exe' $pd -Force
  }
  & $pd -accepteula -ma -o "C:\ran\out\abort.dmp" $p.Id 2>&1 | Select-Object -Last 3
  if (Test-Path 'C:\ran\out\abort.dmp') { "  dump size: " + (Get-Item 'C:\ran\out\abort.dmp').Length } 
  $cdb = 'C:\Program Files (x86)\Windows Kits\10\Debuggers\x86\cdb.exe'
  if ((Test-Path $cdb) -and (Test-Path 'C:\ran\out\abort.dmp')) {
    & $cdb -z 'C:\ran\out\abort.dmp' -c "~*kb 25; q" 2>&1 | Out-File 'C:\ran\out\stacks.txt' -Encoding utf8
    "  stacks written"
  }
  try { $p.Kill() } catch {}
}
"### B no HackWilldie.dll"
Rename-Item "$c\HackWilldie.dll" 'HackWilldie.dll.bak' -Force -ErrorAction SilentlyContinue
$p2 = @(RunVariant 'B_noHackWilldie' 10)[-1]
if ($p2 -and -not $p2.HasExited) { try { $p2.Kill() } catch {} }
Rename-Item "$c\HackWilldie.dll.bak" 'HackWilldie.dll' -Force -ErrorAction SilentlyContinue
"### C no HackWilldie + no HackShield folder"
Rename-Item "$c\HackWilldie.dll" 'HackWilldie.dll.bak' -Force -ErrorAction SilentlyContinue
Rename-Item "$c\HackShield" 'HackShield.bak' -Force -ErrorAction SilentlyContinue
$p3 = @(RunVariant 'C_noHackShield_noHW' 10)[-1]
if ($p3 -and -not $p3.HasExited) { try { $p3.Kill() } catch {} }
Rename-Item "$c\HackWilldie.dll.bak" 'HackWilldie.dll' -Force -ErrorAction SilentlyContinue
Rename-Item "$c\HackShield.bak" 'HackShield' -Force -ErrorAction SilentlyContinue
"done"
