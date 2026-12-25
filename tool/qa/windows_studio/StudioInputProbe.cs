using System;
using System.Runtime.InteropServices;

namespace Makaw.QA;

public static class StudioInputProbe
{
    // Only ever called after the UIA test has verified focus on the exact test
    // control. Do not request foreground or intercept input to other windows.
    public static bool SendSave(IntPtr window, int expectedPid) => Send(window, expectedPid, 0x53, ctrl: true);
    public static bool SendTerminalToggle(IntPtr window, int expectedPid) => Send(window, expectedPid, 0xC0, ctrl: true, scan: 0x29);
    public static bool SendTerminalInterrupt(IntPtr window, int expectedPid) => Send(window, expectedPid, 0x43, ctrl: true);
    public static bool SendTerminalClose(IntPtr window, int expectedPid) => Send(window, expectedPid, 0x57, ctrl: true);
    public static bool SendEnter(IntPtr window, int expectedPid) => Send(window, expectedPid, 0x0D, ctrl: false);
    public static bool SendUp(IntPtr window, int expectedPid) => Send(window, expectedPid, 0x26, ctrl: false);

    private static bool Send(IntPtr window, int expectedPid, ushort key, bool ctrl, ushort scan = 0)
    {
        const ushort control = 0x11;
        if (window == IntPtr.Zero || GetForegroundWindow() != window ||
            GetWindowThreadProcessId(window, out int pid) == 0 || pid != expectedPid ||
            Down(control) || Down(0x10) || Down(0x12) || Down(0x5B) || Down(0x5C) || Down(key)) return false;
        var inputs = ctrl ? new[] { Key(control, false), Key(key, false, scan), Key(key, true, scan), Key(control, true) }
                          : new[] { Key(key, false, scan), Key(key, true, scan) };
        return SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Input>()) == (uint)inputs.Length;
    }

    private static bool Down(int key) => (GetAsyncKeyState(key) & 0x8000) != 0;
    private static Input Key(ushort code, bool up, ushort scan = 0) => new()
    {
        Type = 1,
        Data = new() { Keyboard = new() { Vk = scan == 0 ? code : (ushort)0, Scan = scan, Flags = (up ? 2u : 0u) | (scan == 0 ? 0u : 8u) } },
    };

    [StructLayout(LayoutKind.Sequential)] private struct Input { public uint Type; public InputUnion Data; }
    [StructLayout(LayoutKind.Explicit)] private struct InputUnion
    {
        [FieldOffset(0)] public KeyboardInput Keyboard;
        [FieldOffset(0)] public MouseInput LayoutOnly;
    }
    [StructLayout(LayoutKind.Sequential)] private struct KeyboardInput { public ushort Vk, Scan; public uint Flags, Time; public UIntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] private struct MouseInput { public int X, Y; public uint Data, Flags, Time; public UIntPtr Extra; }
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
    [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll", SetLastError = true)] private static extern uint SendInput(uint count, [In] Input[] inputs, int size);
}
