using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record TerminalToolInfo(string Id, string Name, string Command, string Category, bool Installed, string Version, string Location);
internal sealed record ToolchainReport(IReadOnlyList<TerminalToolInfo> Tools, string Summary);

internal sealed class RunbookEntry
{
    public string Name { get; set; } = "";
    public string Description { get; set; } = "";
    public List<string> Steps { get; set; } = [];
}

internal sealed class RunbookDocument
{
    public List<RunbookEntry> Runbooks { get; set; } = [];
}

internal sealed class ModelRegistryEntry
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string DisplayName { get; set; } = "";
    public string SourcePath { get; set; } = "";
    public string ManagedPath { get; set; } = "";
    public long SizeBytes { get; set; }
    public string Sha256 { get; set; } = "";
    public string ImportedUtc { get; set; } = "";
    public string VerifiedUtc { get; set; } = "";
}

internal sealed class ModelRegistryDocument
{
    public List<ModelRegistryEntry> Models { get; set; } = [];
}

internal sealed class SshHostEntry
{
    public string Name { get; set; } = "";
    public string Host { get; set; } = "";
    public string User { get; set; } = "";
    public int Port { get; set; } = 22;
    public string IdentityFile { get; set; } = "";
}

internal sealed class SshHostDocument
{
    public List<SshHostEntry> Hosts { get; set; } = [];
}

internal sealed class TerminalSessionRecord
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public string Shell { get; set; } = "PowerShell";
    public string ShellKind { get; set; } = "PowerShell";
    public string ProjectRoot { get; set; } = "";
    public string StartedUtc { get; set; } = "";
    public string ClosedUtc { get; set; } = "";
    public string Status { get; set; } = "running";
    public int? ExitCode { get; set; }
}

internal sealed class TerminalSessionDocument
{
    public List<TerminalSessionRecord> Sessions { get; set; } = [];
}

internal sealed record AiDoctorResult(
    string Provider,
    string DisplayName,
    string LaunchCommand,
    bool CliInstalled,
    string CliPath,
    string CliVersion,
    bool KeyStored,
    bool EnvKeyPresent,
    string Status);

