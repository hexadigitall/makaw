using System.Globalization;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Data;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// ---------- DPAPI Helper for Privacy Vault & Password Manager ----------

internal static partial class PrivacyDpapi
{
    private static readonly byte[] Entropy = Encoding.UTF8.GetBytes("Makaw.Desktop.PrivacyVault.v1");
    private const int CryptprotectUiForbidden = 0x1;

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public int Size;
        public IntPtr Data;
    }

    internal static byte[] ProtectBytes(byte[] plainBytes)
    {
        var inPtr = IntPtr.Zero;
        var entropyPtr = IntPtr.Zero;
        var output = default(DataBlob);
        try
        {
            inPtr = Marshal.AllocHGlobal(Math.Max(1, plainBytes.Length));
            if (plainBytes.Length > 0) Marshal.Copy(plainBytes, 0, inPtr, plainBytes.Length);
            entropyPtr = Marshal.AllocHGlobal(Entropy.Length);
            Marshal.Copy(Entropy, 0, entropyPtr, Entropy.Length);

            var input = new DataBlob { Size = plainBytes.Length, Data = inPtr };
            var entropy = new DataBlob { Size = Entropy.Length, Data = entropyPtr };
            if (!CryptProtectData(ref input, "Makaw Privacy Vault", ref entropy, IntPtr.Zero, IntPtr.Zero, CryptprotectUiForbidden, out output))
                throw new InvalidOperationException("Windows DPAPI failed to encrypt data.");

            var result = new byte[output.Size];
            if (output.Size > 0) Marshal.Copy(output.Data, result, 0, output.Size);
            return result;
        }
        finally
        {
            if (inPtr != IntPtr.Zero) Marshal.FreeHGlobal(inPtr);
            if (entropyPtr != IntPtr.Zero) Marshal.FreeHGlobal(entropyPtr);
            if (output.Data != IntPtr.Zero) Marshal.FreeHGlobal(output.Data);
        }
    }

    internal static byte[] UnprotectBytes(byte[] protectedBytes)
    {
        var inPtr = IntPtr.Zero;
        var entropyPtr = IntPtr.Zero;
        var output = default(DataBlob);
        try
        {
            inPtr = Marshal.AllocHGlobal(Math.Max(1, protectedBytes.Length));
            if (protectedBytes.Length > 0) Marshal.Copy(protectedBytes, 0, inPtr, protectedBytes.Length);
            entropyPtr = Marshal.AllocHGlobal(Entropy.Length);
            Marshal.Copy(Entropy, 0, entropyPtr, Entropy.Length);

            var input = new DataBlob { Size = protectedBytes.Length, Data = inPtr };
            var entropy = new DataBlob { Size = Entropy.Length, Data = entropyPtr };
            if (!CryptUnprotectData(ref input, IntPtr.Zero, ref entropy, IntPtr.Zero, IntPtr.Zero, CryptprotectUiForbidden, out output))
                throw new InvalidOperationException("Windows DPAPI failed to decrypt data.");

            var result = new byte[output.Size];
            if (output.Size > 0) Marshal.Copy(output.Data, result, 0, output.Size);
            return result;
        }
        finally
        {
            if (inPtr != IntPtr.Zero) Marshal.FreeHGlobal(inPtr);
            if (entropyPtr != IntPtr.Zero) Marshal.FreeHGlobal(entropyPtr);
            if (output.Data != IntPtr.Zero) Marshal.FreeHGlobal(output.Data);
        }
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(
        ref DataBlob dataIn,
        string? description,
        ref DataBlob entropy,
        IntPtr reserved,
        IntPtr prompt,
        int flags,
        out DataBlob dataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(
        ref DataBlob dataIn,
        IntPtr description,
        ref DataBlob entropy,
        IntPtr reserved,
        IntPtr prompt,
        int flags,
        out DataBlob dataOut);
}

// ---------- 1. Privacy Gate (WD-PARITY-PVGATE) ----------

internal sealed class PrivacyGateConfig
{
    public string SaltBase64 { get; set; } = "";
    public string PinHashBase64 { get; set; } = "";
    public int TimeoutSeconds { get; set; } = 60;
    public bool AutoLockOnMinimize { get; set; } = true;
}

internal sealed class PrivacyGateSession
{
    private DateTimeOffset? _unlockedUntilUtc;

    internal bool IsUnlocked(DateTimeOffset nowUtc) =>
        _unlockedUntilUtc is { } until && nowUtc <= until;

    internal void GrantUnlock(DateTimeOffset nowUtc, int timeoutSeconds)
    {
        var sec = Math.Clamp(timeoutSeconds, 10, 3600);
        _unlockedUntilUtc = nowUtc.AddSeconds(sec);
    }

    internal void Lock() => _unlockedUntilUtc = null;
}

internal static class PrivacyGateService
{
    private const int Pbkdf2Iterations = 100_000;
    private static string ConfigPath(string profile) => Path.Combine(profile, "privacy-gate.json");

    internal static PrivacyGateConfig ReadConfig(string profile)
    {
        if (string.IsNullOrWhiteSpace(profile)) return new PrivacyGateConfig();
        try
        {
            var path = ConfigPath(profile);
            if (File.Exists(path))
            {
                return JsonSerializer.Deserialize<PrivacyGateConfig>(File.ReadAllText(path)) ?? new PrivacyGateConfig();
            }
        }
        catch { }
        return new PrivacyGateConfig();
    }

    internal static bool IsConfigured(string profile)
    {
        var cfg = ReadConfig(profile);
        return !string.IsNullOrWhiteSpace(cfg.SaltBase64) && !string.IsNullOrWhiteSpace(cfg.PinHashBase64);
    }

    internal static void SetPin(string profile, string pin, int timeoutSeconds = 60, bool autoLockOnMinimize = true)
    {
        if (string.IsNullOrWhiteSpace(pin) || pin.Trim().Length < 4)
            throw new ArgumentException("Privacy PIN must be at least 4 characters.", nameof(pin));

        Directory.CreateDirectory(profile);
        var salt = RandomNumberGenerator.GetBytes(16);
        var hash = Rfc2898DeriveBytes.Pbkdf2(pin.Trim(), salt, Pbkdf2Iterations, HashAlgorithmName.SHA256, 32);
        var cfg = new PrivacyGateConfig
        {
            SaltBase64 = Convert.ToBase64String(salt),
            PinHashBase64 = Convert.ToBase64String(hash),
            TimeoutSeconds = Math.Clamp(timeoutSeconds, 10, 3600),
            AutoLockOnMinimize = autoLockOnMinimize,
        };
        File.WriteAllText(ConfigPath(profile), JsonSerializer.Serialize(cfg, new JsonSerializerOptions { WriteIndented = true }));
    }

    internal static bool VerifyPin(string profile, string pin)
    {
        if (string.IsNullOrWhiteSpace(pin)) return false;
        var cfg = ReadConfig(profile);
        if (string.IsNullOrWhiteSpace(cfg.SaltBase64) || string.IsNullOrWhiteSpace(cfg.PinHashBase64))
            return false;

        try
        {
            var salt = Convert.FromBase64String(cfg.SaltBase64);
            var expected = Convert.FromBase64String(cfg.PinHashBase64);
            var actual = Rfc2898DeriveBytes.Pbkdf2(pin.Trim(), salt, Pbkdf2Iterations, HashAlgorithmName.SHA256, expected.Length);
            return CryptographicOperations.FixedTimeEquals(expected, actual);
        }
        catch
        {
            return false;
        }
    }

    internal static void UpdatePolicy(string profile, int timeoutSeconds, bool autoLockOnMinimize)
    {
        var cfg = ReadConfig(profile);
        cfg.TimeoutSeconds = Math.Clamp(timeoutSeconds, 10, 3600);
        cfg.AutoLockOnMinimize = autoLockOnMinimize;
        Directory.CreateDirectory(profile);
        File.WriteAllText(ConfigPath(profile), JsonSerializer.Serialize(cfg, new JsonSerializerOptions { WriteIndented = true }));
    }

    internal static void ChangePin(string profile, string currentPin, string newPin)
    {
        if (!VerifyPin(profile, currentPin))
            throw new ReaderException("Current PIN is incorrect.");

        var trimmed = (newPin ?? "").Trim();
        if (trimmed.Length < 4)
            throw new ReaderException("New Privacy PIN must be at least 4 characters.");

        var existing = ReadConfig(profile);
        SetPin(profile, trimmed, existing.TimeoutSeconds, existing.AutoLockOnMinimize);
    }

    internal static void RemovePin(string profile)
    {
        try
        {
            var path = ConfigPath(profile);
            if (File.Exists(path)) File.Delete(path);
        }
        catch { }
    }
}

// ---------- 2. Private Vault (WD-PARITY-VAULT) ----------

internal sealed record VaultEntry(
    string Id,
    string OriginalName,
    string OriginalPath,
    string Category,
    long SizeBytes,
    string AddedUtc,
    bool PayloadEncrypted)
{
    public string DisplayLabel => $"[{Category}] {OriginalName} · {FormatSize(SizeBytes)}";

    private static string FormatSize(long bytes) => bytes switch
    {
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024.0:0.0} KB",
        < 1024L * 1024 * 1024 => $"{bytes / (1024.0 * 1024.0):0.0} MB",
        _ => $"{bytes / (1024.0 * 1024.0 * 1024.0):0.00} GB",
    };
}

