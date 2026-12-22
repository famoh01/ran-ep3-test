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

# --- DirectX link libraries: the 2007 tree expects them in =DX_Lib\x86
$dxlib = Join-Path $SrcRoot '=DX_Lib\x86'
"=DX_Lib\x86 exists = " + (Test-Path $dxlib)
if (Test-Path $dxlib) { "  libs: " + ((Get-ChildItem $dxlib -Filter *.lib | Select-Object -Expand Name) -join ', ') }
foreach ($need in @('d3dx9.lib','d3d9.lib','d3dxof.lib','dxguid.lib')) {
  $hit = Get-ChildItem $SrcRoot -Recurse -File -Filter $need -ErrorAction SilentlyContinue | Select-Object -First 1
  "  $need -> " + $(if ($hit) { $hit.FullName } else { 'MISSING' })
  if ($hit -and -not (Test-Path (Join-Path $dxlib $need))) {
    New-Item -ItemType Directory -Force -Path $dxlib | Out-Null
    Copy-Item $hit.FullName (Join-Path $dxlib $need) -Force
    "   -> copied into =DX_Lib\x86"
  }
}

"=== 2) source patches (HackShield off)"
python patches\fix_sources.py $SrcRoot
if ($LASTEXITCODE -ne 0) { "PATCH FAILED"; exit 1 }

"=== 2b) curated DirectX9 SDK headers (d3dx9* only)"
$dxsdk = Join-Path $SrcRoot '_dxsdk9'
New-Item -ItemType Directory -Force -Path $dxsdk | Out-Null
Copy-Item (Join-Path $SrcRoot '=DX_Include\d3dx9*.h') $dxsdk -Force
Copy-Item (Join-Path $SrcRoot '=DX_Include\d3dx9*.inl') $dxsdk -Force -ErrorAction SilentlyContinue
"d3dx9 headers = " + (Get-ChildItem $dxsdk -File).Count
# the 2008-era copies of the D3D/DXGI headers clash with the Windows 10 SDK
# (DXGI_FORMAT redefinition, wincodec.h syntax errors) -> let the SDK win
$clash = @('DXGI.h','DXGIType.h','dxgiformat.h','dxgitype.h','D3D10.h','D3D10effect.h','D3D10shader.h',
           'D3DX10.h','D3DX10core.h','D3DX10math.h','D3DX10math.inl','D3DX10mesh.h','D3DX10tex.h',
           'd3d10.h','d3d10misc.h','d3d10sdklayers.h','d3dx10async.h','d3d9.h','d3d9caps.h','d3d9types.h',
           'd3dcaps.h')   # keep d3d8*.h: the engine still uses IDirect3DDevice8 types
$removed = 0
foreach ($d in @('enginelib\DxCommon9','enginelib\DxCommon','enginelib\dxframe','=DX_Include')) {
  $full = Join-Path $SrcRoot $d
  if (-not (Test-Path $full)) { continue }
  foreach ($c in $clash) {
    $f = Join-Path $full $c
    if (Test-Path $f) { Remove-Item $f -Force; $removed++ }
  }
}
"clashing DX headers removed = $removed"

