$ErrorActionPreference = 'Continue'
$pw = 'nankoh2011'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
"### install sql server express"
if (-not (Get-Service -Name 'MSSQL*' -ErrorAction SilentlyContinue)) {
  choco install sql-server-express -y --no-progress --params "'/INSTANCENAME=SQLEXPRESS /SECURITYMODE=SQL /SAPWD=$pw /TCPENABLED=1'" 2>&1 | Select-Object -Last 25
}
Get-Service -Name 'MSSQL*' | Select-Object Name, Status | Format-Table -AutoSize | Out-String
Get-Service -Name 'MSSQL*' | ForEach-Object { try { Start-Service $_.Name } catch {} }
Start-Sleep -Seconds 20
Add-Type -AssemblyName System.Data
function Sql($srv, $q, $db = 'master') {
  $cn = New-Object System.Data.SqlClient.SqlConnection ("Server=$srv;Database=$db;Integrated Security=True;TrustServerCertificate=True;Connect Timeout=60")
  $cn.Open()
  $cm = $cn.CreateCommand(); $cm.CommandText = $q; $cm.CommandTimeout = 300
  $t = New-Object System.Data.DataTable
  $t.Load($cm.ExecuteReader()) | Out-Null
  $cn.Close()
  return $t
}
$srv = 'localhost\SQLEXPRESS'
try { Sql $srv 'SELECT @@VERSION' | Format-List | Out-String } catch { "connect failed: $($_.Exception.Message)" }
"databases:"; try { Sql $srv 'SELECT name, state_desc FROM sys.databases' | Format-Table -AutoSize | Out-String } catch { "err $_" }
$dbSrc = Join-Path $env:GITHUB_WORKSPACE 'db'
"dbSrc=$dbSrc"; Get-ChildItem $dbSrc -ErrorAction SilentlyContinue | Select-Object Name, Length | Format-Table -AutoSize | Out-String
$dd = (Get-ChildItem 'C:\Program Files\Microsoft SQL Server' -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'MSSQL*' } | Select-Object -First 1)
$dataDir = Join-Path $dd.FullName 'MSSQL\DATA'
"dataDir=$dataDir exists=" + (Test-Path $dataDir)
foreach ($db in 'RanUser', 'RanGame1', 'RanShop', 'RanLog') {
  $bak = Join-Path $dbSrc "$db.bak"
  if (-not (Test-Path $bak)) { "missing $bak"; continue }
  try {
    $fl = Sql $srv "RESTORE FILELISTONLY FROM DISK='$bak'"
    $clauses = @()
    $i = 0
    foreach ($r in $fl.Rows) {
      $i++
      $ext = if ($r.LogicalName -like '*log*') { '_log.ldf' } else { '.mdf' }
      $target = Join-Path $dataDir ($db + "_$i" + $ext)
      $clauses += "MOVE '$($r.LogicalName)' TO '$target'"
    }
    $sql = "RESTORE DATABASE [$db] FROM DISK='$bak' WITH REPLACE, " + ($clauses -join ', ')
    "restoring $db : $sql"
    Sql $srv $sql | Out-Null
    "  $db restored"
  } catch { "  $db FAILED: $($_.Exception.Message)" }
}
"databases after:"; try { Sql $srv 'SELECT name FROM sys.databases' | Format-Table -AutoSize | Out-String } catch {}
"### schema"
try { Sql $srv "SELECT TABLE_CATALOG, TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_TYPE='BASE TABLE' ORDER BY 1,2" $null | Format-Table -AutoSize | Out-String -Width 200 } catch { "err $_" }
"### accounts"
try { Sql $srv 'SELECT TOP 30 * FROM RanUser.dbo.UserInfo' | Format-Table -AutoSize | Out-String -Width 250 } catch { "err $_" }
"### characters"
try { Sql $srv 'SELECT TOP 30 ChaNum, ChaName, ChaSchool, ChaLevel, ChaMapID, ChaPosX, ChaPosY, ChaInvenLine FROM RanGame1.dbo.ChaInfo' | Format-Table -AutoSize | Out-String -Width 250 } catch { "err $_" }
"### cha columns"
try { Sql $srv "SELECT COLUMN_NAME, DATA_TYPE FROM RanGame1.INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME='ChaInfo' ORDER BY ORDINAL_POSITION" | Format-Table -AutoSize | Out-String -Width 200 } catch { "err $_" }
"### user columns"
try { Sql $srv "SELECT COLUMN_NAME, DATA_TYPE FROM RanUser.INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME='UserInfo' ORDER BY ORDINAL_POSITION" | Format-Table -AutoSize | Out-String -Width 200 } catch { "err $_" }
"### enable mixed mode + sa"
try {
  Sql $srv "EXEC xp_instance_regwrite N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'LoginMode', REG_DWORD, 2" | Out-Null
  Sql $srv "ALTER LOGIN sa ENABLE; ALTER LOGIN sa WITH PASSWORD = 'nankoh2011';" | Out-Null
  "sa enabled"
} catch { "sa setup err $($_.Exception.Message)" }
"done"