internal static class PrivateVaultService
{
    private const long MaxDpapiFileBytes = 32L * 1024 * 1024;

    internal static string VaultDirectory(string profile) => Path.Combine(profile, "vault");
    private static string IndexPath(string profile) => Path.Combine(VaultDirectory(profile), "vault-index.dpapi");

    internal static IReadOnlyList<VaultEntry> ListEntries(string profile, string? categoryFilter = null)
    {
        var all = ReadIndex(profile);
        if (string.IsNullOrWhiteSpace(categoryFilter) || categoryFilter.Equals("All", StringComparison.OrdinalIgnoreCase))
            return all.OrderByDescending(e => e.AddedUtc, StringComparer.Ordinal).ToArray();

        return all
            .Where(e => string.Equals(e.Category, categoryFilter, StringComparison.OrdinalIgnoreCase))
            .OrderByDescending(e => e.AddedUtc, StringComparer.Ordinal)
            .ToArray();
    }

    internal static VaultEntry MoveFileToVault(string profile, string sourcePath, string category = "Files", bool deleteOriginal = true)
    {
        if (string.IsNullOrWhiteSpace(sourcePath))
            throw new ReaderException("Choose a file to move into the Private Vault.");

        var fullSrc = Path.GetFullPath(sourcePath);
        if (!File.Exists(fullSrc))
            throw new FileNotFoundException("Source file not found.", fullSrc);

        var vaultDir = EnsureHiddenVaultDir(profile);
        var info = new FileInfo(fullSrc);
        var id = Guid.NewGuid().ToString("N")[..16];
        var encryptPayload = info.Length <= MaxDpapiFileBytes;
        var payloadPath = Path.Combine(vaultDir, encryptPayload ? $"{id}.vdat" : $"{id}.vbin");

        if (encryptPayload)
        {
            var plain = File.ReadAllBytes(fullSrc);
            var protectedBytes = PrivacyDpapi.ProtectBytes(plain);
            File.WriteAllBytes(payloadPath, protectedBytes);
        }
        else
        {
            File.Copy(fullSrc, payloadPath, overwrite: true);
        }

        var entry = new VaultEntry(
            id,
            Path.GetFileName(fullSrc),
            fullSrc,
            string.IsNullOrWhiteSpace(category) ? "Files" : category.Trim(),
            info.Length,
            DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture),
            encryptPayload);

