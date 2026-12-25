using System;
using System.Runtime.InteropServices;
using System.Text;

namespace Makaw.QA
{
    // Only exercise the exact package window's own foreground Windows folder picker.
    public static class DownloadPickerProbe
    {
        public static bool OwnsForeground(IntPtr owner, IntPtr dialog)
        {
            return owner != IntPtr.Zero && dialog != IntPtr.Zero && IsWindowVisible(dialog) &&
                GetForegroundWindow() == dialog && GetWindow(dialog, 4) == owner && Pid(dialog) == Pid(owner) && ClassName(dialog) == "#32770";
        }

        public static void ChooseFolder(IntPtr owner, IntPtr dialog, string path)
        {
            Require(owner, dialog);
            // The native FolderPicker exposes a direct "Folder" edit (1152),
            // not FileOpenPicker's legacy filename ComboBox (1148).
            var edit = Child(dialog, dialog, 1152, "Edit");
            if ((GetWindowLong(edit, -16) & 0x0800) != 0) throw new InvalidOperationException("Owned folder edit is read-only.");
            var actual = new StringBuilder(path.Length + 1);
            if (SetText(edit, 0x000c, UIntPtr.Zero, path, 2, 4000, out var set) == IntPtr.Zero || set == UIntPtr.Zero ||
                ReadText(edit, 0x000d, (UIntPtr)(path.Length + 1), actual, 2, 4000, out _) == IntPtr.Zero || actual.ToString() != path)
                throw new InvalidOperationException("The owned picker did not retain the exact synthetic folder path.");
            Click(owner, dialog, 1);
        }

        public static void Cancel(IntPtr owner, IntPtr dialog) => Click(owner, dialog, 2);
        private static void Click(IntPtr owner, IntPtr dialog, int id)
        {
            Require(owner, dialog);
            var button = Child(dialog, dialog, id, "Button");
            if (SendMessageTimeout(button, 0x00f5, UIntPtr.Zero, IntPtr.Zero, 2, 4000, out _) == IntPtr.Zero && IsWindow(dialog))
                throw new InvalidOperationException("Owned folder picker did not accept the requested command.");
        }

        private static void Require(IntPtr owner, IntPtr dialog)
        {
            if (!OwnsForeground(owner, dialog)) throw new InvalidOperationException("Exact folder picker foreground/ownership lost. No input sent.");
        }

        private static IntPtr Child(IntPtr dialog, IntPtr parent, int id, string name)
        {
            var child = GetDlgItem(parent, id);
            if (child == IntPtr.Zero || GetParent(child) != parent || !IsWindowVisible(child) || !IsWindowEnabled(child) ||
                Pid(child) != Pid(dialog) || ClassName(child) != name) throw new InvalidOperationException($"Missing owned folder picker control {name}:{id}.");
            return child;
        }

        public static string[] Describe(IntPtr owner, IntPtr dialog)
        {
            var found = new System.Collections.Generic.List<string>();
            if (!OwnsForeground(owner, dialog)) return found.ToArray();
            EnumChildWindows(dialog, (w, _) => {
                if (Pid(w) == Pid(dialog) && IsWindowVisible(w))
                {
                    var parent = GetParent(w);
                    found.Add($"{ClassName(w)}:{GetDlgCtrlID(w)} parent={ClassName(parent)}:{GetDlgCtrlID(parent)} enabled={IsWindowEnabled(w)}");
                }
                return found.Count < 100;
            }, IntPtr.Zero);
            return found.ToArray();
        }

        private delegate bool EnumCallback(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr owner, EnumCallback callback, IntPtr data);
        [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr window);

        private static string ClassName(IntPtr window) { var name = new StringBuilder(64); GetClassName(window, name, name.Capacity); return name.ToString(); }
        private static uint Pid(IntPtr window) { GetWindowThreadProcessId(window, out var id); return id; }
        [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr parent, int id);
        [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint option);
        [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr window);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint id);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int count);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeout(IntPtr window, uint msg, UIntPtr w, IntPtr l, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW", CharSet = CharSet.Unicode)] private static extern IntPtr SetText(IntPtr window, uint msg, UIntPtr w, string l, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll", EntryPoint = "SendMessageTimeoutW", CharSet = CharSet.Unicode)] private static extern IntPtr ReadText(IntPtr window, uint msg, UIntPtr w, StringBuilder l, uint flags, uint timeout, out UIntPtr result);
    }
}
