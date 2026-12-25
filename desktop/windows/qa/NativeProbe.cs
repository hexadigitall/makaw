using System;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace Makaw.QA
{
    public static class NativeProbe
    {
        public static int Launch(string aumid) { return Launch(aumid, ""); }

        public static int Launch(string aumid, string arguments)
        {
            var manager = (IApplicationActivationManager)new ActivationManager();
            try
            {
                int pid;
                Marshal.ThrowExceptionForHR(manager.ActivateApplication(aumid, arguments, 2, out pid));
                return pid;
            }
            finally { Marshal.ReleaseComObject(manager); }
        }

        public static int[] Bounds(IntPtr handle)
        {
            RECT rect;
            if (!GetWindowRect(handle, out rect)) throw new System.ComponentModel.Win32Exception();
            return new[] { rect.Left, rect.Top, rect.Right - rect.Left, rect.Bottom - rect.Top };
        }

        public static int[] WorkArea(IntPtr handle)
        {
            var info = new MONITORINFO { Size = Marshal.SizeOf(typeof(MONITORINFO)) };
            if (!GetMonitorInfo(MonitorFromWindow(handle, 2), ref info)) throw new System.ComponentModel.Win32Exception();
            return new[] { info.Work.Left, info.Work.Top, info.Work.Right - info.Work.Left, info.Work.Bottom - info.Work.Top };
        }

        public static string PdfHandler(string aumid)
        {
            using (var choices = Registry.ClassesRoot.OpenSubKey(@".pdf\OpenWithProgids"))
            {
                if (choices != null)
                {
                    foreach (string choice in choices.GetValueNames())
                    {
                        using (var app = Registry.ClassesRoot.OpenSubKey(choice + @"\Application"))
                        {
                            if (app != null && string.Equals(app.GetValue("AppUserModelID") as string, aumid,
                                StringComparison.OrdinalIgnoreCase)) return choice;
                        }
                    }
                }
            }
            throw new InvalidOperationException("The registered package is not an Open With handler for PDF.");
        }

        public static void OpenWith(string handler, string path)
        {
            var info = new SHELLEXECUTEINFO
            {
                Size = Marshal.SizeOf(typeof(SHELLEXECUTEINFO)),
                Mask = 0x0401, // SEE_MASK_FLAG_NO_UI | SEE_MASK_CLASSNAME
                Verb = "open", File = path, Class = handler, Show = 1,
            };
            if (!ShellExecuteEx(ref info)) throw new System.ComponentModel.Win32Exception();
        }

        public static bool Resize(IntPtr handle, int logicalWidth)
        {
            var rect = Bounds(handle);
            return SetWindowPos(handle, IntPtr.Zero, 0, 0, (int)Math.Round(logicalWidth * GetDpiForWindow(handle) / 96d),
                rect[3], 0x0002 | 0x0004 | 0x0010); // no move, z-order change or activation
        }

        public static bool TryKeyChord(IntPtr handle, byte modifier, byte key)
        {
            SetForegroundWindow(handle);
            if (GetForegroundWindow() != handle) return false;
            keybd_event(modifier, 0, 0, UIntPtr.Zero);
            keybd_event(key, 0, 0, UIntPtr.Zero);
            keybd_event(key, 0, 2, UIntPtr.Zero);
            keybd_event(modifier, 0, 2, UIntPtr.Zero);
            return true;
        }

        public static bool Close(IntPtr handle) { return PostMessage(handle, 0x10, IntPtr.Zero, IntPtr.Zero); }

        public static IntPtr OwnedFileDialog(IntPtr owner)
        {
            IntPtr result = IntPtr.Zero;
            EnumWindows(delegate(IntPtr window, IntPtr ignored)
            {
                if (!IsWindowVisible(window) || GetWindow(window, 4) != owner) return true;
                var name = new System.Text.StringBuilder(64);
                GetClassName(window, name, name.Capacity);
                if (name.ToString() != "#32770") return true;
                result = window;
                return false;
            }, IntPtr.Zero);
            return result;
        }

        public static string PackageFullName(IntPtr process)
        {
            uint length = 0;
            int code = GetPackageFullName(process, ref length, null);
            if (code == 15700) return null; // APPMODEL_ERROR_NO_PACKAGE
            if (code != 122) throw new System.ComponentModel.Win32Exception(code);
            var name = new System.Text.StringBuilder((int)length);
            code = GetPackageFullName(process, ref length, name);
            if (code != 0) throw new System.ComponentModel.Win32Exception(code);
            return name.ToString();
        }

        public static bool TryRightClick(IntPtr owner, int x, int y)
        {
            SetForegroundWindow(owner);
            if (GetForegroundWindow() != owner || GetAncestor(WindowFromPoint(new POINT { X = x, Y = y }), 2) != owner)
                return false;
            POINT previous;
            if (!GetCursorPos(out previous) || !SetCursorPos(x, y)) return false;
            try
            {
                mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero);
                mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero);
                return true;
            }
            finally { SetCursorPos(previous.X, previous.Y); }
        }

        [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
        private class ActivationManager { }

        [ComImport, Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IApplicationActivationManager
        {
            [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string aumid,
                [MarshalAs(UnmanagedType.LPWStr)] string args, uint options, out int pid);
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X, Y; }
        private delegate bool EnumWindowCallback(IntPtr window, IntPtr data);
        [StructLayout(LayoutKind.Sequential)]
        private struct MONITORINFO { public int Size; public RECT Monitor, Work; public int Flags; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct SHELLEXECUTEINFO
        {
            public int Size;
            public uint Mask;
            public IntPtr Window;
            public string Verb, File, Parameters, Directory;
            public int Show;
            public IntPtr Instance, IdList;
            public string Class;
            public IntPtr ClassKey;
            public uint HotKey;
            public IntPtr Icon, Process;
        }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool ShellExecuteEx(ref SHELLEXECUTEINFO info);
        [DllImport("user32.dll", SetLastError = true)] private static extern bool GetWindowRect(IntPtr window, out RECT bounds);
        [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y,
            int width, int height, uint flags);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr data);
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr window, uint msg, IntPtr wp, IntPtr lp);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowCallback callback, IntPtr data);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
        [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr window, uint flags);
        [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(POINT point);
        [DllImport("user32.dll")] private static extern bool GetCursorPos(out POINT point);
        [DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
        [DllImport("user32.dll")] private static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, System.Text.StringBuilder name, int length);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)] private static extern int GetPackageFullName(IntPtr process, ref uint length, System.Text.StringBuilder name);
    }
}
