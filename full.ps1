param([string]$c = 'C:\ran\client')
$ErrorActionPreference = 'Continue'
$pw = 'nankoh2011'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
"### 1 sql"
if (-not (Get-Service -Name 'MSSQL*' -ErrorAction SilentlyContinue)) {
  choco install sql-server-express -y --no-progress --params "'/INSTANCENAME=SQLEXPRESS /TCPENABLED=1'" 2>&1 | Select-Object -Last 5
}
Get-Service -Name 'MSSQL*' | ForEach-Object { try { Start-Service $_.Name } catch {} }
Start-Sleep -Seconds 15
Add-Type -AssemblyName System.Data
$srv = 'localhost\SQLEXPRESS'
function Cnn($db = 'master') { $cn = New-Object System.Data.SqlClient.SqlConnection ("Server=$srv;Database=$db;Integrated Security=True;TrustServerCertificate=True;Connect Timeout=90"); $cn.Open(); return $cn }
function Exec($q, $db = 'master') { $cn = Cnn $db; $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 600; $n = $cm.ExecuteNonQuery(); $cn.Close(); return $n }
function Q($q, $db = 'master') {
  $cn = Cnn $db; $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 600
  $rd = $cm.ExecuteReader(); $rows = @()
  $cols = @(); for ($i = 0; $i -lt $rd.FieldCount; $i++) { $cols += $rd.GetName($i) }
  Write-Host ('  cols: ' + ($cols -join ' | '))
  while ($rd.Read()) {
    $vals = @(); for ($i = 0; $i -lt $rd.FieldCount; $i++) { $v = $rd.GetValue($i); if ($v -is [byte[]]) { $vals += '<bin>' } else { $vals += ($v -as [string]) } }
    $rows += ($vals -join ' | ')
  }
  $rd.Close(); $cn.Close(); return $rows
}
try { Exec "EXEC xp_instance_regwrite N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'LoginMode', REG_DWORD, 2" | Out-Null } catch {}
try { Exec "ALTER LOGIN sa WITH CHECK_POLICY = OFF" | Out-Null; Exec "ALTER LOGIN sa ENABLE" | Out-Null; Exec "ALTER LOGIN sa WITH PASSWORD = '$pw'" | Out-Null; "sa ok" } catch { "sa err $_" }
Get-Service 'MSSQL$SQLEXPRESS' | Restart-Service -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 20
$dd = (Get-ChildItem 'C:\Program Files\Microsoft SQL Server' -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MSSQL*' } | Select-Object -First 1)
$dataDir = Join-Path $dd.FullName 'MSSQL\DATA'
$dbSrc = Join-Path $env:GITHUB_WORKSPACE 'db'
foreach ($db in 'RanUser', 'RanGame1', 'RanShop', 'RanLog') {
  $bak = Join-Path $dbSrc "$db.bak"
  try {
    $cn = Cnn; $cm = $cn.CreateCommand(); $cm.CommandText = "RESTORE FILELISTONLY FROM DISK='$bak'"; $cm.CommandTimeout = 300
    $rd = $cm.ExecuteReader(); $clauses = @(); $i = 0
    while ($rd.Read()) { $ln = $rd.GetString(0); $i++; $ext = '.mdf'; if ($i -gt 1) { $ext = '.ndf' }; if ($ln -match 'log') { $ext = '.ldf' }; $clauses += "MOVE '$ln' TO '$(Join-Path $dataDir ($db + "_$i" + $ext))'" }
    $rd.Close(); $cn.Close()
    Exec ("RESTORE DATABASE [$db] FROM DISK='$bak' WITH REPLACE, " + ($clauses -join ', ')) | Out-Null
    "  $db restored"
  } catch { "  $db FAILED: $($_.Exception.Message)" }
}
"### 2 odbc dsn (32 + 64 bit registry)"
foreach ($arch in 'SOFTWARE\ODBC\ODBC.INI', 'SOFTWARE\WOW6432Node\ODBC\ODBC.INI') {
  $base = "HKLM:\$arch"
  $ds = "$base\ODBC Data Sources"
  New-Item -Path $ds -Force | Out-Null
  foreach ($d in 'RanUser', 'RanGame1', 'RanShop', 'RanLog') {
    New-Item -Path "$base\$d" -Force | Out-Null
    Set-ItemProperty -Path "$base\$d" -Name 'Driver' -Value 'C:\Windows\SysWOW64\sqlsrv32.dll'
    Set-ItemProperty -Path "$base\$d" -Name 'Server' -Value $srv
    Set-ItemProperty -Path "$base\$d" -Name 'Database' -Value $d
    Set-ItemProperty -Path "$ds" -Name $d -Value 'SQL Server'
  }
  "$arch done"
}
try { $o = New-Object System.Data.Odbc.OdbcConnection "DSN=RanUser;UID=sa;PWD=$pw"; $o.Open(); "dsn RanUser ok as sa"; $o.Close() } catch { "dsn test err: $($_.Exception.Message)" }
"### 3 db content"
try { "users:"; Q 'SELECT TOP 10 * FROM RanUser.dbo.UserInfo' } catch { "err $_" }
try { "chars:"; Q 'SELECT TOP 5 ChaNum, ChaName, ChaSchool, ChaLevel, ChaMapID, ChaPosX, ChaPosY FROM RanGame1.dbo.ChaInfo' } catch { "err $_" }
"### 4 servers"
$sz = 'C:\Program Files\7-Zip\7z.exe'; if (-not (Test-Path $sz)) { $sz = '7z' }
& $sz x -y -oC:\srv srvpack.zip | Out-Null
$i = 0
foreach ($n in @('[1]SvrSession.exe', '[2]SvrField.exe', '[3]SvrAgent.exe', '[4]SvrLogin.exe')) {
  $i++
  $p = Start-Process -FilePath (Join-Path 'C:\srv' $n) -WorkingDirectory 'C:\srv' -PassThru -RedirectStandardOutput "C:\ran\out\srv$i.out.txt" -RedirectStandardError "C:\ran\out\srv$i.err.txt"
  Start-Sleep -Seconds 5
  $p.Refresh(); "  $n pid=$($p.Id) exited=$($p.HasExited)"
}
for ($k = 0; $k -lt 10; $k++) {
  $l = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -in @(2001, 2002, 2003, 2008, 3000, 3003, 3004, 8123) }
  if ($l) { "  listening: " + (($l | ForEach-Object { $_.LocalPort }) -join ','); break }
  Start-Sleep -Seconds 5
}
foreach ($f in 1..4) {
  $fp = "C:\ran\out\srv$f.out.txt"
  if (Test-Path $fp) { "---- srv$f stdout ----"; Get-Content $fp -Raw }
  $fe = "C:\ran\out\srv$f.err.txt"
  if (Test-Path $fe) { "---- srv$f stderr ----"; Get-Content $fe -Raw }
}
"### 5 client"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$src = @'
using System;using System.Runtime.InteropServices;using System.Text;using System.Collections.Generic;
public class W {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public static List<IntPtr> ByPid(int pid) { var r = new List<IntPtr>(); EnumWindows((h, l) => { int p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) r.Add(h); return true; }, IntPtr.Zero); return r; }
  public static string Cls(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(512); GetWindowText(h, s, 512); return s.ToString(); }
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static int ClickOk(IntPtr h) {
    int n = 0;
    EnumChildWindows(h, (ch, l) => { if (Cls(ch) == "Button") { SendMessage(ch, 0x00F5, IntPtr.Zero, IntPtr.Zero); n++; } return true; }, IntPtr.Zero);
    return n;
  }
  public static string Dump(IntPtr h) { var sb = new StringBuilder(); sb.Append("[" + Cls(h) + "] " + Txt(h)); EnumChildWindows(h, (ch, l) => { sb.Append(" | " + Cls(ch) + "=" + Txt(ch)); return true; }, IntPtr.Zero); return sb.ToString(); }
}
'@
Add-Type -TypeDefinition $src
function Snap($p) {
  $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
}
function Pump($pid_, $tag, $n, $dismiss) {
  for ($i = 1; $i -le $n; $i++) {
    Start-Sleep -Seconds 2
    $wins = [W]::ByPid($pid_)
    foreach ($h in $wins) {
      $d = [W]::Dump($h)
      if ($d -match 'Runtime|Error|Hack|crash|BugTrap|connect|Connect') {
        Write-Host "  $tag t=$($i*2) $d"
        if ($dismiss -and [W]::Cls($h) -eq '#32770') { [W]::ClickOk($h) | Out-Null; Write-Host "  $tag clicked ok" }
      }
    }
    if ($i % 3 -eq 0) { Snap ("$out\$tag{0:d2}.png" -f $i) }
    $ps = Get-Process -Id $pid_ -ErrorAction SilentlyContinue
    if (-not $ps) { Write-Host "  $tag PROCESS GONE at $($i*2)s"; break }
  }
  Snap "$out\${tag}_final.png"
  $wc = (Get-NetTCPConnection -OwningProcess $pid_ -ErrorAction SilentlyContinue | ForEach-Object { "$($_.LocalPort)->$($_.RemoteAddress):$($_.RemotePort) $($_.State)" }) -join ' ; '
  Write-Host "  $tag tcp: $wc"
}
$p = Start-Process -FilePath "$c\MiniA.exe" -WorkingDirectory $c -ArgumentList '/app_run' -PassThru
Write-Host "client pid=$($p.Id)"
Pump $p.Id 'S' 20 $true
"### done"
