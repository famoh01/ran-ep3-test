param(
  [string]$SrcRoot = 'C:\src\ep7',
  [string]$Target  = 'all',   # 'all' = whole solution, otherwise a project name (e.g. MfcExLib, Basic)
  [string]$Prop    = ''
)
# Option A: rebuild the EP7 client from source with VS2022 and HackShield disabled.
$ErrorActionPreference = 'Continue'
$out = 'C:\ran\out'; New-Item -ItemType Directory -Force -Path $out | Out-Null
$log = Join-Path $out 'msbuild.log'
Remove-Item $log -Force -ErrorAction SilentlyContinue

"=== 0) toolchain"
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$msb = Join-Path $vsPath 'MSBuild\Current\Bin\MSBuild.exe'
"vs       = $vsPath"
"msbuild  = $msb"
if (-not (Test-Path $msb)) { "MSBUILD MISSING"; exit 1 }
& $msb -version | Select-Object -First 1
"toolsets = " + ((Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue | Select-Object -Expand Name) -join ', ')
$mfcHit = Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue |
          ForEach-Object { Join-Path $_.FullName 'atlmfc\include\afxwin.h' } | Where-Object { Test-Path $_ }
"mfc      = " + ($mfcHit -join ', ')

"=== 1) source tree"
if (-not (Test-Path (Join-Path $SrcRoot 'ep7.sln'))) {
  $zip = 'srcpkg\ep7_source.zip'
  "source zip = $zip (" + (Get-Item $zip).Length + ' bytes)'
  $sz = 'C:\Program Files\7-Zip\7z.exe'; if (-not (Test-Path $sz)) { $sz = '7z' }
  New-Item -ItemType Directory -Force -Path $SrcRoot | Out-Null
  & $sz x -y "-o$SrcRoot" $zip | Select-Object -Last 2
  if (-not (Test-Path (Join-Path $SrcRoot 'ep7.sln'))) { "SOURCE EXTRACT FAILED"; exit 1 }
} else { "source already extracted (cache)" }
"ep7.sln    = " + (Test-Path (Join-Path $SrcRoot 'ep7.sln'))
"cpp files  = " + (Get-ChildItem $SrcRoot -Include *.cpp,*.c -Recurse -File -ErrorAction SilentlyContinue).Count

"=== 2) source patches (HackShield off)"
python patches\fix_sources.py $SrcRoot
if ($LASTEXITCODE -ne 0) { "PATCH FAILED"; exit 1 }

"=== 2b) curated DirectX9 SDK headers (d3dx9* only)"
$dxsdk = Join-Path $SrcRoot '_dxsdk9'
New-Item -ItemType Directory -Force -Path $dxsdk | Out-Null
Copy-Item (Join-Path $SrcRoot '=DX_Include\d3dx9*.h') $dxsdk -Force
Copy-Item (Join-Path $SrcRoot '=DX_Include\d3dx9*.inl') $dxsdk -Force -ErrorAction SilentlyContinue
"d3dx9 headers = " + (Get-ChildItem $dxsdk -File).Count

"=== 3) install the VS2022 projects into the source tree"
$map = Get-Content build\copymap.json -Raw | ConvertFrom-Json
foreach ($k in $map.PSObject.Properties.Name) {
  $dir = Join-Path $SrcRoot $map.$k
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item (Join-Path 'build' $k) (Join-Path $dir $k) -Force
  "  $k -> $($map.$k)"
}
Copy-Item 'build\ep3client.sln' (Join-Path $SrcRoot 'ep3client.sln') -Force

$buildTarget = Join-Path $SrcRoot 'ep3client.sln'
if ($Target -and $Target -ne 'all') {
  if (-not $map.PSObject.Properties.Name.Contains($Target + '.vcxproj')) { "unknown project: $Target"; exit 1 }
  $buildTarget = Join-Path (Join-Path $SrcRoot $map.($Target + '.vcxproj')) ($Target + '.vcxproj')
}
"target   = $buildTarget"

"=== 4) build"
$margs = @($buildTarget, '/m', '/nologo', '/p:Configuration=Release', '/p:Platform=Win32',
           "/flp:logfile=$log;verbosity=normal", '/clp:ErrorsOnly;Summary')
if ($Prop) { $margs += $Prop }
& $msb @margs
"msbuild exit = $LASTEXITCODE"

"=== 5) errors (unique)"
if (Test-Path $log) {
  $errs = Select-String -LiteralPath $log -Pattern ': (error|fatal error) ' -ErrorAction SilentlyContinue |
          ForEach-Object { $_.Line.Trim() } | Sort-Object -Unique
  "unique errors: " + $errs.Count
  $errs | Select-Object -First 150 | ForEach-Object { "  " + $_ }
  "--- by code"
  $errs | ForEach-Object { if ($_ -match '(error [A-Z]+\d+)') { $matches[1] } } |
    Group-Object | Sort-Object Count -Descending | Select-Object Count, Name -First 25 | Format-Table -AutoSize | Out-String
  "--- first failing files"
  $errs | ForEach-Object { if ($_ -match '([^\\/:*?"<>|]+\.(cpp|c|h))\(') { $matches[1] } } |
    Group-Object | Sort-Object Count -Descending | Select-Object Count, Name -First 25 | Format-Table -AutoSize | Out-String
}

"=== 6) outputs"
Get-ChildItem (Join-Path $SrcRoot '_bin') -Recurse -File -ErrorAction SilentlyContinue |
  Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String
Copy-Item (Join-Path $SrcRoot '_bin\Release\*.exe') $out -ErrorAction SilentlyContinue
Copy-Item (Join-Path $SrcRoot '_bin\Release\*.dll') $out -ErrorAction SilentlyContinue
"done"
