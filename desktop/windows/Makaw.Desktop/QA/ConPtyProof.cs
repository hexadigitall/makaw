using System.ComponentModel;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Platform;

namespace Makaw.Desktop.QA;

// Fixed, local fixtures only. The standard app launch never starts this probe or any shell.
internal sealed class ConPtyProof
{
    private static readonly TimeSpan StepTimeout = TimeSpan.FromSeconds(10);
    private const string CloseFixture = "terminal-close.json";
    private const string ResultFile = "terminal-proof.json";
    private readonly CancellationTokenSource _closing = new();
    private readonly Task _run;

    internal ConPtyProof(string profile) => _run = Task.Run(() => RunAsync(profile, _closing.Token));

    internal async Task StopAsync()
    {
        _closing.Cancel();
        try { await _run; }
        catch (IOException ex) { Debug.WriteLine($"ConPTY QA evidence: {ex.Message}"); }
        catch (UnauthorizedAccessException ex) { Debug.WriteLine($"ConPTY QA evidence: {ex.Message}"); }
        finally { _closing.Dispose(); }
    }

    private static async Task RunAsync(string profile, CancellationToken closing)
    {
        var cwd = Path.Combine(profile, "Terminal fixture \u03A9");
        var scratch = Path.Combine(profile, "terminal-scratch");
        var shell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
        var result = new Dictionary<string, object?>
        {
            ["appPid"] = Environment.ProcessId,
            ["shell"] = shell,
            ["workingDirectory"] = cwd,
            ["passed"] = false,
        };
        try
        {
            Directory.CreateDirectory(cwd);
            Directory.CreateDirectory(scratch);
            try
            {
                await using var unexpected = ConPtySession.Start(shell, Arguments("exit 0"),
                    Path.Combine(cwd, "not present"), scratch, 80, 24);
                throw new InvalidOperationException("Started a shell with a missing working directory.");
            }
            catch (DirectoryNotFoundException) { result["missingWorkingDirectoryRejected"] = true; }

            try
            {
                await using var unexpected = ConPtySession.Start(Path.Combine(cwd, "not-present.exe"),
                    "", cwd, scratch, 80, 24);
                throw new InvalidOperationException("Started a shell with a missing executable.");
            }
            catch (Win32Exception ex) when (ex.NativeErrorCode == 2) { result["missingShellWin32Error"] = ex.NativeErrorCode; }

            await WithShell("normal", NormalScript, async session =>
            {
                result["normalPid"] = session.ProcessId;
                var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(cwd)));
                await Expect(session, "DA1_CWD:" + digest, closing);
                await Expect(session, "DA1_SIZE:80x24", closing);
                result["workingDirectorySha256"] = digest;
                result["initialSize"] = "80x24";
                session.Resize(113, 37);
                await Expect(session, "DA1_SIZE:113x37", closing);
                result["resizedTo"] = "113x37";
                session.SendInput("da1-typed\r");
                await Expect(session, "DA1_READ:da1-typed", closing);
                result["inputReadBack"] = "da1-typed";
                await WaitFor(() => session.HasExited, "normal shell exit", closing);
                result["normalExitCode"] = session.ExitCode;
                if (session.ExitCode != 17) { throw new InvalidOperationException("Did not receive the fixture exit code (17)."); }
            });

            await WithShell("interrupt", InterruptScript, async session =>
            {
                result["interruptPid"] = session.ProcessId;
                await Expect(session, "DA1_SLEEP_READY", closing);
                await Task.Delay(200, closing);
                if (session.HasExited) { throw new InvalidOperationException("The long-running command was not active."); }
                var clock = Stopwatch.StartNew();
                session.SendInput("\u0003");
                await Expect(session, "DA1_SLEEP_FINALLY", closing);
                await WaitFor(() => session.HasExited, "interrupted shell exit", closing);
                if (session.Transcript.Contains("DA1_SLEEP_FINISHED", StringComparison.Ordinal))
                {
                    throw new InvalidOperationException("The command ran to completion instead of being interrupted.");
                }
                result["interruptExitCode"] = session.ExitCode;
                result["interruptMs"] = clock.ElapsedMilliseconds;
            });