internal static class DpapiProtector
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("Makaw.Desktop.TerminalAI.v1");
    private const int UiForbidden = 0x1;

    internal static string Protect(string plain)
    {
        var bytes = Encoding.UTF8.GetBytes(plain);
        var inPtr = Marshal.AllocHGlobal(bytes.Length);
        var entropyPtr = Marshal.AllocHGlobal(Entropy.Length);
        DataBlob output = default;
        try
        {
            Marshal.Copy(bytes, 0, inPtr, bytes.Length);
            Marshal.Copy(Entropy, 0, entropyPtr, Entropy.Length);
            var input = new DataBlob { Size = bytes.Length, Data = inPtr };
            var entropy = new DataBlob { Size = Entropy.Length, Data = entropyPtr };
            if (!CryptProtectData(ref input, "Makaw Terminal AI Vault", ref entropy, IntPtr.Zero, IntPtr.Zero, UiForbidden, out output))
                throw new InvalidOperationException("Windows could not protect the credential with DPAPI.");
            var protectedBytes = new byte[output.Size];
            Marshal.Copy(output.Data, protectedBytes, 0, output.Size);
            return Convert.ToBase64String(protectedBytes);
        }
        finally
        {
            if (output.Data != IntPtr.Zero) LocalFree(output.Data);
            if (inPtr != IntPtr.Zero) Marshal.FreeHGlobal(inPtr);
            if (entropyPtr != IntPtr.Zero) Marshal.FreeHGlobal(entropyPtr);
        }
    }

    internal static string? Unprotect(string protectedBase64)
    {
        try
        {
            var bytes = Convert.FromBase64String(protectedBase64);
            var inPtr = Marshal.AllocHGlobal(bytes.Length);
            var entropyPtr = Marshal.AllocHGlobal(Entropy.Length);
            DataBlob output = default;
            try
            {
                Marshal.Copy(bytes, 0, inPtr, bytes.Length);
                Marshal.Copy(Entropy, 0, entropyPtr, Entropy.Length);
                var input = new DataBlob { Size = bytes.Length, Data = inPtr };
                var entropy = new DataBlob { Size = Entropy.Length, Data = entropyPtr };
                if (!CryptUnprotectData(ref input, IntPtr.Zero, ref entropy, IntPtr.Zero, IntPtr.Zero, UiForbidden, out output))
                    return null;
                var plain = new byte[output.Size];
                Marshal.Copy(output.Data, plain, 0, output.Size);
                return Encoding.UTF8.GetString(plain);
            }
            finally
            {
                if (output.Data != IntPtr.Zero) LocalFree(output.Data);
                if (inPtr != IntPtr.Zero) Marshal.FreeHGlobal(inPtr);
                if (entropyPtr != IntPtr.Zero) Marshal.FreeHGlobal(entropyPtr);
            }
        }
        catch
        {
            return null;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int Size;
        public IntPtr Data;
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(ref DataBlob dataIn, string? description, ref DataBlob entropy,
        IntPtr reserved, IntPtr prompt, int flags, out DataBlob dataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(ref DataBlob dataIn, IntPtr description, ref DataBlob entropy,
        IntPtr reserved, IntPtr prompt, int flags, out DataBlob dataOut);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);
}

internal static class TerminalEcosystem
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true,
    };

    private static readonly (string Id, string Name, string Command, string Category)[] ToolCatalog =
    [
        ("dotnet", ".NET SDK", "dotnet", "Runtime"),
        ("git", "Git", "git", "Source Control"),
        ("gh", "GitHub CLI", "gh", "Source Control"),
        ("node", "Node.js", "node", "JavaScript"),
        ("npm", "npm", "npm", "JavaScript"),
        ("python", "Python", "python", "Python"),
        ("pip", "pip", "pip", "Python"),
        ("rustc", "Rust (rustc)", "rustc", "Systems"),
        ("cargo", "Cargo", "cargo", "Systems"),
        ("go", "Go", "go", "Systems"),
        ("java", "Java", "java", "Runtime"),
        ("flutter", "Flutter", "flutter", "Mobile"),
        ("docker", "Docker", "docker", "Containers"),
        ("winget", "Windows Package Manager", "winget", "Package Manager"),
        ("scoop", "Scoop", "scoop", "Package Manager"),
        ("ffmpeg", "FFmpeg", "ffmpeg", "Media"),
        ("ssh", "OpenSSH Client", "ssh", "Remote"),
        ("claude", "Claude Code", "claude", "AI CLI"),
        ("opencode", "OpenCode", "opencode", "AI CLI"),
        ("codex", "Codex CLI", "codex", "AI CLI"),
        ("gemini", "Gemini CLI", "gemini", "AI CLI"),
    ];

    private static readonly (string Provider, string DisplayName, string Command, string EnvVar)[] AiProviders =
    [
        ("claude", "Claude Code", "claude", "ANTHROPIC_API_KEY"),
        ("opencode", "OpenCode", "opencode", "OPENCODE_API_KEY"),
        ("codex", "Codex CLI", "codex", "OPENAI_API_KEY"),
        ("gemini", "Gemini CLI", "gemini", "GEMINI_API_KEY"),
    ];

    internal static IReadOnlyList<(string Provider, string DisplayName, string Command, string EnvVar)> AiProviderCatalog => AiProviders;

    internal static string? FindExecutable(string command)
    {
        var pathVar = Environment.GetEnvironmentVariable("PATH") ?? "";
        var extensions = OperatingSystem.IsWindows()
            ? new[] { ".exe", ".cmd", ".bat", ".com", "" }
            : new[] { "" };
        foreach (var raw in pathVar.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            string dir;
            try { dir = Environment.ExpandEnvironmentVariables(raw.Trim().Trim('"')); } catch { continue; }
            if (dir.Length == 0 || !Directory.Exists(dir)) continue;
            foreach (var ext in extensions)
            {
                try
                {
                    var candidate = Path.Combine(dir, command + ext);
                    if (File.Exists(candidate)) return candidate;
                }
                catch { }
            }
        }
        if (command.Equals("dotnet", StringComparison.OrdinalIgnoreCase))
        {
            var roots = new[]
            {
                Environment.GetEnvironmentVariable("DOTNET_ROOT"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "dotnet"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "dotnet"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "dotnet"),
            };
            foreach (var root in roots.Where(r => !string.IsNullOrWhiteSpace(r)))
            {
                try
                {
                    var candidate = Path.Combine(root!, "dotnet.exe");
                    if (File.Exists(candidate)) return candidate;
                }
                catch { }
            }
        }
        else if (command.Equals("winget", StringComparison.OrdinalIgnoreCase))
        {
            var candidate = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "WindowsApps", "winget.exe");
            if (File.Exists(candidate)) return candidate;
        }
        return null;
    }

    internal static async Task<ToolchainReport> DetectToolchainAsync(CancellationToken token)
    {
        using var gate = new SemaphoreSlim(6);
        var tasks = ToolCatalog.Select(async tool =>
        {
            await gate.WaitAsync(token);
            try { return await ProbeToolAsync(tool.Id, tool.Name.Trim(), tool.Command, tool.Category, token); }
            finally { gate.Release(); }
        }).ToArray();
        var results = await Task.WhenAll(tasks);
        var installed = results.Count(r => r.Installed);
        return new ToolchainReport(results, $"{installed}/{results.Length} tools detected on PATH");
    }

    private static async Task<TerminalToolInfo> ProbeToolAsync(string id, string name, string command, string category, CancellationToken token)
    {
        var location = FindExecutable(command);
        if (location is null) return new TerminalToolInfo(id, name, command, category, false, "", "");
        string version = "";
        try
        {
            var startInfo = new ProcessStartInfo
            {
                FileName = location,
                Arguments = command == "java" ? "-version" : command == "ssh" ? "-V" : command == "ffmpeg" ? "-version" : "--version",
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
            };
            using var process = Process.Start(startInfo);
            if (process is not null)
            {
                var outputTask = process.StandardOutput.ReadToEndAsync(token);
                var errorTask = process.StandardError.ReadToEndAsync(token);
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
                timeout.CancelAfter(TimeSpan.FromMilliseconds(3500));
                try
                {
                    await process.WaitForExitAsync(timeout.Token);
                    var text = (await outputTask) + "\n" + (await errorTask);
                    version = text.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                        .FirstOrDefault() ?? "";
                }
                catch (OperationCanceledException) when (!token.IsCancellationRequested)
                {
                    try { process.Kill(entireProcessTree: true); } catch { }
                    version = "detected (version check timed out)";
                }
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            version = "detected";
        }
        if (version.Length > 140) version = version[..140];
        return new TerminalToolInfo(id, name, command, category, true, version, location);
    }

    internal static string DataPath(string profile, string fileName) => Path.Combine(profile, fileName);

    private static T ReadJson<T>(string path) where T : new()
    {
        try
        {
            if (!File.Exists(path)) return new T();
            return JsonSerializer.Deserialize<T>(File.ReadAllText(path, Encoding.UTF8), JsonOptions) ?? new T();
        }
        catch
        {
            return new T();
        }
    }

    private static void WriteJson<T>(string path, T value)
    {
        var directory = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
        var temp = path + ".tmp";
        File.WriteAllText(temp, JsonSerializer.Serialize(value, JsonOptions), new UTF8Encoding(false));
        File.Move(temp, path, overwrite: true);
    }

    // ---------- AI CLI Vault & Doctor ----------

    private static string AiVaultPath(string profile) => DataPath(profile, "terminal-ai-vault.json");

    private static Dictionary<string, string> ReadAiVault(string profile) =>
        ReadJson<Dictionary<string, string>>(AiVaultPath(profile));

    internal static bool HasAiKey(string profile, string provider)
    {
        var vault = ReadAiVault(profile);
        return vault.TryGetValue(provider, out var protectedValue) && !string.IsNullOrEmpty(protectedValue);
    }

    internal static void SaveAiKey(string profile, string provider, string apiKey)
    {
        if (string.IsNullOrWhiteSpace(apiKey)) throw new ArgumentException("Enter a non-empty API key.", nameof(apiKey));
        var vault = ReadAiVault(profile);
        vault[provider] = DpapiProtector.Protect(apiKey.Trim());
        WriteJson(AiVaultPath(profile), vault);
    }

    internal static void RemoveAiKey(string profile, string provider)
    {
        var vault = ReadAiVault(profile);
        if (vault.Remove(provider)) WriteJson(AiVaultPath(profile), vault);
    }

    internal static string? ReadAiKey(string profile, string provider)
    {
        var vault = ReadAiVault(profile);
        return vault.TryGetValue(provider, out var protectedValue) ? DpapiProtector.Unprotect(protectedValue) : null;
    }

    internal static async Task<IReadOnlyList<AiDoctorResult>> RunAiDoctorAsync(string profile, CancellationToken token)
    {
        var results = new List<AiDoctorResult>();
        foreach (var provider in AiProviders)
        {
            var probe = await ProbeToolAsync(provider.Provider, provider.DisplayName, provider.Command, "AI CLI", token);
            var envKey = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable(provider.EnvVar));
            var keyStored = HasAiKey(profile, provider.Provider);
            var status = probe.Installed
                ? keyStored ? "Ready · DPAPI key stored" : envKey ? $"Ready · {provider.EnvVar} set" : "CLI found · sign in in Shell or save a key"
                : "CLI not found on PATH";
            results.Add(new AiDoctorResult(provider.Provider, provider.DisplayName, provider.Command, probe.Installed,
                probe.Location, probe.Version, keyStored, envKey, status));
        }
        return results;
    }

    // ---------- Runbooks ----------

    internal static string RunbookPath(string projectRoot) => Path.Combine(projectRoot, ".makaw", "runbooks.json");

    internal static RunbookDocument LoadRunbooks(string? projectRoot)
    {
        if (string.IsNullOrWhiteSpace(projectRoot)) return new RunbookDocument();
        return ReadJson<RunbookDocument>(RunbookPath(projectRoot));
    }

    internal static void SaveRunbooks(string projectRoot, RunbookDocument document)
    {
        if (string.IsNullOrWhiteSpace(projectRoot)) throw new InvalidOperationException("Open a project folder before saving runbooks.");
        WriteJson(RunbookPath(projectRoot), document);
    }

    internal static string BuildRunbookCommand(RunbookEntry entry, TerminalShellKind shell)
    {
        var steps = entry.Steps
            .Select(step => step.Trim())
            .Where(step => step.Length > 0 && TerminalTranscript.IsCommand(step))
            .ToArray();
        if (steps.Length == 0) throw new InvalidOperationException("Runbook has no executable steps.");
        var separator = shell == TerminalShellKind.PowerShell ? "; " : " && ";
        return string.Join(separator, steps);
    }

    // ---------- Local Model Registry ----------

    private static string ModelRegistryPath(string profile) => DataPath(profile, "terminal-models.json");

    internal static ModelRegistryDocument LoadModels(string profile) => ReadJson<ModelRegistryDocument>(ModelRegistryPath(profile));

    private static void SaveModels(string profile, ModelRegistryDocument document) => WriteJson(ModelRegistryPath(profile), document);

    internal static IReadOnlyList<string> ScanModelFiles(string folder, CancellationToken token)
    {
        var results = new List<string>();
        if (!Directory.Exists(folder)) return results;
        var pending = new Queue<(string Path, int Depth)>();
        pending.Enqueue((Path.GetFullPath(folder), 0));
        while (pending.Count > 0 && results.Count < 200)
        {
            token.ThrowIfCancellationRequested();
            var (current, depth) = pending.Dequeue();
            IEnumerable<string> files;
            try { files = Directory.EnumerateFiles(current, "*.gguf", SearchOption.TopDirectoryOnly); }
            catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException) { continue; }
            foreach (var file in files)
            {
                if (results.Count >= 200) break;
                var name = Path.GetFileName(file);
                if (name.StartsWith('.') || name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)) continue;
                results.Add(file);
            }
            if (depth >= 4) continue;
            IEnumerable<string> dirs;
            try { dirs = Directory.EnumerateDirectories(current); }
            catch (Exception ex) when (ex is UnauthorizedAccessException or IOException or System.Security.SecurityException) { continue; }
            foreach (var dir in dirs)
            {
                try
                {
                    var attrs = File.GetAttributes(dir);
                    if ((attrs & FileAttributes.ReparsePoint) != 0) continue;
                    pending.Enqueue((dir, depth + 1));
                }
                catch { }
            }
        }
        return results;
    }

    internal static async Task<string> ComputeSha256Async(string path, CancellationToken token)
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1024 * 1024, useAsync: true);
        var hash = await SHA256.HashDataAsync(stream, token);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    internal static async Task<ModelRegistryEntry> ImportModelAsync(string profile, string sourcePath, CancellationToken token)
    {
        if (!File.Exists(sourcePath)) throw new FileNotFoundException("Model file not found.", sourcePath);
        if (!Path.GetExtension(sourcePath).Equals(".gguf", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Only .gguf model files can be imported.");
        var modelsDirectory = Path.Combine(profile, "models");
        Directory.CreateDirectory(modelsDirectory);
        var safeName = Path.GetFileName(sourcePath);
        foreach (var ch in Path.GetInvalidFileNameChars()) safeName = safeName.Replace(ch, '_');
        var managedPath = Path.Combine(modelsDirectory, safeName);
        var suffix = 1;
        while (File.Exists(managedPath))
        {
            managedPath = Path.Combine(modelsDirectory, $"{Path.GetFileNameWithoutExtension(safeName)}-{suffix++}.gguf");
        }
        var partialPath = managedPath + ".part";
        try
        {
            string digest;
            long size;
            await using (var source = new FileStream(sourcePath, FileMode.Open, FileAccess.Read, FileShare.Read, 1024 * 1024, useAsync: true))
            await using (var target = new FileStream(partialPath, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1024 * 1024, useAsync: true))
            {
                using var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                var buffer = new byte[1024 * 1024];
                int read;
                while ((read = await source.ReadAsync(buffer, token)) > 0)
                {
                    sha.AppendData(buffer, 0, read);
                    await target.WriteAsync(buffer.AsMemory(0, read), token);
                }
                await target.FlushAsync(token);
                digest = Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant();
                size = new FileInfo(partialPath).Length;
            }
            File.Move(partialPath, managedPath);
            var entry = new ModelRegistryEntry
            {
                DisplayName = Path.GetFileName(managedPath),
                SourcePath = Path.GetFullPath(sourcePath),
                ManagedPath = managedPath,
                SizeBytes = size,
                Sha256 = digest,
                ImportedUtc = DateTime.UtcNow.ToString("o"),
                VerifiedUtc = DateTime.UtcNow.ToString("o"),
            };
            var document = LoadModels(profile);
            document.Models.Add(entry);
            SaveModels(profile, document);
            return entry;
        }
        catch
        {
            try { if (File.Exists(partialPath)) File.Delete(partialPath); } catch { }
            try { if (File.Exists(managedPath)) File.Delete(managedPath); } catch { }
            throw;
        }
    }

    internal static async Task<bool> VerifyModelAsync(ModelRegistryEntry entry, CancellationToken token)
    {
        if (!File.Exists(entry.ManagedPath)) return false;
        var digest = await ComputeSha256Async(entry.ManagedPath, token);
        return string.Equals(digest, entry.Sha256, StringComparison.OrdinalIgnoreCase);
    }

    internal static void RemoveModel(string profile, ModelRegistryEntry entry, bool deleteManagedCopy)
    {
        var document = LoadModels(profile);
        document.Models.RemoveAll(m => m.Id == entry.Id);
        SaveModels(profile, document);
        if (deleteManagedCopy && !string.IsNullOrEmpty(entry.ManagedPath) &&
            entry.ManagedPath.StartsWith(Path.Combine(profile, "models"), StringComparison.OrdinalIgnoreCase) &&
            File.Exists(entry.ManagedPath))
        {
            File.Delete(entry.ManagedPath);
        }
    }

    // ---------- SSH Hosts ----------

    private static string SshHostsPath(string profile) => DataPath(profile, "terminal-ssh-hosts.json");
    private static readonly Regex SafeHost = new(@"^[A-Za-z0-9._:\-\[\]]+$", RegexOptions.Compiled);
    private static readonly Regex SafeUser = new(@"^[A-Za-z0-9._\-]+$", RegexOptions.Compiled);

    internal static SshHostDocument LoadSshHosts(string profile) => ReadJson<SshHostDocument>(SshHostsPath(profile));

    internal static string? ValidateSshHost(SshHostEntry entry, out SshHostEntry normalized)
    {
        normalized = new SshHostEntry
        {
            Name = entry.Name.Trim(),
            Host = entry.Host.Trim(),
            User = entry.User.Trim(),
            Port = entry.Port,
            IdentityFile = entry.IdentityFile.Trim().Trim('"'),
        };
        if (normalized.Name.Length is 0 or > 80) return "Enter a host name (up to 80 characters).";
        if (normalized.Host.Length is 0 or > 255 || normalized.Host.StartsWith('-') || !SafeHost.IsMatch(normalized.Host))
            return "Enter an ordinary host name or IP address.";
        if (normalized.User.Length is 0 or > 64 || !SafeUser.IsMatch(normalized.User))
            return "Enter a valid user name (letters, digits, dot, dash, underscore).";
        if (normalized.Port is < 1 or > 65535) return "Port must be between 1 and 65535.";
        if (normalized.IdentityFile.Length > 0 && !Path.IsPathFullyQualified(normalized.IdentityFile))
            return "Identity file must be an absolute path (or leave it empty).";
        return null;
    }

    internal static void SaveSshHost(string profile, SshHostEntry entry)
    {
        var document = LoadSshHosts(profile);
        var existing = document.Hosts.FindIndex(h => string.Equals(h.Name, entry.Name, StringComparison.OrdinalIgnoreCase));
        if (existing >= 0) document.Hosts[existing] = entry; else document.Hosts.Add(entry);
        WriteJson(SshHostsPath(profile), document);
    }

    internal static void DeleteSshHost(string profile, string name)
    {
        var document = LoadSshHosts(profile);
        if (document.Hosts.RemoveAll(h => string.Equals(h.Name, name, StringComparison.OrdinalIgnoreCase)) > 0)
            WriteJson(SshHostsPath(profile), document);
    }

    internal static string? FindSshExecutable()
    {
        var system = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "System32", "OpenSSH", "ssh.exe");
        if (File.Exists(system)) return system;
        foreach (var candidate in new[]
        {
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Git", "usr", "bin", "ssh.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Git", "usr", "bin", "ssh.exe"),
        })
        {
            if (File.Exists(candidate)) return candidate;
        }
        return FindExecutable("ssh");
    }

    internal static string BuildSshArguments(SshHostEntry entry)
    {
        var args = $"-p {entry.Port}";
        if (!string.IsNullOrWhiteSpace(entry.IdentityFile)) args += $" -i \"{entry.IdentityFile.Replace("\"", "")}\"";
        args += $" {entry.User}@{entry.Host}";
        return args;
    }

    // ---------- Persisted Shell Session History ----------

    private static string SessionsPath(string profile) => DataPath(profile, "terminal-sessions.json");

    internal static TerminalSessionDocument LoadSessions(string profile) => ReadJson<TerminalSessionDocument>(SessionsPath(profile));

    internal static void SaveSession(string profile, TerminalSessionRecord record)
    {
        var document = LoadSessions(profile);
        var existing = document.Sessions.FindIndex(s => s.Id == record.Id);
        if (existing >= 0) document.Sessions[existing] = record; else document.Sessions.Insert(0, record);
        if (document.Sessions.Count > 20) document.Sessions.RemoveRange(20, document.Sessions.Count - 20);
        WriteJson(SessionsPath(profile), document);
    }

    internal static void RemoveSession(string profile, string id)
    {
        var document = LoadSessions(profile);
        if (document.Sessions.RemoveAll(s => s.Id == id) > 0) WriteJson(SessionsPath(profile), document);
    }
}
