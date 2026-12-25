# Arrange all open RobloxPlayerBeta windows into a neat grid (default 2x2)
# Usage: powershell -ExecutionPolicy Bypass -File .\tools\tile_roblox_4.ps1
# Safe pure Windows Win32 API (MoveWindow/ShowWindow) — no third-party EXE or login access.

Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class WinTile {
    [DllImport("user32.dll")]
    public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@

$procs = @(Get-Process -Name "RobloxPlayerBeta" -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Sort-Object Id)
if ($procs.Count -eq 0) {
    Write-Host "No RobloxPlayerBeta windows found."
    exit 0
}

$area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$cols = if ($procs.Count -le 1) { 1 } elseif ($procs.Count -le 4) { 2 } else { [math]::Ceiling([math]::Sqrt($procs.Count)) }
$rows = [math]::Ceiling($procs.Count / $cols)
$w = [math]::Floor($area.Width / $cols)
$h = [math]::Floor($area.Height / $rows)

for ($i = 0; $i -lt $procs.Count; $i++) {
    $col = $i % $cols
    $row = [math]::Floor($i / $cols)
    $x = $area.X + ($col * $w)
    $y = $area.Y + ($row * $h)
    $hwnd = $procs[$i].MainWindowHandle
    [void][WinTile]::ShowWindow($hwnd, 9) # SW_RESTORE
    [void][WinTile]::MoveWindow($hwnd, $x, $y, $w, $h, $true)
    Write-Host ("Tiled PID {0} -> ({1},{2}) {3}x{4}" -f $procs[$i].Id, $x, $y, $w, $h)
}
Write-Host ("Done: arranged {0} Roblox window(s) in {1}x{2} grid." -f $procs.Count, $cols, $rows)
