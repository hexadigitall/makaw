using System.Diagnostics;
using System.Text;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Makaw.Desktop.Platform;

internal sealed record GitFileChange(string Path, string IndexStatus, string WorkTreeStatus)
{
    internal bool IsUntracked => IndexStatus == "?" && WorkTreeStatus == "?";
    internal bool IsStaged => IndexStatus != " " && IndexStatus != "?";
    internal bool HasUnstaged => WorkTreeStatus != " ";

    public string StatusBadge => (IndexStatus, WorkTreeStatus) switch
    {
        ("?", "?") => "U",
        (_, "M") or ("M", _) => "M",
        ("A", _) => "A",
        (_, "D") or ("D", _) => "D",
        ("R", _) => "R",
        _ => "?",
    };

    public string ActionLabel => IsStaged && !HasUnstaged ? "Unstage" : "Stage";

    public SolidColorBrush BadgeBrush => new(StatusBadge switch
    {
        "M" => Color.FromArgb(255, 245, 158, 11),
        "A" or "U" => Color.FromArgb(255, 16, 185, 129),
        "D" => Color.FromArgb(255, 239, 68, 68),
        _ => Color.FromArgb(255, 59, 130, 246),
    });
}

internal sealed record GitLogEntry(string Hash, string Subject, string RelativeTime)
{
    public string DisplayLine => $"{Hash}  {Subject}";
}

internal sealed record GitRepoStatus(
    bool IsRepo,
    string Branch,
    IReadOnlyList<GitFileChange> Changes,
    IReadOnlyList<string> Branches,
    IReadOnlyList<GitLogEntry> RecentCommits);

internal static class StudioGit
{
    internal static async Task<GitRepoStatus> GetStatusAsync(string root, CancellationToken token)
    {
        var probe = await RunGitAsync(root, ["rev-parse", "--abbrev-ref", "HEAD"], token);
        if (probe.ExitCode != 0)
        {
            var isGitWorkTree = await RunGitAsync(root, ["rev-parse", "--is-inside-work-tree"], token);
            if (isGitWorkTree.ExitCode != 0)
            {
                return new GitRepoStatus(false, "", [], [], []);
            }
        }

        var branch = probe.ExitCode == 0 ? probe.Output.Trim() : "main";
        if (string.IsNullOrEmpty(branch)) branch = "HEAD";

        var statusTask = RunGitAsync(root, ["status", "--porcelain=v1"], token);
        var branchesTask = GetBranchesAsync(root, branch, token);
        var logTask = GetLogAsync(root, 20, token);
        await Task.WhenAll(statusTask, branchesTask, logTask);

        var status = statusTask.Result;
        var list = new List<GitFileChange>();
        if (status.ExitCode == 0)
        {
            foreach (var rawLine in status.Output.Split('\n'))
            {
                var line = rawLine.TrimEnd('\r');
                if (line.Length < 4) continue;
                var x = line.Substring(0, 1);
                var y = line.Substring(1, 1);
                var path = line.Substring(3).Trim().Trim('"');
                if (path.Length > 0) list.Add(new GitFileChange(path, x, y));
            }
        }

        return new GitRepoStatus(true, branch, list, branchesTask.Result, logTask.Result);
    }

    private static async Task<IReadOnlyList<string>> GetBranchesAsync(string root, string currentBranch, CancellationToken token)
    {
        var res = await RunGitAsync(root, ["branch", "--format=%(refname:short)"], token);
        var branches = new List<string>();
        if (res.ExitCode == 0)
        {
            foreach (var raw in res.Output.Split('\n'))
            {
                var name = raw.Trim();
                if (name.Length > 0 && !branches.Contains(name, StringComparer.Ordinal))
                {
                    branches.Add(name);
                }
            }
        }
        if (!string.IsNullOrEmpty(currentBranch) && currentBranch != "HEAD" &&
            !branches.Contains(currentBranch, StringComparer.Ordinal))
        {
            branches.Insert(0, currentBranch);
        }
        return branches;
    }

    private static async Task<IReadOnlyList<GitLogEntry>> GetLogAsync(string root, int maxCount, CancellationToken token)
    {
        var res = await RunGitAsync(root, ["log", $"-n{maxCount}", "--pretty=format:%h%x09%s%x09%cr"], token);
        if (res.ExitCode != 0 || string.IsNullOrWhiteSpace(res.Output)) return [];

        var list = new List<GitLogEntry>();
        foreach (var raw in res.Output.Split('\n'))
        {
            var line = raw.TrimEnd('\r');
            if (string.IsNullOrWhiteSpace(line)) continue;
            var parts = line.Split('\t');
            if (parts.Length >= 3)
            {
                list.Add(new GitLogEntry(parts[0], parts[1], parts[2]));
            }
            else if (parts.Length == 2)
            {
                list.Add(new GitLogEntry(parts[0], parts[1], ""));
            }
        }
        return list;
    }

    internal static bool IsValidBranchName(string rawName)
    {
        var name = (rawName ?? "").Trim();
        if (name.Length is 0 or > 80) return false;
        if (name.StartsWith('-') || name.StartsWith('/') || name.EndsWith('/') || name.EndsWith(".lock", StringComparison.OrdinalIgnoreCase))
            return false;
        if (name.Contains("..", StringComparison.Ordinal) || name.Contains("@{", StringComparison.Ordinal) || name.Contains("//", StringComparison.Ordinal))
            return false;
        foreach (var ch in name)
        {
            if (char.IsWhiteSpace(ch) || char.IsControl(ch) || ch is '~' or '^' or ':' or '?' or '*' or '[' or '\\')
                return false;
        }
        return true;
    }

