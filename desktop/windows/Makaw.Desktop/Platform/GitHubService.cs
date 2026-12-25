using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Makaw.Desktop.Platform;

internal sealed record GitRemoteInfo(string Name, string Url);
internal sealed record GitHubAuthStatus(bool GhInstalled, bool Authenticated, string Account, string Detail);
internal sealed record GitCommandResult(int ExitCode, string Output, bool TimedOut = false, string? Error = null)
{
    internal bool Success => ExitCode == 0 && !TimedOut && Error is null;
    internal string Summary => Error is not null ? Error : string.IsNullOrWhiteSpace(Output) ? (Success ? "Completed." : $"Exited with code {ExitCode}.") : Output.Trim();
}

internal sealed record GitHubRepoInfo(
    bool IsRepo,
    string Root,
    string Branch,
    string Upstream,
    int Ahead,
    int Behind,
    int ChangedFiles,
    IReadOnlyList<GitRemoteInfo> Remotes,
    string RemoteUrl,
    string OwnerRepo,
    string WebUrl,
    string Description,
    bool? IsPrivate,
    string Error);

internal static class GitHubService
{
    private static readonly Regex OwnerRepoSegment = new("^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$", RegexOptions.Compiled);
    private static readonly Regex AccountPattern = new(@"Logged in to\s+\S+\s+(?:account|as)\s+(\S+)", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    internal static string? FindGit() => TerminalEcosystem.FindExecutable("git");
    internal static string? FindGh() => TerminalEcosystem.FindExecutable("gh");

    internal static async Task<GitCommandResult> RunAsync(string executable, IReadOnlyList<string> arguments, string? workingDirectory,
        int timeoutMs = 30000, CancellationToken token = default, IReadOnlyDictionary<string, string>? environment = null)
    {
        try
        {
            var startInfo = new ProcessStartInfo
            {
                FileName = executable,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = !string.IsNullOrWhiteSpace(workingDirectory) && Directory.Exists(workingDirectory)
                    ? workingDirectory : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            };
            foreach (var argument in arguments) startInfo.ArgumentList.Add(argument);
            startInfo.Environment["GIT_TERMINAL_PROMPT"] = "0";
            startInfo.Environment["GH_PROMPT_DISABLED"] = "1";
            startInfo.Environment["NO_COLOR"] = "1";
            if (environment is not null)
                foreach (var pair in environment) startInfo.Environment[pair.Key] = pair.Value;

            using var process = Process.Start(startInfo);
            if (process is null) return new GitCommandResult(-1, "", Error: $"Could not start {Path.GetFileName(executable)}.");
            var outputTask = process.StandardOutput.ReadToEndAsync();
            var errorTask = process.StandardError.ReadToEndAsync();
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromMilliseconds(Math.Clamp(timeoutMs, 1000, 600000)));
            try
            {
                await process.WaitForExitAsync(timeout.Token);
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                try { process.Kill(entireProcessTree: true); } catch { }
                var partial = SafeResult(outputTask) + SafeResult(errorTask);
                return new GitCommandResult(-1, partial.Trim(), TimedOut: true, Error: $"{Path.GetFileName(executable)} timed out after {timeoutMs / 1000}s.");
            }
            var output = (SafeResult(outputTask) + SafeResult(errorTask)).Trim();
            if (output.Length > 12000) output = output[..12000] + "\n... (output truncated)";
            return new GitCommandResult(process.ExitCode, output);
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or InvalidOperationException or IOException or UnauthorizedAccessException)
        {
            return new GitCommandResult(-1, "", Error: $"{Path.GetFileName(executable)} could not run: {ex.Message}");
        }
    }

    private static string SafeResult(Task<string> task)
    {
        try { return task.IsCompletedSuccessfully ? task.Result : task.Wait(1500) ? task.Result : ""; }
        catch { return ""; }
    }