            // A detached descendant is not stopped merely by closing the PTY. The job must own it.
            Process? descendant = null;
            var closeClock = new Stopwatch();
            try
            {
                await WithShell("active-close", CloseScript, async session =>
                {
                    await Expect(session, "DA1_ACTIVE_CLOSE_READY", closing);
                    var marker = Regex.Match(session.Transcript, @"DA1_DESCENDANT:(\d+)");
                    if (!marker.Success) { throw new InvalidOperationException("The descendant PID was not received."); }
                    var childPid = int.Parse(marker.Groups[1].Value, System.Globalization.CultureInfo.InvariantCulture);
                    var childReady = Path.Combine(cwd, "descendant-ready.txt");
                    descendant = Process.GetProcessById(childPid);
                    _ = descendant.SafeHandle;
                    await WaitFor(() => File.Exists(childReady) && File.ReadAllText(childReady).Trim() == childPid.ToString(),
                        "detached descendant startup", closing);
                    if (session.HasExited || descendant.HasExited)
                    {
                        throw new InvalidOperationException("Both owned processes must be running at the close checkpoint.");
                    }
                    result["activeShellPid"] = session.ProcessId;
                    result["detachedChildPid"] = childPid;
                    Save(profile, CloseFixture, result);
                    try { await Task.Delay(Timeout.InfiniteTimeSpan, closing); }
                    catch (OperationCanceledException) when (closing.IsCancellationRequested) { }
                    closeClock.Start();
                });
                await descendant!.WaitForExitAsync().WaitAsync(StepTimeout);
                result["activeTreeExited"] = true;
                result["activeTreeCleanupMs"] = closeClock.ElapsedMilliseconds;
            }
            finally { descendant?.Dispose(); }

            result["passed"] = true;
        }
        catch (Exception ex)
        {
            result["error"] = $"{ex.GetType().Name}: {ex.Message}";
        }
        finally { Save(profile, ResultFile, result); }

        async Task WithShell(string name, string script, Func<ConPtySession, Task> test)
        {
            var session = ConPtySession.Start(shell, Arguments(script), cwd, scratch, 80, 24);
            try { await test(session); }
            finally
            {
                try { await session.DisposeAsync(); }
                finally { File.WriteAllText(Path.Combine(profile, $"{name}.vt.txt"), session.Transcript); }
            }
        }
    }

    private static void Save(string profile, string name, Dictionary<string, object?> result)
    {
        var path = Path.Combine(profile, name);
        File.WriteAllText(path + ".tmp", JsonSerializer.Serialize(result, new JsonSerializerOptions { WriteIndented = true }));
        File.Move(path + ".tmp", path, overwrite: true);
    }

    private static string Arguments(string script) => "-NoLogo -NoProfile -NonInteractive -EncodedCommand " +
        Convert.ToBase64String(Encoding.Unicode.GetBytes("""
            $ErrorActionPreference = 'Stop'
            $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
            """ + "\r\n" + script));

    private static Task Expect(ConPtySession session, string marker, CancellationToken cancellation) =>
        WaitFor(() => session.Transcript.Contains(marker, StringComparison.Ordinal), marker, cancellation);

    private static async Task WaitFor(Func<bool> reached, string what, CancellationToken cancellation)
    {
        var clock = Stopwatch.StartNew();
        while (!reached())
        {
            if (clock.Elapsed >= StepTimeout) { throw new TimeoutException($"Timed out waiting for {what}."); }
            await Task.Delay(30, cancellation);
        }
    }

    private const string NormalScript = """
        $sha = [Security.Cryptography.SHA256]::Create()
        [Console]::WriteLine('DA1_CWD:' + [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes((Get-Location).ProviderPath))).Replace('-', ''))
        $sha.Dispose()
        [Console]::WriteLine(('DA1_SIZE:{0}x{1}' -f [Console]::WindowWidth, [Console]::WindowHeight))
        while ([Console]::WindowWidth -ne 113 -or [Console]::WindowHeight -ne 37) { Start-Sleep -Milliseconds 30 }
        [Console]::WriteLine(('DA1_SIZE:{0}x{1}' -f [Console]::WindowWidth, [Console]::WindowHeight))
        $line = [Console]::ReadLine()
        [Console]::WriteLine('DA1_READ:' + $line)
        exit 17
        """;

    private const string InterruptScript = """
        [Console]::TreatControlCAsInput = $false
        try {
            [Console]::WriteLine('DA1_SLEEP_READY')
            Start-Sleep -Seconds 120
            [Console]::WriteLine('DA1_SLEEP_FINISHED')
        } finally {
            [Console]::WriteLine('DA1_SLEEP_FINALLY')
        }
        """;

    private const string CloseScript = """
        $childScript = @'
        [IO.File]::WriteAllText([IO.Path]::Combine([Environment]::CurrentDirectory, 'descendant-ready.txt'), $PID.ToString())
        [Threading.Thread]::Sleep(120000)
        '@
        $start = New-Object Diagnostics.ProcessStartInfo
        $start.FileName = [IO.Path]::Combine($PSHOME, 'powershell.exe')
        $start.Arguments = '-NoLogo -NoProfile -NonInteractive -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.WorkingDirectory = [Environment]::CurrentDirectory
        $child = [Diagnostics.Process]::Start($start)
        [Console]::WriteLine('DA1_DESCENDANT:' + $child.Id)
        [Console]::WriteLine('DA1_ACTIVE_CLOSE_READY')
        [Threading.Thread]::Sleep(120000)
        """;
}