    internal static async Task<string> GetDiffAsync(string root, GitFileChange change, CancellationToken token)
    {
        if (change.IsUntracked)
        {
            return $"Untracked file: {change.Path}\nStage it to include in the next commit.";
        }

        var args = change.IsStaged && !change.HasUnstaged
            ? new[] { "diff", "--cached", "--", change.Path }
            : new[] { "diff", "--", change.Path };
        var res = await RunGitAsync(root, args, token);
        return string.IsNullOrWhiteSpace(res.Output) ? "No textual diff available for this entry." : res.Output;
    }

    internal static async Task<(bool Ok, string Content)> GetHeadContentAsync(string root, string relPath, CancellationToken token)
    {
        if (string.IsNullOrWhiteSpace(root) || string.IsNullOrWhiteSpace(relPath) || Domain.FileExclusionFilter.ShouldExclude(relPath))
            return (false, "");
        var posix = relPath.Replace('\\', '/').TrimStart('/');
        var res = await RunGitAsync(root, ["show", $"HEAD:{posix}"], token);
        return res.ExitCode == 0 ? (true, Domain.StudioText.NormalizeEditor(res.Output)) : (false, "");
    }

    internal static Task<(int ExitCode, string Output)> InitRepoAsync(string root, CancellationToken token) =>
        RunGitAsync(root, ["init"], token);

    internal static Task<(int ExitCode, string Output)> StageAsync(string root, string relPath, CancellationToken token) =>
        RunGitAsync(root, ["add", "--", relPath], token);

    internal static Task<(int ExitCode, string Output)> UnstageAsync(string root, string relPath, CancellationToken token) =>
        RunGitAsync(root, ["restore", "--staged", "--", relPath], token);

    internal static Task<(int ExitCode, string Output)> StageAllAsync(string root, CancellationToken token) =>
        RunGitAsync(root, ["add", "-A"], token);

    internal static Task<(int ExitCode, string Output)> UnstageAllAsync(string root, CancellationToken token) =>
        RunGitAsync(root, ["reset", "HEAD"], token);

    internal static async Task<(int ExitCode, string Output)> SwitchBranchAsync(string root, string branch, CancellationToken token)
    {
        var res = await RunGitAsync(root, ["switch", "--", branch], token);
        if (res.ExitCode == 0) return res;
        return await RunGitAsync(root, ["checkout", branch], token);
    }

    internal static async Task<(int ExitCode, string Output)> CreateBranchAsync(string root, string branch, CancellationToken token)
    {
        if (!IsValidBranchName(branch)) return (-1, "Enter a valid Git branch name without spaces or '..'.");
        var res = await RunGitAsync(root, ["switch", "-c", branch], token);
        if (res.ExitCode == 0) return res;
        return await RunGitAsync(root, ["checkout", "-b", branch], token);
    }

    internal static async Task<(int ExitCode, string Output)> DiscardChangeAsync(string root, GitFileChange change, CancellationToken token)
    {
        if (change.IsUntracked || change.IndexStatus == "A")
        {
            if (change.IndexStatus == "A")
            {
                await RunGitAsync(root, ["reset", "HEAD", "--", change.Path], token);
            }
            var fullRoot = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
            var fullTarget = Path.GetFullPath(Path.Combine(root, change.Path));
            if (!fullTarget.StartsWith(fullRoot, StringComparison.OrdinalIgnoreCase))
            {
                return (-1, "Refused to discard path outside the project folder.");
            }
            if (File.Exists(fullTarget) || Directory.Exists(fullTarget))
            {
                FileOperations.MoveToRecycleBin(fullTarget);
            }
            return (0, $"Moved {change.Path} to Recycle Bin.");
        }

        if (change.IsStaged)
        {
            await RunGitAsync(root, ["restore", "--staged", "--", change.Path], token);
        }
        return await RunGitAsync(root, ["checkout", "--", change.Path], token);
    }

    internal static Task<(int ExitCode, string Output)> CommitAsync(string root, string message, CancellationToken token) =>
        RunGitAsync(root, ["commit", "-m", message], token);

    private static async Task<(int ExitCode, string Output)> RunGitAsync(string workDir, string[] args, CancellationToken token)
    {
        try
        {
            var psi = new ProcessStartInfo("git")
            {
                WorkingDirectory = workDir,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
            };
            foreach (var arg in args) psi.ArgumentList.Add(arg);

            using var proc = Process.Start(psi);
            if (proc is null) return (-1, "Could not launch git.");

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(5));

            var stdOut = proc.StandardOutput.ReadToEndAsync(timeoutCts.Token);
            var stdErr = proc.StandardError.ReadToEndAsync(timeoutCts.Token);
            await proc.WaitForExitAsync(timeoutCts.Token);
            var outText = await stdOut;
            var errText = await stdErr;
            return (proc.ExitCode, string.IsNullOrWhiteSpace(outText) ? errText : outText);
        }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or OperationCanceledException or IOException)
        {
            return (-1, ex.Message);
        }
    }
}
