# 向战团窗口发送点击和按键。窗口不在最前面时拒绝发送，不会点到别的程序。
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class GameInput {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr window, out int process);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr window, ref Point point);
}
'@
[void][GameInput]::SetProcessDPIAware()

function Set-GameFront($Process) {
    $Process.Refresh()
    # 后台进程要先有一次输入，系统才允许它切换前台窗口
    [GameInput]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [GameInput]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
    [void][GameInput]::SetForegroundWindow($Process.MainWindowHandle)
    Start-Sleep -Milliseconds 400
}

function Test-GameFront($Process) {
    $id = 0
    [void][GameInput]::GetWindowThreadProcessId([GameInput]::GetForegroundWindow(), [ref] $id)
    return $id -eq $Process.Id
}

# 坐标是占窗口宽、高的比例。
function Send-GameClick($Process, [double] $X, [double] $Y) {
    if (-not (Test-GameFront $Process)) { Set-GameFront $Process }
    if (-not (Test-GameFront $Process)) { throw '战团窗口不在最前面，停止发送点击。' }
    $rect = New-Object GameInput+Rect; $origin = New-Object GameInput+Point
    [void][GameInput]::GetClientRect($Process.MainWindowHandle, [ref] $rect)
    [void][GameInput]::ClientToScreen($Process.MainWindowHandle, [ref] $origin)
    [void][GameInput]::SetCursorPos($origin.X + [int]($rect.Right * $X), $origin.Y + [int]($rect.Bottom * $Y))
    Start-Sleep -Milliseconds 150
    [GameInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60
    [GameInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 90
}

# 按下或松开一个键，按扫描码发送。
function Set-GameKey($Process, [byte] $Scan, [bool] $Down) {
    if (-not (Test-GameFront $Process)) { Set-GameFront $Process }
    if (-not (Test-GameFront $Process)) { throw '战团窗口不在最前面，停止发送按键。' }
    [GameInput]::keybd_event(0, $Scan, $(if ($Down) { 8 } else { 10 }), [UIntPtr]::Zero)
}

# 按住一个键若干毫秒。
function Send-GameKey($Process, [byte] $Scan, [int] $Milliseconds) {
    Set-GameKey $Process $Scan $true; Start-Sleep -Milliseconds $Milliseconds
    Set-GameKey $Process $Scan $false
}
