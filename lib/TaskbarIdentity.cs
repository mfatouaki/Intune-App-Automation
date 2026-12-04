using System;
using System.Runtime.InteropServices;

namespace IntuneAppAutomation
{
    public static class TaskbarIdentity
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = true)]
        private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

        [DllImport("shell32.dll", PreserveSig = true)]
        private static extern int GetCurrentProcessExplicitAppUserModelID(out IntPtr appId);

        public static void Apply()
        {
            Marshal.ThrowExceptionForHR(SetCurrentProcessExplicitAppUserModelID("IntuneAppAutomation.Desktop"));
        }

        public static string Read()
        {
            IntPtr value;
            Marshal.ThrowExceptionForHR(GetCurrentProcessExplicitAppUserModelID(out value));
            try { return Marshal.PtrToStringUni(value); }
            finally { Marshal.FreeCoTaskMem(value); }
        }
    }
}