        var entries = ReadIndex(profile);
        entries.Add(entry);
        WriteIndex(profile, entries);

        if (deleteOriginal)
        {
            try { File.Delete(fullSrc); } catch { }
        }

        return entry;
    }

    internal static string RestoreFromVault(string profile, string entryId, string destinationFolder)
    {
        if (string.IsNullOrWhiteSpace(destinationFolder))
            throw new ReaderException("Choose a destination folder to restore this vault file.");

        var entries = ReadIndex(profile);
        var entry = entries.FirstOrDefault(e => e.Id == entryId)
            ?? throw new ReaderException("Selected Private Vault entry no longer exists.");

        var vaultDir = VaultDirectory(profile);
        var payloadPath = Path.Combine(vaultDir, entry.PayloadEncrypted ? $"{entry.Id}.vdat" : $"{entry.Id}.vbin");
        if (!File.Exists(payloadPath))
            throw new FileNotFoundException("Encrypted vault payload missing.", payloadPath);

        var destRoot = Path.GetFullPath(destinationFolder);
        Directory.CreateDirectory(destRoot);
        var safeName = Path.GetFileName(entry.OriginalName);
        if (string.IsNullOrWhiteSpace(safeName)) safeName = $"restored-{entry.Id}";
        var target = Path.Combine(destRoot, safeName);
        var suffix = 2;
        while (File.Exists(target))
        {
            var stem = Path.GetFileNameWithoutExtension(safeName);
            var ext = Path.GetExtension(safeName);
            target = Path.Combine(destRoot, $"{stem} ({suffix++}){ext}");
        }

        if (entry.PayloadEncrypted)
        {
            var cipher = File.ReadAllBytes(payloadPath);
            var plain = PrivacyDpapi.UnprotectBytes(cipher);
            File.WriteAllBytes(target, plain);
        }
        else
        {
            File.Copy(payloadPath, target, overwrite: false);
        }

        entries.RemoveAll(e => e.Id == entryId);
        WriteIndex(profile, entries);
        try { File.Delete(payloadPath); } catch { }
        return target;
    }

    internal static void DeleteFromVault(string profile, string entryId)
    {
        var entries = ReadIndex(profile);
        var entry = entries.FirstOrDefault(e => e.Id == entryId);
        if (entry is null) return;

        var payloadPath = Path.Combine(VaultDirectory(profile), entry.PayloadEncrypted ? $"{entry.Id}.vdat" : $"{entry.Id}.vbin");
        entries.RemoveAll(e => e.Id == entryId);
        WriteIndex(profile, entries);
        try { if (File.Exists(payloadPath)) File.Delete(payloadPath); } catch { }
    }

    internal static void CleanTempArtifacts(string profile)
    {
        try
        {
            var dir = VaultDirectory(profile);
            if (!Directory.Exists(dir)) return;
            foreach (var tmp in Directory.EnumerateFiles(dir, "*.tmp"))
            {
                try { File.Delete(tmp); } catch { }
            }
        }
        catch { }
    }

    private static string EnsureHiddenVaultDir(string profile)
    {
        var dir = VaultDirectory(profile);
        var created = !Directory.Exists(dir);
        Directory.CreateDirectory(dir);
        if (created)
        {
            try { File.SetAttributes(dir, File.GetAttributes(dir) | FileAttributes.Hidden); } catch { }
        }
        return dir;
    }

    private static List<VaultEntry> ReadIndex(string profile)
    {
        if (string.IsNullOrWhiteSpace(profile)) return [];
        var path = IndexPath(profile);
        if (!File.Exists(path)) return [];
        try
        {
            var cipher = File.ReadAllBytes(path);
            var plain = PrivacyDpapi.UnprotectBytes(cipher);
            return JsonSerializer.Deserialize<List<VaultEntry>>(plain) ?? [];
        }
        catch
        {
            return [];
        }
    }

    private static void WriteIndex(string profile, List<VaultEntry> entries)
    {
        var dir = EnsureHiddenVaultDir(profile);
        var indexPath = IndexPath(profile);
        var temp = Path.Combine(dir, $".vault-idx-{Guid.NewGuid():N}.tmp");
        var plain = JsonSerializer.SerializeToUtf8Bytes(entries, new JsonSerializerOptions { WriteIndented = false });
        var cipher = PrivacyDpapi.ProtectBytes(plain);
        File.WriteAllBytes(temp, cipher);
        File.Move(temp, indexPath, overwrite: true);
    }
}

// ---------- 3. DPAPI Password Manager & Import (WD-PARITY-PASSWORDS) ----------

internal sealed record PasswordEntry(
    string Id,
    string Origin,
    string Host,
    string Scheme,
    string Username,
    string Password,
    string UpdatedUtc)
{
    public string DisplayLabel => $"{Host} · {Username} ({Scheme})";
}

