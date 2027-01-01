using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace ProgressRecord
{
    // The parts of Windows Core Audio that are needed to see who uses a microphone. The order
    // of the methods must stay the same as in Windows, also for the ones that are not used.

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumerator { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        void EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceCollection
    {
        void GetCount(out int count);
        void Item(int index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        void Activate(ref Guid interfaceId, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object result);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionManager2
    {
        void GetAudioSessionControl();
        void GetSimpleAudioVolume();
        void GetSessionEnumerator(out IAudioSessionEnumerator sessions);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionEnumerator
    {
        void GetCount(out int count);
        void GetSession(int index, [MarshalAs(UnmanagedType.IUnknown)] out object session);
    }

    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionControl2
    {
        void GetState(out int state);
        void GetDisplayName();
        void SetDisplayName();
        void GetIconPath();
        void SetIconPath();
        void GetGroupingParam();
        void SetGroupingParam();
        void RegisterAudioSessionNotification();
        void UnregisterAudioSessionNotification();
        void GetSessionIdentifier();
        void GetSessionInstanceIdentifier();
        void GetProcessId(out uint processId);
    }

    public static class Microphone
    {
        private const int Capture = 1;
        private const int DeviceActive = 1;
        private const int AllContexts = 23;
        private const int SessionActive = 1;

        // Why a microphone could not be read the last time, or null
        public static string Problem;

        // The process ids of the programs that use a microphone now
        public static uint[] GetActiveProcessIds()
        {
            Problem = null;
            var ids = new List<uint>();
            object enumerator = null;
            IMMDeviceCollection devices = null;
            try
            {
                enumerator = new MMDeviceEnumerator();
                ((IMMDeviceEnumerator)enumerator).EnumAudioEndpoints(Capture, DeviceActive, out devices);
                int count;
                devices.GetCount(out count);
                int failed = 0;
                for (int i = 0; i < count; i++)
                {
                    // A microphone can be unplugged just now, the others still count
                    try { AddActive(devices, i, ids); }
                    catch (Exception e)
                    {
                        if (++failed == count) throw;
                        Problem = e.Message;
                    }
                }
            }
            finally
            {
                Release(devices);
                Release(enumerator);
            }
            return ids.ToArray();
        }

        private static void AddActive(IMMDeviceCollection devices, int index, List<uint> ids)
        {
            IMMDevice device = null;
            object manager = null;
            IAudioSessionEnumerator sessions = null;
            try
            {
                devices.Item(index, out device);
                Guid managerId = typeof(IAudioSessionManager2).GUID;
                device.Activate(ref managerId, AllContexts, IntPtr.Zero, out manager);
                ((IAudioSessionManager2)manager).GetSessionEnumerator(out sessions);
                int count;
                sessions.GetCount(out count);
                for (int i = 0; i < count; i++)
                {
                    object session = null;
                    try
                    {
                        sessions.GetSession(i, out session);
                        var control = (IAudioSessionControl2)session;
                        int state;
                        control.GetState(out state);
                        if (state != SessionActive) continue;
                        uint id;
                        control.GetProcessId(out id);
                        ids.Add(id);
                    }
                    finally { Release(session); }
                }
            }
            finally
            {
                Release(sessions);
                Release(manager);
                Release(device);
            }
        }

        // The agent asks this every second for hours, so nothing waits for the garbage collector
        private static void Release(object item)
        {
            if (item != null) Marshal.ReleaseComObject(item);
        }
    }
}
