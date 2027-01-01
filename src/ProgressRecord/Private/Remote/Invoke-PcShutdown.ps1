function Invoke-PcShutdown {
    <#
    .SYNOPSIS
        Turns this PC off, or puts it to sleep.

    .DESCRIPTION
        - Shutdown       asks Windows for a normal shutdown (InitiateShutdown without force). A
                         program with unsaved work can hold it back. Over remoting it is
                         refused with code 1191 while someone is signed in
        - ForceShutdown  closes everything, so unsaved work is lost
        - Sleep          puts the PC to sleep

        Returns as soon as Windows accepted it, that doesn't mean that the PC is off yet.

        Runs on this PC, and on the other PCs inside Invoke-Command. That is why it is written
        for Windows PowerShell 5.1.

    .PARAMETER Action
        Shutdown, ForceShutdown or Sleep.

    .EXAMPLE
        Invoke-PcShutdown -Action Shutdown
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only called by a rule, through Invoke-RuleAction, that has -WhatIf')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Shutdown', 'ForceShutdown', 'Sleep')]
        [string]$Action
    )

    if (-not ('ProgressRecord.Shutdown' -as [type])) {
        # A process only may shut down after it turned on its right to do that
        Add-Type -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace ProgressRecord {
    public static class Shutdown {
        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        struct Privilege { public int Count; public long Id; public int Attributes; }
        [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, int access, out IntPtr token);
        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool LookupPrivilegeValue(string system, string name, out long id);
        [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref Privilege state, int length, IntPtr before, IntPtr size);
        [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern int InitiateShutdown(string computer, string message, int seconds, int flags, uint reason);
        [DllImport("powrprof.dll", SetLastError = true)] static extern bool SetSuspendState(bool hibernate, bool force, bool noWake);

        static void Allow() {
            IntPtr token;
            // TOKEN_ADJUST_PRIVILEGES and TOKEN_QUERY
            if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token)) throw new Win32Exception();
            try {
                Privilege state = new Privilege();
                state.Count = 1;
                state.Attributes = 2;
                if (!LookupPrivilegeValue(null, "SeShutdownPrivilege", out state.Id)) throw new Win32Exception();
                AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero);
                // It also returns true when the right was not given
                int error = Marshal.GetLastWin32Error();
                if (error != 0) throw new Win32Exception(error);
            }
            finally { CloseHandle(token); }
        }
        public static void PowerOff(bool force) {
            Allow();
            // SHUTDOWN_POWEROFF, with SHUTDOWN_FORCE_OTHERS. Over remoting every signed-in user is
            // an other one, and Windows refuses SHUTDOWN_FORCE_SELF there with code 87.
            // The reason is "other, planned"
            int error = InitiateShutdown(null, null, 0, force ? 9 : 8, 0x80000000);
            if (error != 0) throw new Win32Exception(error);
        }
        public static void Sleep() {
            Allow();
            if (!SetSuspendState(false, false, false)) throw new Win32Exception();
        }
    }
}
"@
    }
    if ($Action -eq 'Sleep') { [ProgressRecord.Shutdown]::Sleep() }
    else { [ProgressRecord.Shutdown]::PowerOff($Action -eq 'ForceShutdown') }
}
