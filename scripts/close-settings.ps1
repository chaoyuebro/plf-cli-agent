[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidateRange(1, 2147483647)]
    [int]$ClientPid
)

$ErrorActionPreference = 'Stop'
$client = Get-Process -Id $ClientPid
if ($client.ProcessName -ine 'EJClient') { throw "PID $ClientPid is not EJClient." }

if (-not ('PlfSettingsWindow' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class PlfSettingsWindow
{
    private delegate bool EnumProc(IntPtr hwnd, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumProc callback, IntPtr state);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder title, int capacity);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hwnd, StringBuilder name, int capacity);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);

    private static bool IsSettings(IntPtr hwnd, uint expectedPid)
    {
        uint pid;
        GetWindowThreadProcessId(hwnd, out pid);
        if (pid != expectedPid) return false;
        var text = new StringBuilder(128);
        var windowClass = new StringBuilder(64);
        GetWindowText(hwnd, text, text.Capacity);
        GetClassName(hwnd, windowClass, windowClass.Capacity);
        return windowClass.ToString() == "#32770" && text.ToString() == "\u7cfb\u7edf\u8bbe\u7f6e";
    }

    public static IntPtr[] Find(uint expectedPid)
    {
        var matches = new HashSet<IntPtr>();
        EnumWindows(delegate(IntPtr root, IntPtr state) {
            uint pid;
            GetWindowThreadProcessId(root, out pid);
            if (pid != expectedPid) return true;
            if (IsSettings(root, expectedPid)) matches.Add(root);
            EnumChildWindows(root, delegate(IntPtr child, IntPtr unused) {
                if (IsSettings(child, expectedPid)) matches.Add(child);
                return true;
            }, IntPtr.Zero);
            return true;
        }, IntPtr.Zero);
        return new List<IntPtr>(matches).ToArray();
    }

    public static bool Close(IntPtr hwnd, uint pid)
    {
        const uint WM_CLOSE = 0x0010;
        return IsSettings(hwnd, pid) && PostMessage(hwnd, WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
    }

    public static bool IsOpen(IntPtr hwnd, uint pid)
    {
        return IsSettings(hwnd, pid) && IsWindowVisible(hwnd);
    }
}
'@
}

$matches = @([PlfSettingsWindow]::Find([uint32]$ClientPid))
if ($matches.Count -eq 0) { throw "No System Settings dialog found in EJClient PID $ClientPid." }
if ($matches.Count -ne 1) { throw "Multiple System Settings dialogs found in EJClient PID $ClientPid. Close the intended one manually." }

$hwnd = $matches[0]
if (!$PSCmdlet.ShouldProcess("System Settings dialog in EJClient PID $ClientPid", 'Send WM_CLOSE')) { return }
if (![PlfSettingsWindow]::Close($hwnd, [uint32]$ClientPid)) { throw 'The settings dialog changed or WM_CLOSE was rejected.' }

$wait = [Diagnostics.Stopwatch]::StartNew()
while ([PlfSettingsWindow]::IsOpen($hwnd, [uint32]$ClientPid) -and $wait.ElapsedMilliseconds -lt 2000) {
    Start-Sleep -Milliseconds 100
}
if ([PlfSettingsWindow]::IsOpen($hwnd, [uint32]$ClientPid)) {
    throw 'The dialog is still open. Check EJClient for a confirmation prompt.'
}
[pscustomobject]@{ client_pid = $ClientPid; closed = $true }