internal static partial class PasswordVaultService
{
    private static string StorePath(string profile) => Path.Combine(profile, "passwords.dpapi");

    internal static IReadOnlyList<PasswordEntry> ListEntries(string profile) =>
        ReadAll(profile).OrderBy(e => e.Host, StringComparer.OrdinalIgnoreCase).ThenBy(e => e.Username, StringComparer.OrdinalIgnoreCase).ToArray();

    internal static PasswordEntry SaveEntry(string profile, string originOrUrl, string username, string password)
    {
        if (string.IsNullOrWhiteSpace(originOrUrl))
            throw new ReaderException("Enter a website origin or domain.");
        if (string.IsNullOrWhiteSpace(username))
            throw new ReaderException("Enter a username or email.");
        if (string.IsNullOrEmpty(password))
            throw new ReaderException("Enter a non-empty password.");

        var normalized = originOrUrl.Trim();
        if (!normalized.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
            !normalized.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            normalized = "https://" + normalized;
        }

        if (!Uri.TryCreate(normalized, UriKind.Absolute, out var uri) ||
            uri.Scheme is not ("http" or "https") ||
            string.IsNullOrWhiteSpace(uri.IdnHost))
        {
            throw new ReaderException("Enter a valid HTTP/HTTPS URL or host.");
        }

        var origin = $"{uri.Scheme.ToLowerInvariant()}://{uri.IdnHost.ToLowerInvariant()}{(uri.IsDefaultPort ? "" : $":{uri.Port}")}";
        var host = uri.IdnHost.ToLowerInvariant();
        var userTrim = username.Trim();

        var list = ReadAll(profile);
        list.RemoveAll(e => string.Equals(e.Host, host, StringComparison.OrdinalIgnoreCase) &&
                            string.Equals(e.Username, userTrim, StringComparison.Ordinal));

        var entry = new PasswordEntry(
            Guid.NewGuid().ToString("N")[..16],
            origin,
            host,
            uri.Scheme.ToLowerInvariant(),
            userTrim,
            password,
            DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture));
        list.Add(entry);
        WriteAll(profile, list);
        return entry;
    }

    internal static void DeleteEntry(string profile, string id)
    {
        var list = ReadAll(profile);
        if (list.RemoveAll(e => e.Id == id) > 0) WriteAll(profile, list);
    }

    internal static PasswordHealthAuditReport AuditHealth(string profile)
    {
        var entries = ReadAll(profile);
        if (entries.Count == 0)
        {
            return new PasswordHealthAuditReport(0, 100, 0, 0, 0, 0, [], [],
                "No saved logins to audit. Vault health is 100/100.");
        }

        var weakIds = new List<string>();
        var shortCount = 0;
        var insecureHttp = 0;
        var groups = new Dictionary<string, List<string>>(StringComparer.Ordinal);

        foreach (var e in entries)
        {
            var pwd = e.Password ?? "";
            if (!groups.TryGetValue(pwd, out var ids))
            {
                ids = [];
                groups[pwd] = ids;
            }
            ids.Add(e.Id);

            if (pwd.Length < 8) shortCount++;
            if (PasswordGeneratorService.ClassifyStrength(pwd).Score < 3)
            {
                weakIds.Add(e.Id);
            }
            if (string.Equals(e.Scheme, "http", StringComparison.OrdinalIgnoreCase))
            {
                insecureHttp++;
            }
        }

        var reusedIds = groups.Values.Where(g => g.Count >= 2).SelectMany(g => g).ToList();
        var score = 100 - (weakIds.Count * 15) - (shortCount * 10) - (reusedIds.Count * 12) - (insecureHttp * 8);
        score = Math.Clamp(score, 0, 100);

        var summary = $"Health Score {score}/100 · {entries.Count} login(s): {weakIds.Count} weak, {shortCount} short (<8), {reusedIds.Count} reused, {insecureHttp} HTTP-only.";
        return new PasswordHealthAuditReport(
            entries.Count,
            score,
            weakIds.Count,
            shortCount,
            reusedIds.Count,
            insecureHttp,
            weakIds,
            reusedIds,
            summary);
    }

    internal static IReadOnlyList<PasswordEntry> FindMatchesForUrl(string profile, string? pageUrl)
    {
        if (string.IsNullOrWhiteSpace(pageUrl) ||
            !Uri.TryCreate(pageUrl, UriKind.Absolute, out var uri) ||
            uri.Scheme is not ("http" or "https") ||
            string.IsNullOrWhiteSpace(uri.IdnHost))
        {
            return [];
        }

        var pageHost = uri.IdnHost.ToLowerInvariant();
        var pageScheme = uri.Scheme.ToLowerInvariant();

        var matches = new List<(PasswordEntry Entry, int Rank)>();
        foreach (var entry in ReadAll(profile))
        {
            // Never offer HTTPS credentials onto an unencrypted HTTP origin.
            if (string.Equals(entry.Scheme, "https", StringComparison.OrdinalIgnoreCase) &&
                string.Equals(pageScheme, "http", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (string.Equals(entry.Host, pageHost, StringComparison.OrdinalIgnoreCase))
            {
                matches.Add((entry, 2));
            }
            else if (IsDotBoundarySameSite(pageHost, entry.Host))
            {
                matches.Add((entry, 1));
            }
        }

        return matches
            .OrderByDescending(m => m.Rank)
            .ThenBy(m => m.Entry.Username, StringComparer.OrdinalIgnoreCase)
            .Select(m => m.Entry)
            .ToArray();
    }

    private static bool IsDotBoundarySameSite(string a, string b)
    {
        if (!a.Contains('.') || !b.Contains('.')) return false;
        return a.EndsWith("." + b, StringComparison.OrdinalIgnoreCase) ||
               b.EndsWith("." + a, StringComparison.OrdinalIgnoreCase);
    }

    internal static IReadOnlyList<(string Url, string Title)> ImportNetscapeBookmarksHtml(string html)
    {
        if (string.IsNullOrWhiteSpace(html)) return [];
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var items = new List<(string Url, string Title)>();

        foreach (Match m in NetscapeAnchorRegex().Matches(html))
        {
            var rawUrl = WebUtility.HtmlDecode(m.Groups["href"].Value);
            var safe = ReaderLinkHelper.SanitizeExternalUrl(rawUrl);
            if (safe is null || !seen.Add(safe)) continue;
            var title = WebUtility.HtmlDecode(Regex.Replace(m.Groups["title"].Value, "<[^>]+>", "")).Trim();
            if (string.IsNullOrWhiteSpace(title)) title = safe;
            items.Add((safe, title));
        }

        return items;
    }

    internal static (int Imported, int Skipped) ImportPasswordsCsv(string profile, string csv)
    {
        if (string.IsNullOrWhiteSpace(csv)) return (0, 0);
        var lines = csv.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n', StringSplitOptions.RemoveEmptyEntries);
        if (lines.Length < 2) return (0, 0);

        var header = ParseCsvRow(lines[0]).Select(h => h.Trim().ToLowerInvariant()).ToList();
        var urlIdx = header.FindIndex(h => h is "url" or "origin" or "website");
        var userIdx = header.FindIndex(h => h is "username" or "login" or "user" or "name");
        var passIdx = header.FindIndex(h => h is "password" or "pass");
        if (urlIdx < 0 || userIdx < 0 || passIdx < 0)
            throw new ReaderException("CSV header must include url/origin, username, and password columns.");

        var imported = 0;
        var skipped = 0;
        var needMax = Math.Max(urlIdx, Math.Max(userIdx, passIdx));
        for (var i = 1; i < lines.Length; i++)
        {
            var cols = ParseCsvRow(lines[i]);
            if (cols.Count <= needMax) { skipped++; continue; }
            try
            {
                SaveEntry(profile, cols[urlIdx], cols[userIdx], cols[passIdx]);
                imported++;
            }
            catch
            {
                skipped++;
            }
        }
        return (imported, skipped);
    }

    private static List<string> ParseCsvRow(string line)
    {
        var result = new List<string>();
        var cur = new StringBuilder();
        var inQuotes = false;
        for (var i = 0; i < line.Length; i++)
        {
            var ch = line[i];
            if (ch == '"')
            {
                if (inQuotes && i + 1 < line.Length && line[i + 1] == '"') { cur.Append('"'); i++; }
                else inQuotes = !inQuotes;
            }
            else if (ch == ',' && !inQuotes)
            {
                result.Add(cur.ToString());
                cur.Clear();
            }
            else
            {
                cur.Append(ch);
            }
        }
        result.Add(cur.ToString());
        return result;
    }

    private static List<PasswordEntry> ReadAll(string profile)
    {
        if (string.IsNullOrWhiteSpace(profile)) return [];
        var path = StorePath(profile);
        if (!File.Exists(path)) return [];
        try
        {
            var cipher = File.ReadAllBytes(path);
            var plain = PrivacyDpapi.UnprotectBytes(cipher);
            return JsonSerializer.Deserialize<List<PasswordEntry>>(plain) ?? [];
        }
        catch
        {
            return [];
        }
    }

    private static void WriteAll(string profile, List<PasswordEntry> entries)
    {
        Directory.CreateDirectory(profile);
        var path = StorePath(profile);
        var tmp = Path.Combine(profile, $".pwd-{Guid.NewGuid():N}.tmp");
        var plain = JsonSerializer.SerializeToUtf8Bytes(entries, new JsonSerializerOptions { WriteIndented = false });
        var cipher = PrivacyDpapi.ProtectBytes(plain);
        File.WriteAllBytes(tmp, cipher);
        File.Move(tmp, path, overwrite: true);
    }

    [GeneratedRegex(@"<a\s+[^>]*href\s*=\s*[""'](?<href>[^""']+)[""'][^>]*>(?<title>[\s\S]*?)</a>", RegexOptions.IgnoreCase)]
    private static partial Regex NetscapeAnchorRegex();
}

// ---------- 4. Omnibox Suggestions & JS Dialog Shield (WD-PARITY-SUGGEST) ----------

internal sealed record OmniboxSuggestion(string Kind, string Title, string Subtitle, string Url, int Score);

internal static class OmniboxSuggestionEngine
{
    internal static IReadOnlyList<OmniboxSuggestion> Rank(
        string? query,
        IReadOnlyList<BrowserBookmark> bookmarks,
        IReadOnlyList<BrowserHistoryItem> history,
        int maxResults = 7)
    {
        var q = (query ?? "").Trim();
        var scored = new List<OmniboxSuggestion>();
        var seenUrls = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        if (q.Length == 0)
        {
            foreach (var b in bookmarks.Take(4))
            {
                if (seenUrls.Add(b.Url)) scored.Add(new("Bookmark", b.Title, b.Host, b.Url, 80));
            }
            foreach (var h in history.Take(5))
            {
                if (seenUrls.Add(h.Url)) scored.Add(new("History", h.Title, h.Host, h.Url, 60));
            }
            return scored.Take(maxResults).ToArray();
        }

        foreach (var b in bookmarks)
        {
            var titleMatch = b.Title.Contains(q, StringComparison.OrdinalIgnoreCase);
            var urlMatch = b.Url.Contains(q, StringComparison.OrdinalIgnoreCase);
            if (!titleMatch && !urlMatch) continue;
            var prefix = b.Title.StartsWith(q, StringComparison.OrdinalIgnoreCase) || b.Host.StartsWith(q, StringComparison.OrdinalIgnoreCase);
            var score = 60 + (prefix ? 40 : 0) + (titleMatch ? 10 : 0);
            if (seenUrls.Add(b.Url)) scored.Add(new("Bookmark", b.Title, b.Host, b.Url, score));
        }

        foreach (var h in history)
        {
            var titleMatch = h.Title.Contains(q, StringComparison.OrdinalIgnoreCase);
            var urlMatch = h.Url.Contains(q, StringComparison.OrdinalIgnoreCase);
            if (!titleMatch && !urlMatch) continue;
            var prefix = h.Title.StartsWith(q, StringComparison.OrdinalIgnoreCase) || h.Host.StartsWith(q, StringComparison.OrdinalIgnoreCase);
            var score = 40 + (prefix ? 35 : 0) + (titleMatch ? 8 : 0);
            if (seenUrls.Add(h.Url)) scored.Add(new("History", h.Title, h.Host, h.Url, score));
        }

        var ordered = scored.OrderByDescending(s => s.Score).ThenBy(s => s.Title, StringComparer.OrdinalIgnoreCase).Take(Math.Max(1, maxResults - 1)).ToList();
        var searchUrl = $"https://www.google.com/search?q={Uri.EscapeDataString(q)}";
        ordered.Add(new("Search", $"Search Google for “{q}”", searchUrl, searchUrl, 1));
        return ordered;
    }
}

internal sealed class JsDialogFloodGuard
{
    private readonly Queue<DateTimeOffset> _timestamps = new();
    private static readonly TimeSpan Window = TimeSpan.FromSeconds(10);

    internal bool IsSuppressed { get; private set; }

    internal bool RecordDialog(DateTimeOffset nowUtc)
    {
        while (_timestamps.Count > 0 && nowUtc - _timestamps.Peek() > Window)
        {
            _timestamps.Dequeue();
        }
        _timestamps.Enqueue(nowUtc);
        if (_timestamps.Count >= 3)
        {
            IsSuppressed = true;
            return true;
        }
        return false;
    }

    internal void Reset()
    {
        _timestamps.Clear();
        IsSuppressed = false;
    }
}

// ---------- 5. Unified Cross-System Perch Activity Feed (WD-PARITY-ACTIVITY) ----------

internal sealed record ActivityFeedItem(
    string System,
    string Glyph,
    string Title,
    string Subtitle,
    string Target,
    string AccentHex,
    long SortTicks);

internal static class UnifiedActivityAggregator
{
    internal static IReadOnlyList<ActivityFeedItem> BuildFeed(
        IReadOnlyList<DocumentState> docs,
        IReadOnlyList<BrowserHistoryItem> browserHistory,
        IReadOnlyList<VideoWatchHistoryEntry> videoHistory,
        string? activeProjectRoot = null,
        string? activeTrackTitle = null,
        string? activeTrackPath = null,
        int maxItems = 24)
    {
        var list = new List<ActivityFeedItem>();

        foreach (var d in docs.Take(12))
        {
            if (FileExclusionFilter.ShouldExclude(d.Source.Path)) continue;
            var ticks = DateTimeOffset.FromUnixTimeMilliseconds(d.LastOpened).UtcTicks;
            list.Add(new("Folio", "\uE8A5", d.Title, $"Folio · {d.PageLabel}", d.Source.Path, "#60A5FA", ticks));
        }

        foreach (var h in browserHistory.Take(12))
        {
            var ticks = DateTimeOffset.TryParse(h.VisitedUtc, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var dto)
                ? dto.UtcTicks
                : DateTimeOffset.UtcNow.UtcTicks;
            list.Add(new("Compass", "\uE774", h.Title, $"Compass · {h.Host}", h.Url, "#38BDF8", ticks));
        }

        foreach (var v in videoHistory.Take(10))
        {
            if (FileExclusionFilter.ShouldExclude(v.Path)) continue;
            var ticks = DateTimeOffset.TryParse(v.WatchedUtc, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var dto)
                ? dto.UtcTicks
                : DateTimeOffset.UtcNow.UtcTicks;
            list.Add(new("Lounge", "\uE714", v.Title, "Lounge Cinema · Video watched", v.Path, "#F472B6", ticks));
        }

        if (!string.IsNullOrWhiteSpace(activeTrackTitle) && !string.IsNullOrWhiteSpace(activeTrackPath) &&
            !FileExclusionFilter.ShouldExclude(activeTrackPath))
        {
            list.Add(new("LoungeMusic", "\uE8D6", activeTrackTitle, "Lounge Echo · Active track", activeTrackPath, "#EC4899", DateTimeOffset.UtcNow.UtcTicks));
        }

        if (!string.IsNullOrWhiteSpace(activeProjectRoot) && !FileExclusionFilter.ShouldExclude(activeProjectRoot))
        {
            var projName = Path.GetFileName(activeProjectRoot.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            if (string.IsNullOrEmpty(projName)) projName = activeProjectRoot;
            list.Add(new("Anvil", "\uE943", projName, $"Anvil Studio · {activeProjectRoot}", activeProjectRoot, "#34D399", DateTimeOffset.UtcNow.UtcTicks - 1));
        }

        return list
            .OrderByDescending(i => i.SortTicks)
            .Take(maxItems)
            .ToArray();
    }
}

// ---------- 6. AI Chat Markdown & PDF Exporter (WD-PARITY-AIPDF) ----------

internal static class AiChatExporter
{
    internal static string BuildMarkdown(IReadOnlyList<(string Role, string Timestamp, string Body)> messages)
    {
        var sb = new StringBuilder();
        sb.AppendLine("# Makaw AI Conversation");
        sb.AppendLine();
        sb.AppendLine($"*Exported {DateTime.Now:yyyy-MM-dd HH:mm}*");
        sb.AppendLine();
        foreach (var (role, timestamp, body) in messages)
        {
            sb.AppendLine($"## {role} ({timestamp})");
            sb.AppendLine();
            sb.AppendLine(body.Trim());
            sb.AppendLine();
        }
        return sb.ToString();
    }

    internal static void ExportPdf(string outputPath, IReadOnlyList<(string Role, string Timestamp, string Body)> messages)
    {
        var blocks = new List<PdfExportBlock>
        {
            new(PdfExportBlockKind.Paragraph, $"Exported {DateTime.Now:yyyy-MM-dd HH:mm}"),
        };

        foreach (var (role, timestamp, body) in messages)
        {
            blocks.Add(new(PdfExportBlockKind.Heading2, $"{role} ({timestamp})"));
            var lines = (body ?? "").Replace("\r\n", "\n").Split('\n');
            foreach (var raw in lines)
            {
                var line = raw.Trim();
                if (line.Length == 0) continue;
                if (line.StartsWith("### ", StringComparison.Ordinal))
                    blocks.Add(new(PdfExportBlockKind.Heading3, line[4..].Trim()));
                else if (line.StartsWith("## ", StringComparison.Ordinal))
                    blocks.Add(new(PdfExportBlockKind.Heading2, line[3..].Trim()));
                else if (line.StartsWith("# ", StringComparison.Ordinal))
                    blocks.Add(new(PdfExportBlockKind.Heading1, line[2..].Trim()));
                else if (line.StartsWith("- ", StringComparison.Ordinal) || line.StartsWith("* ", StringComparison.Ordinal))
                    blocks.Add(new(PdfExportBlockKind.ListItem, line[2..].Trim()));
                else if (line.StartsWith("> ", StringComparison.Ordinal))
                    blocks.Add(new(PdfExportBlockKind.Callout, line[2..].Trim()));
                else
                    blocks.Add(new(PdfExportBlockKind.Paragraph, line));
            }
        }

        SimplePdfExporter.ExportDocumentPdf(outputPath, "Makaw AI Conversation", blocks);
    }
}

// ---------- 7. Unified Settings Store (WD-PARITY-SETTINGS) ----------

internal sealed class MakawAppSettings
{
    // Appearance & Startup
    public string Theme { get; set; } = "System";
    public string StartupBehavior { get; set; } = "ResumeLast";
    public string DefaultWorkspace { get; set; } = "Home";
    public bool ShowBookmarksBar { get; set; } = true;

    // Compass Browser
    public string SearchEngine { get; set; } = "Google";
    public string CustomSearchUrl { get; set; } = "";
    public int DefaultZoomPercent { get; set; } = 100;
    public string DesktopSiteMode { get; set; } = "Desktop";
    public bool DevToolsEnabled { get; set; } = true;
    public bool ShowNewTabShortcuts { get; set; } = true;
    public bool ShowNewTabRecentHistory { get; set; } = true;
    public bool ShowNewTabDiscover { get; set; } = true;
    public bool HttpsOnlyMode { get; set; } = false;
    public bool DoNotTrack { get; set; } = true;
    public string SitePermissionDefault { get; set; } = "Ask";

    // Content Shield (aligned with Android ContentBlockerService)
    public bool ContentShieldEnabled { get; set; } = true;
    public bool BlockAds { get; set; } = true;
    public bool BlockTrackers { get; set; } = true;
    public bool BlockPopups { get; set; } = true;
    public bool BlockAnnoyances { get; set; } = true;
    public bool BlockMalware { get; set; } = true;
    public bool BlockClickjacking { get; set; } = true;
    public bool BlockTabnabbing { get; set; } = true;
    public bool BlockNotifications { get; set; } = true;
    public bool BlockDriveByDownloads { get; set; } = true;
    public List<string> ShieldPausedHosts { get; set; } = [];

    // Downloads
    public string DefaultDownloadFolder { get; set; } = "";
    public bool AskWhereToSave { get; set; } = false;
    public int DownloadBandwidthCapKBps { get; set; } = 0;
    public int DownloadSegments { get; set; } = 4;

    // Privacy Gate & Vault
    public int PrivacyGateTimeoutSeconds { get; set; } = 60;
    public bool AutoLockOnMinimize { get; set; } = true;
    public bool RequirePinForIncognito { get; set; } = true;

    // Media & AI
    public bool AutoFetchLyrics { get; set; } = true;
    public bool SaveLrcLyrics { get; set; } = true;
    public bool HideVaultInCinema { get; set; } = false;
    public string UpdateChannel { get; set; } = "Stable";
    public bool AutoCheckUpdates { get; set; } = true;
    public string AiEndpointUrl { get; set; } = "http://localhost:11434/v1/chat/completions";
    public string AiModel { get; set; } = "llama3.2";
}

internal sealed record PasswordGeneratorOptions(
    int Length = 20,
    bool Upper = true,
    bool Lower = true,
    bool Digits = true,
    bool Symbols = true,
    bool ExcludeAmbiguous = true);

internal sealed record PasswordHealthAuditReport(
    int TotalCount,
    int HealthScore,
    int WeakCount,
    int ShortCount,
    int ReusedCount,
    int InsecureHttpCount,
    IReadOnlyList<string> WeakIds,
    IReadOnlyList<string> ReusedIds,
    string Summary);

internal static class PasswordGeneratorService
{
    private const string AmbiguousChars = "Il1O0o";
    private const string UpperPool = "ABCDEFGHJKLMNPQRSTUVWXYZ";
    private const string UpperAll = "ABCDEFGHIJKLMNOPQRSTUVWXYZ";
    private const string LowerPool = "abcdefghijkmnpqrstuvwxyz";
    private const string LowerAll = "abcdefghijklmnopqrstuvwxyz";
    private const string DigitPool = "23456789";
    private const string DigitAll = "0123456789";
    private const string SymbolPool = "!@#$%^&*-_+=?";

    internal static string Generate(PasswordGeneratorOptions? options = null)
    {
        var opt = options ?? new PasswordGeneratorOptions();
        var length = Math.Clamp(opt.Length, 8, 64);

        var pools = new List<string>();
        if (opt.Upper) pools.Add(opt.ExcludeAmbiguous ? UpperPool : UpperAll);
        if (opt.Lower) pools.Add(opt.ExcludeAmbiguous ? LowerPool : LowerAll);
        if (opt.Digits) pools.Add(opt.ExcludeAmbiguous ? DigitPool : DigitAll);
        if (opt.Symbols) pools.Add(SymbolPool);
        if (pools.Count == 0)
        {
            pools.Add(LowerPool);
            pools.Add(DigitPool);
        }

        var combined = string.Concat(pools);
        if (opt.ExcludeAmbiguous)
        {
            combined = new string(combined.Where(c => !AmbiguousChars.Contains(c)).ToArray());
        }

        var chars = new List<char>(length);
        foreach (var pool in pools)
        {
            if (chars.Count >= length) break;
            chars.Add(pool[RandomNumberGenerator.GetInt32(pool.Length)]);
        }
        while (chars.Count < length)
        {
            chars.Add(combined[RandomNumberGenerator.GetInt32(combined.Length)]);
        }

        for (var i = chars.Count - 1; i > 0; i--)
        {
            var j = RandomNumberGenerator.GetInt32(i + 1);
            (chars[i], chars[j]) = (chars[j], chars[i]);
        }

        return new string(chars.ToArray());
    }

    internal static double EstimateEntropyBits(string password)
    {
        if (string.IsNullOrEmpty(password)) return 0;
        var charset = 0;
        if (password.Any(char.IsUpper)) charset += 26;
        if (password.Any(char.IsLower)) charset += 26;
        if (password.Any(char.IsDigit)) charset += 10;
        if (password.Any(c => !char.IsLetterOrDigit(c))) charset += 24;
        if (charset <= 1) charset = 10;
        return Math.Round(password.Length * Math.Log2(charset), 1);
    }

    internal static (string Label, int Score) ClassifyStrength(string password)
    {
        if (string.IsNullOrEmpty(password) || password.Length < 8) return ("Weak", 1);
        var classes = 0;
        if (password.Any(char.IsUpper)) classes++;
        if (password.Any(char.IsLower)) classes++;
        if (password.Any(char.IsDigit)) classes++;
        if (password.Any(c => !char.IsLetterOrDigit(c))) classes++;

        if (password.Length < 12 || classes < 3) return ("Fair", 2);
        if (password.Length >= 16 && classes >= 3) return ("Very Strong", 4);
        return ("Strong", 3);
    }
}

internal static class MakawSettingsStore
{
    private static string SettingsPath(string profile) => Path.Combine(profile, "makaw-settings.json");

    internal static MakawAppSettings Read(string profile)
    {
        if (string.IsNullOrWhiteSpace(profile)) return new MakawAppSettings();
        try
        {
            var path = SettingsPath(profile);
            if (File.Exists(path))
            {
                return JsonSerializer.Deserialize<MakawAppSettings>(File.ReadAllText(path)) ?? new MakawAppSettings();
            }
        }
        catch { }
        return new MakawAppSettings();
    }

    internal static void Save(string profile, MakawAppSettings settings)
    {
        if (string.IsNullOrWhiteSpace(profile)) return;
        Directory.CreateDirectory(profile);
        var path = SettingsPath(profile);
        var tmp = Path.Combine(profile, $".settings-{Guid.NewGuid():N}.tmp");
        File.WriteAllText(tmp, JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true }));
        File.Move(tmp, path, overwrite: true);
    }

    internal static void ExportSettingsJson(string profile, string outputPath)
    {
        var current = Read(profile);
        var dir = Path.GetDirectoryName(outputPath);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(outputPath, JsonSerializer.Serialize(current, new JsonSerializerOptions { WriteIndented = true }));
    }

    internal static MakawAppSettings ImportSettingsJson(string profile, string inputPath)
    {
        var parsed = JsonSerializer.Deserialize<MakawAppSettings>(File.ReadAllText(inputPath))
            ?? throw new InvalidDataException("Invalid settings JSON file.");
        parsed.ShieldPausedHosts ??= [];
        Save(profile, parsed);
        return parsed;
    }

    internal static MakawAppSettings ResetSettings(string profile)
    {
        var defaults = new MakawAppSettings();
        Save(profile, defaults);
        return defaults;
    }
}
