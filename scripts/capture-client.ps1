[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateRange(1, 2147483647)]
    [int]$ClientPid,

    [Parameter(Mandatory)]
    [string]$Output
)

$ErrorActionPreference = 'Stop'
$client = Get-Process -Id $ClientPid
if ($client.ProcessName -ine 'EJClient') { throw "PID $ClientPid is not EJClient." }
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if ([IO.Path]::GetExtension($path) -ine '.png' -or (Test-Path -LiteralPath $path)) {
    throw 'Use a new .png output path.'
}
if (!(Test-Path -LiteralPath ([IO.Path]::GetDirectoryName($path)) -PathType Container)) {
    throw 'The PNG output directory does not exist.'
}

Add-Type -AssemblyName System.Drawing
if (-not ('PlfClientCapture' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class PlfClientCapture
{
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdc, uint flags);
}
'@
}

$main = $client.MainWindowHandle
if ($main -eq [IntPtr]::Zero) { throw "EJClient PID $ClientPid has no main window." }
$rootOwner = [PlfClientCapture]::GetAncestor($main, 3) # GA_ROOTOWNER
[uint32]$ownerPid = 0
[void][PlfClientCapture]::GetWindowThreadProcessId($rootOwner, [ref]$ownerPid)
if ($ownerPid -ne $ClientPid) { throw 'The root window does not belong to the selected client.' }

$restored = [PlfClientCapture]::IsIconic($rootOwner)
if ($restored) {
    [void][PlfClientCapture]::ShowWindowAsync($rootOwner, 9) # SW_RESTORE
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while ([PlfClientCapture]::IsIconic($rootOwner) -and $wait.ElapsedMilliseconds -lt 2000) {
        Start-Sleep -Milliseconds 50
    }
    if ([PlfClientCapture]::IsIconic($rootOwner)) { throw 'The client stayed minimized.' }
}

$rect = New-Object PlfClientCapture+Rect
if (![PlfClientCapture]::IsWindowVisible($rootOwner) -or
    ![PlfClientCapture]::GetWindowRect($rootOwner, [ref]$rect)) { throw 'The client window is unavailable.' }
$width = $rect.Right - $rect.Left
$height = $rect.Bottom - $rect.Top
if ($width -le 0 -or $height -le 0) { throw 'The client window has no drawable area.' }

$bitmap = [Drawing.Bitmap]::new($width, $height)
try {
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $hdc = $graphics.GetHdc()
        try {
            if (![PlfClientCapture]::PrintWindow($rootOwner, $hdc, 2) -and
                ![PlfClientCapture]::PrintWindow($rootOwner, $hdc, 0)) {
                throw 'PrintWindow failed for the selected client.'
            }
        } finally { $graphics.ReleaseHdc($hdc) }
    } finally { $graphics.Dispose() }

    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew)
    try { $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png) }
    finally { $stream.Dispose() }
} finally { $bitmap.Dispose() }

[pscustomobject]@{ client_pid = $ClientPid; output = $path; width = $width; height = $height; restored = $restored }