# tiny shim for API renames between the 2007 SDK headers and today's
$compat = @'
#pragma once
// DXMATERIAL member was renamed between D3DX versions (code uses the old name)
#define d3dMaterial MatD3D
// The engine still names its interfaces with the DX8 spellings (LPDIRECT3DDEVICE8 ...)
// even in the D3D9 build, because the 2007 DX SDK happened to provide those typedefs.
// Map them onto the D3D9 interfaces instead of pulling in the old d3d8types.h, which
// redefines half of the D3D9 enums.
#include <d3d9.h>
#ifndef EP3_DX8_COMPAT_TYPES
#define EP3_DX8_COMPAT_TYPES
typedef IDirect3DDevice9*        LPDIRECT3DDEVICE8, *PDIRECT3DDEVICE8;
typedef IDirect3DVertexBuffer9*  LPDIRECT3DVERTEXBUFFER8, *PDIRECT3DVERTEXBUFFER8;
typedef IDirect3DIndexBuffer9*   LPDIRECT3DINDEXBUFFER8, *PDIRECT3DINDEXBUFFER8;
typedef IDirect3DTexture9*       LPDIRECT3DTEXTURE8, *PDIRECT3DTEXTURE8;
typedef IDirect3DBaseTexture9*   LPDIRECT3DBASETEXTURE8;
typedef IDirect3DSurface9*       LPDIRECT3DSURFACE8, *PDIRECT3DSURFACE8;
typedef IDirect3DVolume9*        LPDIRECT3DVOLUME8;
typedef IDirect3DSwapChain9*     LPDIRECT3DSWAPCHAIN8;
typedef IDirect3DCubeTexture9*   LPDIRECT3DCUBETEXTURE8;
typedef D3DCAPS9                 D3DCAPS8;
typedef D3DMATERIAL9             D3DMATERIAL8;
typedef D3DLIGHT9                D3DLIGHT8;
typedef D3DVIEWPORT9             D3DVIEWPORT8;
typedef D3DADAPTER_IDENTIFIER9   D3DADAPTER_IDENTIFIER8;
typedef D3DCAPS9                 D3DCAPS8;
#endif
// D3D8-only render state, removed from d3d9types.h; the engine still toggles it
#ifndef D3DRS_SOFTWAREVERTEXPROCESSING
#define D3DRS_SOFTWAREVERTEXPROCESSING ((D3DRENDERSTATETYPE)256)
#endif
'@
Set-Content -Path (Join-Path $SrcRoot '_ep3compat.h') -Value $compat -Encoding ASCII

# --- _ep3stubs.cpp : replaces the DxErr9.lib helpers that are missing from the SDK copy
$stubs = @'
// [ep3build] minimal replacements for the DxErr9.lib error-string helpers.
// Only used for log text, never for control flow.
#include <windows.h>
extern "C" {
    const char*  WINAPI DXGetErrorStringA(HRESULT hr)       { return "D3D error"; }
    const WCHAR* WINAPI DXGetErrorStringW(HRESULT hr)       { return L"D3D error"; }
    const char*  WINAPI DXGetErrorString9A(HRESULT hr)      { return "D3D9 error"; }
    const WCHAR* WINAPI DXGetErrorString9W(HRESULT hr)      { return L"D3D9 error"; }
    const char*  WINAPI DXGetErrorString8A(HRESULT hr)      { return "D3D8 error"; }
    const WCHAR* WINAPI DXGetErrorString8W(HRESULT hr)      { return L"D3D8 error"; }
    const char*  WINAPI DXGetErrorDescriptionA(HRESULT hr)  { return ""; }
    const WCHAR* WINAPI DXGetErrorDescriptionW(HRESULT hr)  { return L""; }
    const char*  WINAPI DXGetErrorDescription9A(HRESULT hr) { return ""; }
    const WCHAR* WINAPI DXGetErrorDescription9W(HRESULT hr) { return L""; }
    const char*  WINAPI DXGetErrorDescription8A(HRESULT hr) { return ""; }
    const WCHAR* WINAPI DXGetErrorDescription8W(HRESULT hr) { return L""; }
}
'@
Set-Content -Path (Join-Path $SrcRoot '_ep3stubs.cpp') -Value $stubs -Encoding ASCII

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
$slnDirArg = '/p:SolutionDir=' + $SrcRoot + '\'
$margs = @()
$margs += $buildTarget
$margs += '/m'
$margs += '/nologo'
$margs += '/p:Configuration=Release'
$margs += '/p:Platform=Win32'
$margs += $slnDirArg
$margs += ('/flp:logfile=' + $log + ';verbosity=normal')
$margs += '/clp:ErrorsOnly;Summary'
if ($Prop) { $margs += $Prop }
"msbuild args: " + ($margs -join ' | ')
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
# bundle whatever we managed to build so a separate job can drop it into a client folder
$binDir = Join-Path $SrcRoot '_bin\Release'
if (Test-Path $binDir) {
  $zip = Join-Path $out 'clientbin.zip'
  if (Test-Path $zip) { Remove-Item $zip -Force }
  Compress-Archive -Path (Join-Path $binDir '*') -DestinationPath $zip -CompressionLevel Optimal -ErrorAction SilentlyContinue
  "clientbin.zip = " + ((Get-Item $zip -ErrorAction SilentlyContinue).Length)
}
"done"
