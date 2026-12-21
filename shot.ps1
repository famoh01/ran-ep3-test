param(
    [string]$ClientDir = 'C:\ran\client',
    [string]$OutDir    = 'C:\ran\shots',
    [int]$Every        = 2,
    [int]$TotalSeconds = 45
)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
try {
    Add-Type -Namespace W -Name U -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowTextLength(System.IntPtr h);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowText(System.IntPtr h, System.Text.StringBuilder s, int n);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool PrintWindow(System.IntPtr h, System.IntPtr hdc, int flags);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool GetWindowRect(System.IntPtr h, out RECT r);
public struct RECT { public int Left, Top, Right, Bottom; }
'@
    [void][W.U]::SetProcessDPIAware()
} catch { "SetProcessDPIAware failed: $_" }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

"SessionId=$([System.Diagnostics.Process]::GetCurrentProcess().SessionId)  UserInteractive=$([Environment]::UserInteractive)"
$vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
"VirtualScreen: $($vs.Width)x$($vs.Height) at $($vs.X),$($vs.Y)"

function Get-GameProc {
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'MiniA|Minic|Ran' }
}

function Snap-Screen($path) {
    $bmp = New-Object System.Drawing.Bitmap $vs.Width, $vs.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($vs.X, $vs.Y, 0, 0, $bmp.Size)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

function Snap-Window($hwnd, $path) {
    $r = New-Object W.U+RECT
    [void][W.U]::GetWindowRect($hwnd, [ref]$r)
    $w = $r.Right - $r.Left; $h = $r.Bottom - $r.Top
    if ($w -le 1 -or $h -le 1 -or $w -gt 4000 -or $h -gt 4000) { return $false }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    $ok = [W.U]::PrintWindow($hwnd, $hdc, 2)
    $g.ReleaseHdc($hdc); $g.Dispose()
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $ok
}

# find game window
$hwnd = [IntPtr]::Zero
$deadline = (Get-Date).AddSeconds(60)
while ((Get-Date) -lt $deadline) {
    $p = Get-GameProc | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
    if ($p) { $hwnd = $p.MainWindowHandle; "game window: $($p.ProcessName) hwnd=$hwnd title='$($p.MainWindowTitle)'"; break }
    Start-Sleep -Milliseconds 500
}
if ($hwnd -eq [IntPtr]::Zero) { "NO GAME WINDOW FOUND" } else { $hwnd.ToString() | Set-Content "$OutDir\hwnd.txt" }

$n = 0
$end = (Get-Date).AddSeconds($TotalSeconds)
while ((Get-Date) -lt $end) {
    $n++
    Snap-Screen ("{0}\screen_{1:d3}.png" -f $OutDir, $n)
    if ($hwnd -ne [IntPtr]::Zero) {
        [void](Snap-Window $hwnd ("{0}\window_{1:d3}.png" -f $OutDir, $n))
    }
    Start-Sleep -Seconds $Every
}
"captured $n frames"

# final diagnostics
Get-GameProc | Select-Object ProcessName, Id, Responding, MainWindowTitle | Format-Table -AutoSize | Out-String | Tee-Object -Append "$OutDir\diag.txt"
Get-Process | Sort-Object -Property WS -Descending | Select-Object -First 15 ProcessName, Id, WS | Format-Table -AutoSize | Out-String | Tee-Object -Append "$OutDir\diag.txt"
"--- BugTrap / dumps ---" | Tee-Object -Append "$OutDir\diag.txt"
Get-ChildItem $ClientDir -Filter '*.dmp' -ErrorAction SilentlyContinue | Select-Object Name, Length | Out-String | Tee-Object -Append "$OutDir\diag.txt"
Get-ChildItem $ClientDir -Filter '*.log' -ErrorAction SilentlyContinue | Select-Object Name, Length, LastWriteTime | Out-String | Tee-Object -Append "$OutDir\diag.txt"