    internal static async Task<GitHubAuthStatus> GetAuthStatusAsync(CancellationToken token = default)
    {
        var gh = FindGh();
        if (gh is null) return new GitHubAuthStatus(false, false, "", "GitHub CLI (gh) is not installed on PATH.");
        var result = await RunAsync(gh, ["auth", "status"], null, 10000, token);
        var text = result.Output;
        var account = AccountPattern.Match(text) is { Success: true } match ? match.Groups[1].Value : "";
        var authenticated = result.ExitCode == 0;
        var firstLine = text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).FirstOrDefault() ?? "";
        var detail = authenticated
            ? (account.Length > 0 ? $"Signed in as {account}." : firstLine)
            : $"Not signed in. Run 'gh auth login' in Anvil Shell. {firstLine}".Trim();
        return new GitHubAuthStatus(true, authenticated, account, detail);
    }

    internal static async Task<IReadOnlyList<GitRemoteInfo>> GetRemotesAsync(string root, CancellationToken token = default)
    {
        var git = FindGit();
        if (git is null || !Directory.Exists(root)) return [];
        var result = await RunAsync(git, ["remote", "-v"], root, 10000, token);
        if (!result.Success) return [];
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var list = new List<GitRemoteInfo>();
        foreach (var rawLine in result.Output.Split('\n'))
        {
            var line = rawLine.Trim();
            if (line.Length == 0) continue;
            var parts = line.Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length < 3 || parts[2] != "(fetch)") continue;
            if (seen.Add(parts[0])) list.Add(new GitRemoteInfo(parts[0], parts[1]));
        }
        return list;
    }

    internal static string? ParseOwnerRepo(string? url)
    {
        if (string.IsNullOrWhiteSpace(url)) return null;
        var text = url.Trim();
        if (text.StartsWith("git@github.com:", StringComparison.OrdinalIgnoreCase))
            return NormalizeOwnerRepo(text["git@github.com:".Length..]);
        if (Uri.TryCreate(text, UriKind.Absolute, out var uri))
        {
            if (!string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(uri.Host, "www.github.com", StringComparison.OrdinalIgnoreCase)) return null;
            return NormalizeOwnerRepo(uri.AbsolutePath);
        }
        return null;
    }

    private static string? NormalizeOwnerRepo(string path)
    {
        var trimmed = path.Trim().Trim('/');
        if (trimmed.EndsWith(".git", StringComparison.OrdinalIgnoreCase)) trimmed = trimmed[..^4];
        var segments = trimmed.Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (segments.Length != 2) return null;
        if (!OwnerRepoSegment.IsMatch(segments[0]) || !OwnerRepoSegment.IsMatch(segments[1])) return null;
        return segments[0] + "/" + segments[1];
    }

    internal static string? ValidateCloneSpec(string? input)
    {
        if (string.IsNullOrWhiteSpace(input)) return null;
        var text = input.Trim();
        if (text.StartsWith('-') || text.Any(char.IsControl) || text.Contains(' ') || text.Contains('"')) return null;
        if (text.Contains("://", StringComparison.Ordinal) || text.StartsWith("git@", StringComparison.OrdinalIgnoreCase))
            return ParseOwnerRepo(text);
        return NormalizeOwnerRepo(text);
    }

    internal static string CloneFolderName(string ownerRepo)
    {
        var name = ownerRepo.Split('/').LastOrDefault() ?? "repository";
        foreach (var ch in Path.GetInvalidFileNameChars()) name = name.Replace(ch, '_');
        name = name.Trim().TrimEnd('.');
        if (name.Length == 0 || name is "." or "..") name = "repository";
        return name.Length > 80 ? name[..80] : name;
    }

    internal static async Task<GitHubRepoInfo> GetRepoInfoAsync(string? root, CancellationToken token = default)
    {
        if (string.IsNullOrWhiteSpace(root) || !Directory.Exists(root))
            return EmptyRepoInfo(root ?? "", "Open an Anvil project folder to inspect its Git repository and GitHub remote.");
        var git = FindGit();
        if (git is null)
            return EmptyRepoInfo(root, "Git is not installed on PATH. Install Git for Windows to use source control.");

        var probe = await RunAsync(git, ["rev-parse", "--is-inside-work-tree"], root, 8000, token);
        if (!probe.Success || !probe.Output.Trim().Equals("true", StringComparison.OrdinalIgnoreCase))
            return EmptyRepoInfo(root, "Not a Git repository. Initialize one from Source Control or open a Git project.");

        var statusTask = RunAsync(git, ["status", "--porcelain=v1", "-b"], root, 10000, token);
        var remotesTask = GetRemotesAsync(root, token);
        await Task.WhenAll(statusTask, remotesTask);
        var status = statusTask.Result;
        var branch = "HEAD";
        var upstream = "";
        var ahead = 0;
        var behind = 0;
        var changed = 0;
        if (status.Success)
        {
            var lines = status.Output.Split('\n');
            var header = lines.FirstOrDefault()?.TrimEnd('\r') ?? "";
            if (header.StartsWith("## ", StringComparison.Ordinal))
            {
                var headerText = header[3..];
                var tracking = headerText.Split("...", 2);
                var left = tracking[0].Trim();
                if (left.StartsWith("No commits yet on ", StringComparison.OrdinalIgnoreCase)) left = left["No commits yet on ".Length..].Trim();
                if (left.Length > 0) branch = left;
                if (tracking.Length == 2)
                {
                    var right = tracking[1];
                    var bracket = right.IndexOf('[');
                    upstream = (bracket >= 0 ? right[..bracket] : right).Trim();
                    if (bracket >= 0 && right.EndsWith(']'))
                    {
                        var detail = right[(bracket + 1)..^1];
                        var aheadMatch = Regex.Match(detail, @"ahead (\d+)");
                        var behindMatch = Regex.Match(detail, @"behind (\d+)");
                        if (aheadMatch.Success) ahead = int.Parse(aheadMatch.Groups[1].Value);
                        if (behindMatch.Success) behind = int.Parse(behindMatch.Groups[1].Value);
                    }
                }
            }
            for (var i = 1; i < lines.Length; i++)
            {
                if (lines[i].Trim().Length > 0) changed++;
            }
        }

        var remotes = remotesTask.Result;
        var remote = remotes.FirstOrDefault(r => r.Name.Equals("origin", StringComparison.OrdinalIgnoreCase)) ?? remotes.FirstOrDefault();
        var remoteUrl = remote?.Url ?? "";
        var ownerRepo = ParseOwnerRepo(remoteUrl) ?? "";
        var webUrl = ownerRepo.Length > 0 ? $"https://github.com/{ownerRepo}" : "";
        var description = "";
        bool? isPrivate = null;
        if (ownerRepo.Length > 0 && FindGh() is { } gh)
        {
            var ghResult = await RunAsync(gh, ["repo", "view", ownerRepo, "--json", "nameWithOwner,url,description,isPrivate"], root, 5000, token);
            if (ghResult.Success)
            {
                try
                {
                    using var document = JsonDocument.Parse(ghResult.Output);
                    var json = document.RootElement;
                    if (json.TryGetProperty("url", out var urlValue) && urlValue.GetString() is { Length: > 0 } parsedUrl) webUrl = parsedUrl;
                    if (json.TryGetProperty("description", out var descriptionValue) && descriptionValue.ValueKind == JsonValueKind.String) description = descriptionValue.GetString() ?? "";
                    if (json.TryGetProperty("isPrivate", out var privateValue) && privateValue.ValueKind is JsonValueKind.True or JsonValueKind.False) isPrivate = privateValue.GetBoolean();
                }
                catch (JsonException) { }
            }
        }

        return new GitHubRepoInfo(true, root, branch, upstream, ahead, behind, changed, remotes, remoteUrl, ownerRepo, webUrl, description, isPrivate, "");
    }

    private static GitHubRepoInfo EmptyRepoInfo(string root, string error) =>
        new(false, root, "", "", 0, 0, 0, [], "", "", "", "", null, error);

    internal static Task<GitCommandResult> FetchAsync(string root, CancellationToken token = default)
    {
        var git = FindGit();
        return git is null ? Task.FromResult(new GitCommandResult(-1, "", Error: "Git is not installed on PATH."))
            : RunAsync(git, ["fetch", "--prune"], root, 90000, token);
    }

    internal static Task<GitCommandResult> PullAsync(string root, CancellationToken token = default)
    {
        var git = FindGit();
        return git is null ? Task.FromResult(new GitCommandResult(-1, "", Error: "Git is not installed on PATH."))
            : RunAsync(git, ["pull", "--ff-only"], root, 120000, token);
    }

    internal static Task<GitCommandResult> PushAsync(string root, CancellationToken token = default)
    {
        var git = FindGit();
        return git is null ? Task.FromResult(new GitCommandResult(-1, "", Error: "Git is not installed on PATH."))
            : RunAsync(git, ["push"], root, 120000, token);
    }

    internal static async Task<GitCommandResult> CloneAsync(string parentFolder, string spec, CancellationToken token = default)
    {
        var normalized = ValidateCloneSpec(spec);
        if (normalized is null) return new GitCommandResult(-1, "", Error: "Enter owner/repo or a GitHub repository URL.");
        if (!Directory.Exists(parentFolder)) return new GitCommandResult(-1, "", Error: "Choose an existing destination folder.");
        var target = Path.Combine(parentFolder, CloneFolderName(normalized));
        try
        {
            if (Directory.Exists(target) && Directory.EnumerateFileSystemEntries(target).Any())
                return new GitCommandResult(-1, "", Error: $"Destination already exists and is not empty: {target}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            return new GitCommandResult(-1, "", Error: $"Could not inspect destination: {ex.Message}");
        }
        var gh = FindGh();
        if (gh is not null)
            return await RunAsync(gh, ["repo", "clone", normalized, target], parentFolder, 240000, token);
        var git = FindGit();
        if (git is null) return new GitCommandResult(-1, "", Error: "Neither gh nor git is installed on PATH.");
        return await RunAsync(git, ["clone", $"https://github.com/{normalized}.git", target], parentFolder, 240000, token);
    }
}
