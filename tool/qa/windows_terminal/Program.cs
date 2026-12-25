using Makaw.Desktop.Domain;
using Makaw.Desktop.Platform;

if (args.Length != 1) throw new ArgumentException("Pass a new fixture directory under D:\\Makaw-QA.");
var run = Path.GetFullPath(args[0]);
if (!run.StartsWith(@"D:\Makaw-QA\", StringComparison.OrdinalIgnoreCase) || Directory.Exists(run))
    throw new ArgumentException("Pass a new fixture directory under D:\\Makaw-QA.");
Directory.CreateDirectory(run);
var pass = 0;
var fail = 0;

Test("Split VT controls, literal Unicode and CRLF produce readable plain text", () =>
{
    var t = new TerminalTranscript();
    t.Append("ready\u001b[3", false);
    t.Append("2m Ω\r", false);
    t.Append("\ntext\rnext\u001b[?25h😀", false);
    Equal("ready Ω\ntext\nnext😀", t.Text);
});
Test("OSC clipboard/title/links and DCS payloads stay out of the transcript", () =>
{
    var t = new TerminalTranscript();
    t.Append("before\u001b]52;c;first\u001b", false);
    t.Append("\\\u001b]0;title\a\u009d8;;https://invalid.example\u009clabel\u009d8;;\u009c", false);
    t.Append("\u001bPthird\u001b\\\u009ffourth\u009cafter", false);
    Equal("beforelabelafter", t.Text);
});
Test("Split surrogate remains intact; malformed input is omitted", () =>
{
    var t = new TerminalTranscript();
    t.Append("a\uD83D", false);
    Equal("a", t.Text);
    t.Append("\uDE00\uD83Dx\uDE00\r\u001b[0m\nb", false);
    Equal("a😀x\nb", t.Text);
});
Test("Output cap preserves Unicode tail and declares omitted output", () =>
{
    var t = new TerminalTranscript();
    t.Append("😀" + new string('a', TerminalTranscript.Capacity - 1), false);
    Equal("[Earlier output omitted]\n" + new string('a', TerminalTranscript.Capacity - 1), t.Text);
    t.Append("\nsurvivor", false);
    if (!t.Text.EndsWith("\nsurvivor", StringComparison.Ordinal) || t.Text.Length > TerminalTranscript.Capacity + "[Earlier output omitted]\n".Length)
        throw new InvalidOperationException("Expected the newest bounded tail.");
});
Test("Raw overflow reports truncation and never reuses pre-overrun text", () =>
{
    var t = new TerminalTranscript();
    t.Append("old\u001b]52;pending", false);
    t.Append("unknown", true);
    t.Append("partial\r\nfirst\u001b[0m\r\nlast", false);
    Equal("[Earlier output omitted]\nfirst\nlast", t.Text);
});
Test("Shell accepts one bounded Unicode line and rejects blank or control input", () =>
{
    foreach (var value in new[] { "Get-Location", "Write-Output 'Ω 😀'", new string('a', TerminalTranscript.CommandLimit) })
        Equal(true, TerminalTranscript.IsCommand(value));
    foreach (var value in new[] { "", "  ", "echo a\rexit", "echo a\nexit", "abc\u0003", "a\uD800", "a\uDC00", new string('a', TerminalTranscript.CommandLimit + 1) })
        Equal(false, TerminalTranscript.IsCommand(value));
});
Test("Viewport has explicit bounded rows and columns and reacts on both axes", () =>
{
    Equal(new TerminalViewport(24, 4), TerminalViewport.FromDips(1, 1));
    Equal(new TerminalViewport(80, 10), TerminalViewport.FromDips(672, 192));
    Equal(new TerminalViewport(240, 80), TerminalViewport.FromDips(6000, 6000));
});
Test("Validated project is held through the operation; same-path replacement never runs it", () =>
{
    var path = Path.Combine(run, "Project Élan — Ω");
    var parked = Path.Combine(run, "Original");
    Directory.CreateDirectory(path);
    var project = ProjectDisk.OpenProject(path, default).Project;
    Equal(path, ProjectDisk.WithProjectRoot(project, root =>
    {
        Reject<Exception>(() => Directory.Move(root, parked), ex => ex is IOException or UnauthorizedAccessException);
        return root;
    }));
    Directory.Move(path, parked);
    Directory.CreateDirectory(path);
    var reached = false;
    Reject<StudioException>(() => ProjectDisk.WithProjectRoot(project, _ => reached = true),
        ex => ex.Reason == StudioFailure.Changed);
    Equal(false, reached);
});
Test("Cancelled or stale project launch leaves scratch uncreated", () =>
{
    var path = Path.Combine(run, "Project to revoke");
    var scratch = Path.Combine(run, "scratch");
    Directory.CreateDirectory(path);
    var project = ProjectDisk.OpenProject(path, default).Project;
    Reject<OperationCanceledException>(() => PowerShellTerminal.Start(project, scratch, TerminalViewport.Default, new CancellationToken(true)));
    Directory.Move(path, Path.Combine(run, "Parked"));
    Reject<IOException>(() => PowerShellTerminal.Start(project, scratch, TerminalViewport.Default, default),
        ex => ex is DirectoryNotFoundException or FileNotFoundException);
    Equal(false, Directory.Exists(scratch));
    Equal(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"), PowerShellTerminal.ShellPath);
});

Console.WriteLine($"{pass}/{pass + fail} host checks passed.");
return fail == 0 ? 0 : 1;

void Test(string name, Action test)
{
    try { test(); pass++; Console.WriteLine($"PASS {name}"); }
    catch (Exception ex) { fail++; Console.Error.WriteLine($"FAIL {name}: {ex}"); }
}

static void Equal<T>(T expected, T actual)
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
        throw new InvalidOperationException($"Expected {expected}; observed {actual}.");
}

static void Reject<T>(Action work, Func<T, bool>? when = null) where T : Exception
{
    try { work(); }
    catch (T ex) when (when?.Invoke(ex) ?? true) { return; }
    throw new InvalidOperationException($"Expected {typeof(T).Name}.");
}