using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal readonly record struct TerminalViewport(short Columns, short Rows)
{
    internal static TerminalViewport Default => new(80, 10);

    internal static TerminalViewport FromDips(double width, double height) =>
        new((short)Math.Clamp((width - 32) / 8, 24, 240), (short)Math.Clamp((height - 12) / 18, 4, 80));
}

internal readonly record struct TerminalRead(string? ChangedText, int? ExitCode, bool StreamClosed, TerminalView? View);

internal enum TerminalShellKind { PowerShell, Cmd, GitBash }

// Full-trust Windows user shell, not a filesystem sandbox. All methods that
// call ConPTY are dispatched off the XAML thread; only one reader is scheduled.
internal sealed class PowerShellTerminal : IAsyncDisposable
{
    private const string Arguments = "-NoLogo -NoProfile -NoExit -Command \"Remove-Module -Name PSReadLine -ErrorAction SilentlyContinue; [Console]::TreatControlCAsInput = $false; [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)\"";
    private const string CmdArguments = "/Q /K \"chcp 65001 >nul\"";
    private const string GitBashArguments = "--login -i";
    private readonly ConPtySession _pty;
    private readonly TerminalScreen _screen;
    private readonly TerminalTranscript _transcript = new();
    private readonly string? _displayName;
    private TerminalView? _view;
    private TerminalViewport _size;
    private long _cursor;
    private long _rawCursor;

    private PowerShellTerminal(StudioProject project, ConPtySession pty, TerminalViewport size, TerminalShellKind shell, string? displayName = null) =>
        (Project, _pty, _size, Shell, _screen, _displayName) = (project, pty, size, shell, new TerminalScreen(size.Columns, size.Rows), displayName);

    internal StudioProject Project { get; }
    internal TerminalShellKind Shell { get; }
    internal bool IsCustomShell => _displayName is not null;
    internal string ShellDisplayName => _displayName ?? Shell switch
    {
        TerminalShellKind.Cmd => "CMD",
        TerminalShellKind.GitBash => "Git Bash",
        _ => "PowerShell",
    };

    internal static string ShellPath => Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");

    internal static (string ExePath, string Arguments)? ResolveShell(TerminalShellKind kind)
    {
        switch (kind)
        {
            case TerminalShellKind.PowerShell:
                return (ShellPath, Arguments);
            case TerminalShellKind.Cmd:
                var cmd = Path.Combine(Environment.SystemDirectory, "cmd.exe");
                return File.Exists(cmd) ? (cmd, CmdArguments) : null;
            case TerminalShellKind.GitBash:
                var candidates = new[]
                {
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Git", "bin", "bash.exe"),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Git", "bin", "bash.exe"),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Git", "bin", "bash.exe"),
                };
                var found = candidates.FirstOrDefault(File.Exists);
                return found is not null ? (found, GitBashArguments) : null;
            default:
                return null;
        }
    }

    internal static PowerShellTerminal Start(
        StudioProject project,
        string scratch,
        TerminalViewport size,
        CancellationToken token,
        TerminalShellKind shell = TerminalShellKind.PowerShell)
    {
        token.ThrowIfCancellationRequested();
        var resolved = ResolveShell(shell)
            ?? throw new FileNotFoundException($"{shell} executable is not available on this Windows system.");
        return ProjectDisk.WithProjectRoot(project, root =>
        {
            Directory.CreateDirectory(scratch);
            token.ThrowIfCancellationRequested();
            return new PowerShellTerminal(project, ConPtySession.Start(resolved.ExePath, resolved.Arguments, root, scratch, size.Columns, size.Rows), size, shell);
        });
    }

    internal static PowerShellTerminal StartCustom(
        StudioProject project,
        string scratch,
        TerminalViewport size,
        CancellationToken token,
        string executable,
        string arguments,
        string displayName)
    {
        token.ThrowIfCancellationRequested();
        if (!Path.IsPathFullyQualified(executable)) throw new ArgumentException("An absolute shell path is required.", nameof(executable));
        if (!File.Exists(executable)) throw new FileNotFoundException($"{displayName} executable is not available on this Windows system.", executable);
        return ProjectDisk.WithProjectRoot(project, root =>
        {
            Directory.CreateDirectory(scratch);
            token.ThrowIfCancellationRequested();
            return new PowerShellTerminal(project, ConPtySession.Start(executable, arguments, root, scratch, size.Columns, size.Rows), size, TerminalShellKind.PowerShell, displayName);
        });
    }

    internal TerminalRead Read(TerminalViewport? viewport)
    {
        var view = ReadView();
        var exit = _pty.HasExited ? _pty.ExitCode : (int?)null;
        if (exit is null && viewport is { } size && size != _size)
        {
            _pty.Resize(size.Columns, size.Rows);
            _size = size;
        }
        return new TerminalRead(view?.Text, exit, _pty.OutputClosed, view);
    }

    internal string ReadRaw()
    {
        var raw = _pty.ReadOutput(ref _rawCursor, out var skipped);
        if (raw.Length == 0 && !skipped) return "";
        // If the bounded raw tail skipped older output, reset the emulator before replaying the tail.
        return skipped ? "\u001bc" + raw : raw;
    }

    internal void ResizeTo(TerminalViewport viewport)
    {
        if (viewport == _size || viewport.Columns < 2 || viewport.Rows < 1) return;
        _pty.Resize(viewport.Columns, viewport.Rows);
        _size = viewport;
    }

    internal void SendInputText(string text)
    {
        if (text.Length == 0) return;
        try { _pty.SendInput(text); }
        catch (ObjectDisposedException) { }
    }

    internal void ResetRawStream() => _rawCursor = 0;

    internal TerminalView? ReadView()
    {
        lock (_screen)
        {
            var raw = _pty.ReadOutput(ref _cursor, out var skipped);
            if (raw.Length == 0 && !skipped) return null;
            _transcript.Append(raw, skipped);
            _screen.Append(raw, skipped);
            _view = _screen.Snapshot();
            return _view;
        }
    }

    internal string TranscriptText
    {
        get { lock (_screen) return _transcript.Text; }
    }

    internal TerminalView CurrentView
    {
        get { lock (_screen) return _view ?? _screen.Snapshot(); }
    }

    internal TerminalView Clear()
    {
        lock (_screen)
        {
            _transcript.Clear();
            _screen.Clear();
            _view = _screen.Snapshot();
            return _view.Value;
        }
    }

    internal string? ReadTranscript(bool snapshotEvenIfUnchanged = false) =>
        ReadView()?.Text ?? (snapshotEvenIfUnchanged ? CurrentView.Text : null);

    internal void SendLine(string command)
    {
        if (!TerminalTranscript.IsCommand(command)) throw new ArgumentException("Enter one plain-text command.", nameof(command));
        _pty.SendInput(command + "\r");
    }

    internal void Interrupt() => _pty.SendInput("\u0003");

    public ValueTask DisposeAsync() => _pty.DisposeAsync();
}
