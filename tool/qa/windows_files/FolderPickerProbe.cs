using System;
using System.Runtime.InteropServices;
using System.Text;

namespace Makaw.QA;

public static class FolderPickerProbe
{
    public static IntPtr FindOwned(IntPtr owner)
    {
        int expected = Pid(owner);
        if (expected == 0) return IntPtr.Zero;
        var found = IntPtr.Zero;
        EnumWindows((window, _) =>
        {
            if (window != owner && IsWindowVisible(window) && Pid(window) == expected && ClassName(window) == "#32770" &&
                GetWindow(window, 4) == owner)
            {
                found = window;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static string[] Schema(IntPtr owner, IntPtr dialog)
    {
        if (FindOwned(owner) != dialog || dialog == IntPtr.Zero) return Array.Empty<string>();
        var found = new System.Collections.Generic.List<string>();
        EnumChildWindows(dialog, (child, _) =>
        {
            if (Pid(child) == Pid(dialog) && IsWindowVisible(child))
            {
                var parent = GetParent(child);
                found.Add($"{ClassName(child)}:{GetDlgCtrlID(child)} under {ClassName(parent)}:{GetDlgCtrlID(parent)} enabled={IsWindowEnabled(child)}");
            }
            return found.Count < 80;
        }, IntPtr.Zero);
        return found.ToArray();
    }

    public static void SelectFolder(IntPtr owner, IntPtr dialog, string folder)
    {
        RequireForeground(owner, dialog);
        var canonical = System.IO.Path.GetFullPath(folder);
        if (!string.Equals(canonical, folder, StringComparison.OrdinalIgnoreCase) ||
            !canonical.StartsWith(@"D:\Makaw-QA", StringComparison.OrdinalIgnoreCase) || !System.IO.Directory.Exists(canonical))
            throw new ArgumentException("Use only the generated D: folder fixture.", nameof(folder));
        // FOS_PICKFOLDERS exposes a direct Folder edit, not the Open File combo box.
        var edit = RequireChild(dialog, 1152, "Edit", dialog);
        if ((GetWindowLong(edit, -16) & 0x0800) != 0) throw new InvalidOperationException("The folder field is read-only.");
        var observed = new StringBuilder(folder.Length + 1);
        if (SetText(edit, 0x000C, UIntPtr.Zero, folder, 0x0002, 4000, out var accepted) == IntPtr.Zero || accepted == UIntPtr.Zero ||
            ReadText(edit, 0x000D, (UIntPtr)(folder.Length + 1), observed, 0x0002, 4000, out _) == IntPtr.Zero ||
            observed.ToString() != folder) throw new InvalidOperationException("Picker did not retain the generated folder path; no selection made.");
        RequireForeground(owner, dialog);
        var select = RequireChild(dialog, 1, "Button", dialog);
        if (SendMessageTimeout(select, 0x00F5, UIntPtr.Zero, IntPtr.Zero, 0x0002, 4000, out _) == IntPtr.Zero && IsWindow(dialog))
            throw new InvalidOperationException("The owned Select Folder button did not respond.");
    }

    public static void SelectDocumentFile(IntPtr owner, IntPtr dialog, string path)
    {
        RequireForeground(owner, dialog);
        var canonical = System.IO.Path.GetFullPath(path);
        if (!string.Equals(canonical, path, StringComparison.OrdinalIgnoreCase) ||
            !canonical.StartsWith(@"D:\Makaw-QA\", StringComparison.OrdinalIgnoreCase) ||
            !System.IO.File.Exists(canonical)) throw new ArgumentException("Use a generated D: file fixture.", nameof(path));
        var outer = RequireChild(dialog, 1148, "ComboBoxEx32", dialog);
        var combo = RequireChild(outer, 1148, "ComboBox", dialog);
        var edit = RequireChild(combo, 1148, "Edit", dialog);
        if ((GetWindowLong(edit, -16) & 0x0800) != 0) throw new InvalidOperationException("The file field is read-only.");
        var observed = new StringBuilder(path.Length + 1);
        if (SetText(edit, 0x000C, UIntPtr.Zero, path, 0x0002, 4000, out var accepted) == IntPtr.Zero || accepted == UIntPtr.Zero ||
            ReadText(edit, 0x000D, (UIntPtr)(path.Length + 1), observed, 0x0002, 4000, out _) == IntPtr.Zero ||
            observed.ToString() != path) throw new InvalidOperationException("Picker did not retain the generated file path; no selection made.");
        ClickButton(owner, dialog, 1);
    }

    public static void Cancel(IntPtr owner, IntPtr dialog) => ClickButton(owner, dialog, 2);

    private static void ClickButton(IntPtr owner, IntPtr dialog, int id)
    {
        RequireForeground(owner, dialog);
        var button = RequireChild(dialog, id, "Button", dialog);
        if (SendMessageTimeout(button, 0x00F5, UIntPtr.Zero, IntPtr.Zero, 0x0002, 4000, out _) == IntPtr.Zero && IsWindow(dialog))
            throw new InvalidOperationException("The owned picker button did not respond.");
    }

    private static void RequireForeground(IntPtr owner, IntPtr dialog)
    {
        if (dialog == IntPtr.Zero || Foreground() != dialog || FindOwned(owner) != dialog)
            throw new InvalidOperationException("The exact owned folder picker is not foreground; no picker input sent.");
    }

    private static IntPtr RequireChild(IntPtr parent, int id, string name, IntPtr dialog)
    {
        var child = GetDlgItem(parent, id);
        if (child == IntPtr.Zero || GetParent(child) != parent || ClassName(child) != name || Pid(child) != Pid(dialog) ||
            !IsWindowVisible(child) || !IsWindowEnabled(child)) throw new InvalidOperationException($"Unexpected native picker control schema ({name}:{id}).");
        return child;
    }

    public static int Pid(IntPtr window) { GetWindowThreadProcessId(window, out int pid); return pid; }
    private static string ClassName(IntPtr window) { var name = new StringBuilder(128); GetClassName(window, name, name.Capacity); return name.ToString(); }
    private delegate bool EnumWindow(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr window, EnumWindow callback, IntPtr data);
    [DllImport("user32.dll")] private static extern int GetDlgCtrlID(IntPtr window);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint relation);
    [DllImport("user32.dll", EntryPoint="GetForegroundWindow")] public static extern IntPtr Foreground();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr window);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] private static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll", EntryPoint="GetWindowLongW")] private static extern int GetWindowLong(IntPtr window, int index);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW")] private static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr w, IntPtr l, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode)] private static extern IntPtr SetText(IntPtr window, uint message, UIntPtr w, string l, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll", EntryPoint="SendMessageTimeoutW", CharSet=CharSet.Unicode)] private static extern IntPtr ReadText(IntPtr window, uint message, UIntPtr w, StringBuilder l, uint flags, uint timeout, out UIntPtr result);
}
