$ErrorActionPreference = 'Continue'
$pw = 'nankoh2011'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
if (-not (Get-Service -Name 'MSSQL*' -ErrorAction SilentlyContinue)) {
  "### installing sql-server-express"
  choco install sql-server-express -y --no-progress --params "'/INSTANCENAME=SQLEXPRESS /TCPENABLED=1'" 2>&1 | Select-Object -Last 8
}
Get-Service -Name 'MSSQL*' | ForEach-Object { try { Start-Service $_.Name } catch {} }
Start-Sleep -Seconds 15
Add-Type -AssemblyName System.Data
$srv = 'localhost\SQLEXPRESS'
function Cnn($db = 'master') {
  $cn = New-Object System.Data.SqlClient.SqlConnection ("Server=$srv;Database=$db;Integrated Security=True;TrustServerCertificate=True;Connect Timeout=90")
  $cn.Open(); return $cn
}
function Exec($q, $db = 'master') {
  $cn = Cnn $db; $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 600
  $n = $cm.ExecuteNonQuery(); $cn.Close(); return $n
}
function Rows($q, $db = 'master') {
  $cn = Cnn $db; $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 600
  $rd = $cm.ExecuteReader()
  $t = New-Object System.Data.DataTable
  $t.Load($rd); $cn.Close(); return $t
}
"### sql up: " + ((Rows 'SELECT @@VERSION').Rows[0][0] -split "`n")[0]
try { Exec "EXEC xp_instance_regwrite N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'LoginMode', REG_DWORD, 2" | Out-Null } catch { "loginmode err $_" }
try { Exec "ALTER LOGIN sa WITH CHECK_POLICY = OFF" | Out-Null; Exec "ALTER LOGIN sa ENABLE" | Out-Null; Exec "ALTER LOGIN sa WITH PASSWORD = '$pw'" | Out-Null; "sa configured" } catch { "sa err: $($_.Exception.Message)" }
Get-Service 'MSSQL$SQLEXPRESS' | Restart-Service -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 20
$dd = (Get-ChildItem 'C:\Program Files\Microsoft SQL Server' -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MSSQL*' } | Select-Object -First 1)
$dataDir = Join-Path $dd.FullName 'MSSQL\DATA'
$dbSrc = Join-Path $env:GITHUB_WORKSPACE 'db'
"dataDir=$dataDir dbSrc=$dbSrc"
foreach ($db in 'RanUser', 'RanGame1', 'RanShop', 'RanLog') {
  $bak = Join-Path $dbSrc "$db.bak"
  if (-not (Test-Path $bak)) { "missing $bak"; continue }
  try {
    $cn = Cnn; $cm = $cn.CreateCommand(); $cm.CommandText = "RESTORE FILELISTONLY FROM DISK='$bak'"; $cm.CommandTimeout = 300
    $rd = $cm.ExecuteReader()
    $clauses = @(); $i = 0
    while ($rd.Read()) {
      $ln = $rd.GetString(0); $i++
      $ext = '.mdf'; if ($i -gt 1) { $ext = '.ndf' }
      if ($ln -match 'log') { $ext = '.ldf' }
      $clauses += "MOVE '$ln' TO '$(Join-Path $dataDir ($db + "_$i" + $ext))'"
      "  file $i : $ln"
    }
    $rd.Close(); $cn.Close()
    $sql = "RESTORE DATABASE [$db] FROM DISK='$bak' WITH REPLACE, " + ($clauses -join ', ')
    Exec $sql | Out-Null
    "  $db restored"
  } catch { "  $db FAILED: $($_.Exception.Message)" }
}
"### databases"; Rows 'SELECT name FROM sys.databases' | Format-Table -AutoSize | Out-String
"### odbc dsns"
foreach ($d in 'RanUser', 'RanGame1', 'RanShop', 'RanLog') {
  try {
    Remove-OdbcDsn -Name $d -DsnType System -ErrorAction SilentlyContinue
    Add-OdbcDsn -Name $d -DriverName 'SQL Server' -DsnType System -SetPropertyValue @("Server=$srv", "Database=$d") -ErrorAction SilentlyContinue
    "dsn $d ok"
  } catch { "dsn $d err $($_.Exception.Message)" }
}
Get-OdbcDsn -DsnType System | Select-Object Name, DriverName | Format-Table -AutoSize | Out-String
"### test sa login via dsn"
try {
  $o = New-Object System.Data.Odbc.OdbcConnection "DSN=RanUser;UID=sa;PWD=$pw"
  $o.Open(); $c = $o.CreateCommand(); $c.CommandText = 'SELECT DB_NAME()'
  "dsn RanUser as sa -> " + $c.ExecuteScalar(); $o.Close()
} catch { "dsn test err: $($_.Exception.Message)" }
"### tables"
try { Rows "SELECT TABLE_CATALOG, TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_TYPE='BASE TABLE' AND TABLE_CATALOG LIKE 'Ran%' ORDER BY 1,2" | Format-Table -AutoSize | Out-String -Width 200 } catch { "err $_" }
"### accounts"
try { Rows 'SELECT TOP 20 * FROM RanUser.dbo.UserInfo' | Format-Table -AutoSize | Out-String -Width 250 } catch { "err $_" }
"### characters"
try { Rows 'SELECT TOP 20 * FROM RanGame1.dbo.ChaInfo' | Format-Table -AutoSize | Out-String -Width 400 } catch { "err $_" }
"### start servers"
$sz = 'C:\Program Files\7-Zip\7z.exe'; if (-not (Test-Path $sz)) { $sz = '7z' }
& $sz x -y -oC:\srv srvpack.zip | Out-Null
foreach ($n in @('[1]SvrSession.exe', '[2]SvrField.exe', '[3]SvrAgent.exe', '[4]SvrLogin.exe')) {
  $p = Start-Process -FilePath (Join-Path 'C:\srv' $n) -WorkingDirectory 'C:\srv' -PassThru
  Start-Sleep -Seconds 6
  $p.Refresh(); "$n exited=$($p.HasExited)"
}
Get-NetTCPConnection -State Listen | Where-Object { $_.LocalPort -in @(2001, 2002, 2003, 2008, 3000, 3003, 3004, 8123) } | Select-Object LocalPort, OwningProcess | Format-Table -AutoSize | Out-String
Get-Process | Where-Object { $_.MainWindowTitle } | Select-Object ProcessName, MainWindowTitle | Format-Table -AutoSize | Out-String
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
$b = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
$g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
$b.Save("$out\servers.png", [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $b.Dispose()
"done"
