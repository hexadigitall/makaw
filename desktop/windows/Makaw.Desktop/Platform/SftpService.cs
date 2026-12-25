using System.Diagnostics;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record SftpRemoteEntry(
    string Name,
    string FullPath,
    bool IsDirectory,
    long SizeBytes,
    string Permissions,
    string ModifiedLabel);

internal sealed record SftpDirectoryListing(string ResolvedPath, IReadOnlyList<SftpRemoteEntry> Entries);

internal sealed record SftpRemoteBinding(SshHostEntry Host, string RemotePath, string LocalStagePath);

internal sealed record SftpOpenResult(StudioDocument Document, SftpRemoteBinding Binding);

internal sealed record SftpResult<T>(
    bool Success,
    T? Value,
    string Output,
    string? Error = null,
    bool TimedOut = false)
{
    internal string Summary => Error is not null
        ? Error
        : string.IsNullOrWhiteSpace(Output)
            ? (Success ? "Completed." : "SFTP command failed.")
            : Output.Trim();
}

internal static class SftpService
{
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);
    private static readonly Regex SafeHostFolderChars = new(@"[^A-Za-z0-9._-]+", RegexOptions.Compiled);
    private static readonly Regex LsEntryPattern = new(
        @"^([dlcbps-][rwxstST-]{9})\s+\d+\s+\S+\s+\S+\s+(\d+)\s+([A-Za-z]{3}\s+\d{1,2}\s+(?:\d{2}:\d{2}|\d{4})|\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2})\s+(.+)$",
        RegexOptions.Compiled);
    private static readonly Regex PwdLinePattern = new(
        @"^Remote working directory:\s*(.+)$",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);

    internal static string? FindSftpExecutable()
    {
        var system = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32", "OpenSSH", "sftp.exe");
        if (File.Exists(system)) return system;
        foreach (var candidate in new[]
        {
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Git", "usr", "bin", "sftp.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Git", "usr", "bin", "sftp.exe"),
        })
        {
            if (File.Exists(candidate)) return candidate;
        }
        return TerminalEcosystem.FindExecutable("sftp");
    }

    internal static IReadOnlyList<string> BuildSftpArguments(SshHostEntry host, string batchFilePath)
    {
        var args = new List<string>
        {
            "-b", batchFilePath,
            "-P", host.Port.ToString(CultureInfo.InvariantCulture),
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ServerAliveInterval=15",
        };
        if (!string.IsNullOrWhiteSpace(host.IdentityFile))
        {
            args.Add("-i");
            args.Add(host.IdentityFile);
        }
        args.Add($"{host.User}@{host.Host}");
        return args;
    }

    internal static bool TryNormalizePosixPath(string? raw, out string normalized)
    {
        normalized = ".";
        if (raw is null) return true;
        if (raw.IndexOfAny(['\r', '\n', '\0']) >= 0) return false;
        var s = raw.Trim().Replace('\\', '/');
        if (s.Length == 0 || s == ".")
        {
            normalized = ".";
            return true;
        }

        var isAbsolute = s.StartsWith('/');
        var segments = new List<string>();
        foreach (var part in s.Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (part == ".") continue;
            if (part == "..")
            {
                if (segments.Count > 0)
                {
                    segments.RemoveAt(segments.Count - 1);
                }
                else if (!isAbsolute)
                {
                    return false;
                }
                continue;
            }
            segments.Add(part);
        }

        if (isAbsolute)
        {
            normalized = segments.Count == 0 ? "/" : "/" + string.Join('/', segments);
            return true;
        }

        normalized = segments.Count == 0 ? "." : string.Join('/', segments);
        return true;
    }

    internal static string JoinPosix(string dir, string name)
    {
        var cleanName = name.Trim().Replace('\\', '/');
        if (cleanName.StartsWith('/'))
            return TryNormalizePosixPath(cleanName, out var abs) ? abs : "/";

        var baseDir = TryNormalizePosixPath(dir, out var normDir) ? normDir : ".";
        var combined = baseDir == "." ? cleanName : baseDir == "/" ? "/" + cleanName : baseDir + "/" + cleanName;
        return TryNormalizePosixPath(combined, out var joined) ? joined : baseDir;
    }

    internal static string ParentPosix(string path)
    {
        if (!TryNormalizePosixPath(path, out var norm) || norm is "/" or ".") return "/";
        var idx = norm.LastIndexOf('/');
        if (idx < 0) return ".";
        return idx == 0 ? "/" : norm[..idx];
    }

    internal static string? ValidateEntryName(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) return "Enter a name.";
        var trimmed = name.Trim();
        if (trimmed.Length > 200) return "Name is too long (max 200 characters).";
        if (trimmed.IndexOfAny(['/', '\\', '\r', '\n', '\0']) >= 0) return "Name cannot contain slashes or control characters.";
        if (trimmed is "." or "..") return "Name cannot be '.' or '..'.";
        if (trimmed.StartsWith('-')) return "Name cannot start with '-'.";
        return null;
    }

    internal static string QuoteSftpArg(string value)
    {
        if (value.IndexOfAny(['\r', '\n', '\0']) >= 0)
            throw new ArgumentException("SFTP argument contains control characters.", nameof(value));
        var escaped = value.Replace("\\", "\\\\", StringComparison.Ordinal).Replace("\"", "\\\"", StringComparison.Ordinal);
        return $"\"{escaped}\"";
    }

    internal static SftpDirectoryListing ParseDirectoryListing(string rawOutput, string fallbackDir)
    {
        var resolved = TryNormalizePosixPath(fallbackDir, out var normFallback) ? normFallback : ".";
        var entries = new List<SftpRemoteEntry>();

        foreach (var rawLine in rawOutput.Split('\n'))
        {
            var line = rawLine.TrimEnd('\r').Trim();
            if (line.Length == 0) continue;

            var pwdMatch = PwdLinePattern.Match(line);
            if (pwdMatch.Success)
            {
                if (TryNormalizePosixPath(pwdMatch.Groups[1].Value, out var pwdNorm)) resolved = pwdNorm;
                continue;
            }

            var match = LsEntryPattern.Match(line);
            if (!match.Success) continue;

            var perms = match.Groups[1].Value;
            var sizeStr = match.Groups[2].Value;
            var modified = match.Groups[3].Value.Trim();
            var rawName = match.Groups[4].Value.Trim();

            if (perms[0] == 'l')
            {
                var arrow = rawName.IndexOf(" -> ", StringComparison.Ordinal);
                if (arrow > 0) rawName = rawName[..arrow].TrimEnd();
            }

            if (rawName is "." or ".." or "") continue;
            _ = long.TryParse(sizeStr, NumberStyles.Integer, CultureInfo.InvariantCulture, out var size);
            var isDir = perms[0] == 'd';
            entries.Add(new SftpRemoteEntry(rawName, JoinPosix(resolved, rawName), isDir, size, perms, modified));
        }

        entries.Sort((a, b) =>
        {
            if (a.IsDirectory != b.IsDirectory) return a.IsDirectory ? -1 : 1;
            return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase);
        });

        return new SftpDirectoryListing(resolved, entries);
    }

    internal static string LocalStagePath(string profilePath, SshHostEntry host, string remotePath)
    {
        if (string.IsNullOrWhiteSpace(profilePath))
            throw new InvalidOperationException("Profile path is required for SFTP staging.");
        var cacheRoot = Path.GetFullPath(Path.Combine(profilePath, "sftp-cache"));
        var hostKey = SafeHostFolderChars.Replace($"{host.User}@{host.Host}_{host.Port}", "_").Trim('_');
        if (hostKey.Length == 0) hostKey = "host";

        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(remotePath)))[..12].ToLowerInvariant();
        var fileName = Path.GetFileName(remotePath.Replace('\\', '/'));
        if (string.IsNullOrWhiteSpace(fileName)) fileName = "remote.txt";
        foreach (var ch in Path.GetInvalidFileNameChars()) fileName = fileName.Replace(ch, '_');

        var stage = Path.GetFullPath(Path.Combine(cacheRoot, hostKey, hash, fileName));
        var prefix = cacheRoot.EndsWith(Path.DirectorySeparatorChar) ? cacheRoot : cacheRoot + Path.DirectorySeparatorChar;
        if (!stage.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Resolved SFTP stage path escaped the profile cache.");
        return stage;
    }

    internal static bool TryResolveQaRoot(SshHostEntry host, out string qaRoot)
    {
        qaRoot = "";
        if (string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("MAKAW_DESKTOP_QA_PROFILE"))) return false;
        var root = Environment.GetEnvironmentVariable("MAKAW_SFTP_QA_ROOT");
        if (string.IsNullOrWhiteSpace(root) || !Directory.Exists(root)) return false;
        if (!host.Name.Equals("qa-sftp-loopback", StringComparison.OrdinalIgnoreCase)) return false;
        if (!host.Host.Equals("127.0.0.1", StringComparison.OrdinalIgnoreCase) &&
            !host.Host.Equals("localhost", StringComparison.OrdinalIgnoreCase)) return false;
        qaRoot = Path.GetFullPath(root);
        return true;
    }

    private static string ResolveQaLocalPath(string qaRoot, string remotePath)
    {
        if (!TryNormalizePosixPath(remotePath, out var norm))
            throw new InvalidOperationException("Invalid remote path.");
        var root = Path.GetFullPath(qaRoot);
        if (norm is "." or "/") return root;
        var rel = norm.TrimStart('/').Replace('/', Path.DirectorySeparatorChar);
        var full = Path.GetFullPath(Path.Combine(root, rel));
        var prefix = root.EndsWith(Path.DirectorySeparatorChar) ? root : root + Path.DirectorySeparatorChar;
        if (!full.Equals(root, StringComparison.OrdinalIgnoreCase) && !full.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Remote path escapes QA root.");
        return full;
    }

    private static string ToQaPosixPath(string qaRoot, string localPath)
    {
        var rel = Path.GetRelativePath(qaRoot, localPath);
        if (rel == ".") return "/";
        return "/" + rel.Replace('\\', '/');
    }

    internal static async Task<SftpResult<SftpDirectoryListing>> ListDirectoryAsync(
        SshHostEntry host,
        string remoteDir,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (!TryNormalizePosixPath(remoteDir, out var normDir))
            return new(false, null, "", "Invalid remote path.");

        if (TryResolveQaRoot(normalizedHost, out var qaRoot))
        {
            return ListQaDirectory(qaRoot, normDir);
        }

        var commands = normDir == "."
            ? new[] { "pwd", "ls -la" }
            : new[] { $"cd {QuoteSftpArg(normDir)}", "pwd", "ls -la" };

        var res = await RunBatchAsync(normalizedHost, commands, profilePath, 25000, token);
        if (!res.Success)
            return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);

        var listing = ParseDirectoryListing(res.Output, normDir);
        return new(true, listing, res.Output);
    }

    internal static async Task<SftpResult<SftpOpenResult>> ReadTextFileAsync(
        SshHostEntry host,
        string remotePath,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (!TryNormalizePosixPath(remotePath, out var normPath) || normPath is "." or "/")
            return new(false, null, "", "Choose a remote file to edit.");
        if (FileExclusionFilter.ShouldExclude(normPath))
            return new(false, null, "", "Protected credential or metadata files cannot be opened.");
        if (!StudioText.Supports(normPath))
            return new(false, null, "", "This file type is not supported in the text/code editor.");

        var stagePath = LocalStagePath(profilePath, normalizedHost, normPath);
        Directory.CreateDirectory(Path.GetDirectoryName(stagePath)!);
        var partPath = stagePath + ".part";
        try { if (File.Exists(partPath)) File.Delete(partPath); } catch { }

        try
        {
            if (TryResolveQaRoot(normalizedHost, out var qaRoot))
            {
                var source = ResolveQaLocalPath(qaRoot, normPath);
                if (!File.Exists(source))
                    return new(false, null, "", $"Remote file not found: {normPath}");
                var info = new FileInfo(source);
                if (info.Length > StudioText.ByteLimit)
                    return new(false, null, "", $"Remote file exceeds the {StudioText.ByteLimit / 1024} KiB editor limit.");
                File.Copy(source, partPath, overwrite: true);
            }
            else
            {
                var res = await RunBatchAsync(normalizedHost, [$"get {QuoteSftpArg(normPath)} {QuoteSftpArg(partPath)}"],
                    profilePath, 30000, token);
                if (!res.Success)
                    return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
                if (!File.Exists(partPath))
                    return new(false, null, res.Output, "SFTP did not produce the downloaded file.");
            }

            var stagedInfo = new FileInfo(partPath);
            if (stagedInfo.Length > StudioText.ByteLimit)
                return new(false, null, "", $"Remote file exceeds the {StudioText.ByteLimit / 1024} KiB editor limit.");

            var bytes = await File.ReadAllBytesAsync(partPath, token);
            var text = StudioText.Decode(bytes);
            File.Move(partPath, stagePath, overwrite: true);
            var digest = Convert.ToHexString(SHA256.HashData(bytes));
            var doc = new StudioDocument(stagePath, default, digest, text);
            var binding = new SftpRemoteBinding(normalizedHost, normPath, stagePath);
            return new(true, new SftpOpenResult(doc, binding), $"Opened {normPath}");
        }
        catch (StudioException sx)
        {
            var msg = sx.Reason switch
            {
                StudioFailure.TooLarge => $"Remote file exceeds the {StudioText.ByteLimit / 1024} KiB editor limit.",
                StudioFailure.InvalidText => "This file is not valid UTF-8 text with consistent line endings.",
                StudioFailure.Unsupported => "This file type is not supported in the editor.",
                _ => "Could not decode remote file.",
            };
            return new(false, null, "", msg);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            return new(false, null, "", ex.Message);
        }
        finally
        {
            try { if (File.Exists(partPath)) File.Delete(partPath); } catch { }
        }
    }

    internal static async Task<SftpResult<StudioDocument>> WriteTextFileAsync(
        SftpRemoteBinding binding,
        StudioDocument original,
        string normalizedDraft,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(binding.Host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (FileExclusionFilter.ShouldExclude(binding.RemotePath))
            return new(false, null, "", "Protected files cannot be uploaded.");

        try
        {
            var bytes = original.Text.Encode(normalizedDraft);
            Directory.CreateDirectory(Path.GetDirectoryName(binding.LocalStagePath)!);
            var tmpPath = binding.LocalStagePath + ".tmp";
            await File.WriteAllBytesAsync(tmpPath, bytes, token);
            File.Move(tmpPath, binding.LocalStagePath, overwrite: true);

            if (TryResolveQaRoot(normalizedHost, out var qaRoot))
            {
                var dest = ResolveQaLocalPath(qaRoot, binding.RemotePath);
                Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                var remoteTmp = dest + ".makaw.tmp";
                await File.WriteAllBytesAsync(remoteTmp, bytes, token);
                File.Move(remoteTmp, dest, overwrite: true);
            }
            else
            {
                var res = await RunBatchAsync(normalizedHost,
                    [$"put {QuoteSftpArg(binding.LocalStagePath)} {QuoteSftpArg(binding.RemotePath)}"],
                    profilePath, 30000, token);
                if (!res.Success)
                    return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
            }

            var updated = new StudioDocument(
                binding.LocalStagePath,
                default,
                Convert.ToHexString(SHA256.HashData(bytes)),
                original.Text with { Value = normalizedDraft });
            return new(true, updated, $"Uploaded {binding.RemotePath}");
        }
        catch (StudioException sx)
        {
            return new(false, null, "", $"Could not encode text ({sx.Reason}).");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            return new(false, null, "", ex.Message);
        }
    }

    internal static async Task<SftpResult<string>> DownloadFileAsync(
        SshHostEntry host,
        string remotePath,
        string localDestFolder,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (!TryNormalizePosixPath(remotePath, out var normPath) || normPath is "." or "/")
            return new(false, null, "", "Choose a remote file to download.");
        if (FileExclusionFilter.ShouldExclude(normPath))
            return new(false, null, "", "Protected credential or metadata files cannot be downloaded.");
        if (string.IsNullOrWhiteSpace(localDestFolder) || !Directory.Exists(localDestFolder))
            return new(false, null, "", "Choose an existing destination folder.");

        var fileName = Path.GetFileName(normPath.Replace('\\', '/'));
        foreach (var ch in Path.GetInvalidFileNameChars()) fileName = fileName.Replace(ch, '_');
        if (string.IsNullOrWhiteSpace(fileName)) fileName = "download";
        var destPath = Path.Combine(localDestFolder, fileName);
        var suffix = 1;
        while (File.Exists(destPath))
        {
            destPath = Path.Combine(localDestFolder,
                $"{Path.GetFileNameWithoutExtension(fileName)} ({suffix++}){Path.GetExtension(fileName)}");
        }

        if (TryResolveQaRoot(normalizedHost, out var qaRoot))
        {
            var source = ResolveQaLocalPath(qaRoot, normPath);
            if (!File.Exists(source)) return new(false, null, "", $"Remote file not found: {normPath}");
            File.Copy(source, destPath, overwrite: false);
            return new(true, destPath, $"Downloaded to {destPath}");
        }

        var res = await RunBatchAsync(normalizedHost, [$"get {QuoteSftpArg(normPath)} {QuoteSftpArg(destPath)}"],
            profilePath, 60000, token);
        if (!res.Success)
            return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
        return new(true, destPath, $"Downloaded to {destPath}");
    }

    internal static async Task<SftpResult<string>> UploadFileAsync(
        SshHostEntry host,
        string localSourcePath,
        string remoteDir,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (string.IsNullOrWhiteSpace(localSourcePath) || !File.Exists(localSourcePath))
            return new(false, null, "", "Selected local file does not exist.");
        if (FileExclusionFilter.ShouldExclude(localSourcePath))
            return new(false, null, "", "Protected credential or metadata files cannot be uploaded.");
        if (!TryNormalizePosixPath(remoteDir, out var normDir))
            return new(false, null, "", "Invalid target remote directory.");

        var fileName = Path.GetFileName(localSourcePath);
        if (ValidateEntryName(fileName) is { } nameErr)
            return new(false, null, "", nameErr);
        var remoteDest = JoinPosix(normDir, fileName);

        if (TryResolveQaRoot(normalizedHost, out var qaRoot))
        {
            var dest = ResolveQaLocalPath(qaRoot, remoteDest);
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            File.Copy(localSourcePath, dest, overwrite: true);
            return new(true, remoteDest, $"Uploaded {remoteDest}");
        }

        var res = await RunBatchAsync(normalizedHost, [$"put {QuoteSftpArg(localSourcePath)} {QuoteSftpArg(remoteDest)}"],
            profilePath, 60000, token);
        if (!res.Success)
            return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
        return new(true, remoteDest, $"Uploaded {remoteDest}");
    }

    internal static async Task<SftpResult<string>> CreateDirectoryAsync(
        SshHostEntry host,
        string remoteParent,
        string folderName,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (ValidateEntryName(folderName) is { } nameErr)
            return new(false, null, "", nameErr);
        if (!TryNormalizePosixPath(remoteParent, out var normParent))
            return new(false, null, "", "Invalid remote parent path.");

        var target = JoinPosix(normParent, folderName.Trim());
        if (TryResolveQaRoot(normalizedHost, out var qaRoot))
        {
            var localTarget = ResolveQaLocalPath(qaRoot, target);
            if (Directory.Exists(localTarget) || File.Exists(localTarget))
                return new(false, null, "", $"Remote path already exists: {target}");
            Directory.CreateDirectory(localTarget);
            return new(true, target, $"Created {target}");
        }

        var res = await RunBatchAsync(normalizedHost, [$"mkdir {QuoteSftpArg(target)}"], profilePath, 25000, token);
        if (!res.Success)
            return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
        return new(true, target, $"Created {target}");
    }

    internal static async Task<SftpResult<string>> DeleteEntryAsync(
        SshHostEntry host,
        string remotePath,
        bool isDirectory,
        string profilePath,
        CancellationToken token = default)
    {
        if (TerminalEcosystem.ValidateSshHost(host, out var normalizedHost) is { } err)
            return new(false, null, "", err);
        if (!TryNormalizePosixPath(remotePath, out var normPath) || normPath is "." or "/")
            return new(false, null, "", "Cannot delete root or current directory.");

        if (TryResolveQaRoot(normalizedHost, out var qaRoot))
        {
            var localTarget = ResolveQaLocalPath(qaRoot, normPath);
            if (isDirectory)
            {
                if (!Directory.Exists(localTarget)) return new(false, null, "", $"Remote folder not found: {normPath}");
                if (Directory.EnumerateFileSystemEntries(localTarget).Any())
                    return new(false, null, "", "Remote folder is not empty.");
                Directory.Delete(localTarget, recursive: false);
            }
            else
            {
                if (!File.Exists(localTarget)) return new(false, null, "", $"Remote file not found: {normPath}");
                File.Delete(localTarget);
            }
            return new(true, normPath, $"Deleted {normPath}");
        }

        var cmd = isDirectory ? $"rmdir {QuoteSftpArg(normPath)}" : $"rm {QuoteSftpArg(normPath)}";
        var res = await RunBatchAsync(normalizedHost, [cmd], profilePath, 25000, token);
        if (!res.Success)
            return new(false, null, res.Output, res.Error ?? ExtractSftpError(res.Output), res.TimedOut);
        return new(true, normPath, $"Deleted {normPath}");
    }

    private static SftpResult<SftpDirectoryListing> ListQaDirectory(string qaRoot, string normDir)
    {
        try
        {
            var localDir = ResolveQaLocalPath(qaRoot, normDir);
            if (!Directory.Exists(localDir))
                return new(false, null, "", $"Remote directory not found: {normDir}");
            var resolved = ToQaPosixPath(qaRoot, localDir);
            var entries = new List<SftpRemoteEntry>();
            foreach (var dir in Directory.EnumerateDirectories(localDir))
            {
                var di = new DirectoryInfo(dir);
                entries.Add(new SftpRemoteEntry(
                    di.Name,
                    JoinPosix(resolved, di.Name),
                    true,
                    0,
                    "drwxr-xr-x",
                    di.LastWriteTimeUtc.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)));
            }
            foreach (var file in Directory.EnumerateFiles(localDir))
            {
                var fi = new FileInfo(file);
                entries.Add(new SftpRemoteEntry(
                    fi.Name,
                    JoinPosix(resolved, fi.Name),
                    false,
                    fi.Length,
                    "-rw-r--r--",
                    fi.LastWriteTimeUtc.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)));
            }
            entries.Sort((a, b) =>
            {
                if (a.IsDirectory != b.IsDirectory) return a.IsDirectory ? -1 : 1;
                return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase);
            });
            return new(true, new SftpDirectoryListing(resolved, entries), $"Remote working directory: {resolved}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            return new(false, null, "", ex.Message);
        }
    }

    private static async Task<SftpResult<string>> RunBatchAsync(
        SshHostEntry host,
        IReadOnlyList<string> batchCommands,
        string profilePath,
        int timeoutMs,
        CancellationToken token)
    {
        var sftp = FindSftpExecutable();
        if (sftp is null)
            return new(false, null, "", "OpenSSH SFTP client (sftp.exe) was not found. Install the Windows OpenSSH Client optional feature.");

        var tmpDir = string.IsNullOrWhiteSpace(profilePath)
            ? Path.Combine(Path.GetTempPath(), "MakawSftpTmp")
            : Path.Combine(profilePath, "sftp-cache", "tmp");
        Directory.CreateDirectory(tmpDir);
        var batchPath = Path.Combine(tmpDir, $"batch-{Guid.NewGuid():N}.sftp");

        try
        {
            await File.WriteAllTextAsync(batchPath, string.Join("\n", batchCommands) + "\n", Utf8NoBom, token);
            var startInfo = new ProcessStartInfo
            {
                FileName = sftp,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = tmpDir,
            };
            foreach (var arg in BuildSftpArguments(host, batchPath))
                startInfo.ArgumentList.Add(arg);

            startInfo.Environment["SSH_ASKPASS_REQUIRE"] = "never";
            startInfo.Environment["DISPLAY"] = "";
            startInfo.Environment["NO_COLOR"] = "1";

            using var process = Process.Start(startInfo);
            if (process is null)
                return new(false, null, "", "Could not start sftp.exe.");

            var outTask = process.StandardOutput.ReadToEndAsync();
            var errTask = process.StandardError.ReadToEndAsync();
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromMilliseconds(Math.Clamp(timeoutMs, 2000, 120000)));
            try
            {
                await process.WaitForExitAsync(timeout.Token);
            }
            catch (OperationCanceledException) when (!token.IsCancellationRequested)
            {
                try { process.Kill(entireProcessTree: true); } catch { }
                var partial = SafeRead(outTask) + "\n" + SafeRead(errTask);
                return new(false, null, Truncate(partial), $"sftp timed out after {timeoutMs / 1000}s.", TimedOut: true);
            }

            var combined = (SafeRead(outTask) + "\n" + SafeRead(errTask)).Trim();
            combined = Truncate(combined);
            return new(process.ExitCode == 0, combined, combined,
                process.ExitCode == 0 ? null : ExtractSftpError(combined));
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex) when (ex is System.ComponentModel.Win32Exception or IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            return new(false, null, "", ex.Message);
        }
        finally
        {
            try { if (File.Exists(batchPath)) File.Delete(batchPath); } catch { }
        }
    }

    private static string SafeRead(Task<string> task)
    {
        try { return task.IsCompletedSuccessfully ? task.Result : task.Wait(1500) ? task.Result : ""; }
        catch { return ""; }
    }

    private static string Truncate(string text)
    {
        if (text.Length <= 12000) return text;
        return text[..12000] + "\n... (output truncated)";
    }

    private static string ExtractSftpError(string output)
    {
        if (string.IsNullOrWhiteSpace(output)) return "SFTP command failed.";
        var lines = output.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        for (var i = lines.Length - 1; i >= 0; i--)
        {
            var line = lines[i];
            if (!line.StartsWith("sftp>", StringComparison.OrdinalIgnoreCase) &&
                !line.StartsWith("Connected to ", StringComparison.OrdinalIgnoreCase))
            {
                return line;
            }
        }
        return lines.LastOrDefault() ?? "SFTP command failed.";
    }
}
