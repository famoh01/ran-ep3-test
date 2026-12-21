param(
  [string]$SrcRoot = 'C:\src\ep7',
  [string]$Target  = 'build\ep3client.sln',
  [string]$Prop    = ''
)
# Option A: rebuild the EP7 client from source with VS2022 and HackShield disabled.
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
$log = Join-Path $out 'msbuild.log'

"=== 0) toolchain"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
"vs       = $vsPath"
$msb = Join-Path $vsPath 'MSBuild\Current\Bin\MSBuild.exe'
"msbuild  = $msb"
if (-not (Test-Path $msb)) { "MSBUILD MISSING"; exit 1 }
& $msb -version | Select-Object -First 2
"mfc      = " + (Test-Path (Join-Path $vsPath 'VC\Tools\MSVC\*\atlmfc\include\afxwin.h') )
Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -ErrorAction SilentlyContinue | Select-Object Name | Format-Table -AutoSize | Out-String
$mfcHit = Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue |
          ForEach-Object { Join-Path $_.FullName 'atlmfc\include\afxwin.h' } | Where-Object { Test-Path $_ }
"mfc headers found: " + ($mfcHit -join ', ')

"=== 1) source tree"
if (-not (Test-Path (Join-Path $SrcRoot 'ep7.sln'))) {
  New-Item -ItemType Directory -Force -Path 'C:\src\dl' | Out-Null
  python fetch_client.py $env:SRC_ZIP_ID 'C:\src\dl\src.zip'
  if ($LASTEXITCODE -ne 0) { "SOURCE DOWNLOAD FAILED"; exit 1 }
  $sz = 'C:\Program Files\7-Zip\7z.exe'; if (-not (Test-Path $sz)) { $sz = '7z' }
  New-Item -ItemType Directory -Force -Path $SrcRoot | Out-Null
  & $sz x -y "-o$SrcRoot" 'C:\src\dl\src.zip' | Select-Object -Last 3
  Remove-Item -Force 'C:\src\dl\src.zip' -ErrorAction SilentlyContinue
} else { "source already extracted (cache)" }
"ep7.sln   = " + (Test-Path (Join-Path $SrcRoot 'ep7.sln'))
"projects  = " + (Get-ChildItem $SrcRoot -Filter *.vcproj -Recurse -ErrorAction SilentlyContinue).Count
"cpp files = " + (Get-ChildItem $SrcRoot -Include *.cpp,*.c -Recurse -File -ErrorAction SilentlyContinue).Count

"=== 2) source patches (HackShield off)"
python patches\fix_sources.py $SrcRoot
if ($LASTEXITCODE -ne 0) { "PATCH FAILED"; exit 1 }

"=== 3) build"
$args = @($Target, '/m', '/nologo', '/p:Configuration=Release', '/p:Platform=Win32',
          "/flp:logfile=$log;verbosity=normal", '/clp:ErrorsOnly;Summary')
if ($Prop) { $args += $Prop }
& $msb @args
$code = $LASTEXITCODE
"msbuild exit = $code"

"=== 4) errors (unique)"
if (Test-Path $log) {
  $errs = Select-String -LiteralPath $log -Pattern ': (error|fatal error) ' -ErrorAction SilentlyContinue |
          ForEach-Object { $_.Line.Trim() } | Sort-Object -Unique
  "unique errors: " + $errs.Count
  $errs | Select-Object -First 120 | ForEach-Object { "  " + $_ }
  "--- error codes by frequency"
  $errs | ForEach-Object { if ($_ -match '(error [A-Z]+\d+)') { $matches[1] } } |
    Group-Object | Sort-Object Count -Descending | Select-Object Count, Name -First 20 | Format-Table -AutoSize | Out-String
}

"=== 5) outputs"
Get-ChildItem (Join-Path $SrcRoot '_bin') -Recurse -File -ErrorAction SilentlyContinue |
  Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
Copy-Item (Join-Path $SrcRoot '_bin\Release\*.exe') $out -ErrorAction SilentlyContinue
Copy-Item (Join-Path $SrcRoot '_bin\Release\*.dll') $out -ErrorAction SilentlyContinue
"done"
