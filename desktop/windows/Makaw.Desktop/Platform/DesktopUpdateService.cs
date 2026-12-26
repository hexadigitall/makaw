using System.Net;
using System.Net.Http.Headers;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record DesktopUpdateInfo(
    string Tag,
    Version Version,
    string ReleaseNotes,
    string? AssetName,
    string? DownloadUrl,
    string? ChecksumUrl,
    string ReleasePageUrl);

internal enum DesktopUpdateStatus
{
    UpToDate,
    Available,
    Error,
}

internal sealed record DesktopUpdateCheckResult(
    DesktopUpdateStatus Status,
    Version CurrentVersion,
    DesktopUpdateInfo? Update = null,
    string? ErrorMessage = null);

/// <summary>
/// Checks GitHub Releases strictly on the isolated <c>windows-v*</c> tag channel
/// (ignoring Android <c>v*</c> releases) and safely stages verified update packages.
/// </summary>
internal static class DesktopUpdateService
{
    private const string ReleasesApiUrl = "https://api.github.com/repos/hexadigitall/makaw/releases?per_page=15";
    private const string ReleasesAtomUrl = "https://github.com/hexadigitall/makaw/releases.atom";
    internal const string ReleasesPageUrl = "https://github.com/hexadigitall/makaw/releases";

    private static readonly Regex WindowsTagPattern = new(
        @"^windows-v(\d+)\.(\d+)\.(\d+)$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Compiled);

    private static readonly HttpClient Http = CreateHttpClient();

    private static HttpClient CreateHttpClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("Makaw-Desktop", "1.0.0"));
        client.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/vnd.github+json"));
        return client;
    }

    internal static Version CurrentVersion
    {
        get
        {
            var raw = Assembly.GetExecutingAssembly().GetName().Version;
            if (raw is null) return new Version(1, 0, 0);
            return new Version(Math.Max(0, raw.Major), Math.Max(0, raw.Minor), Math.Max(0, raw.Build));
        }
    }

    internal static async Task<DesktopUpdateCheckResult> CheckForUpdateAsync(CancellationToken token, bool includePrerelease = false)
    {
        var current = CurrentVersion;

        var overrideUrl = Environment.GetEnvironmentVariable("MAKAW_UPDATE_FEED_URL");
        if (!string.IsNullOrWhiteSpace(overrideUrl))
        {
            if (!Uri.TryCreate(overrideUrl.Trim(), UriKind.Absolute, out var feedUri) ||
                !IsAllowedUri(feedUri))
            {
                return new DesktopUpdateCheckResult(DesktopUpdateStatus.Error, current,
                    ErrorMessage: "Invalid MAKAW_UPDATE_FEED_URL.");
            }
            return await CheckJsonFeedAsync(feedUri, current, token, includePrerelease);
        }

        var apiUri = new Uri(ReleasesApiUrl);
        var apiResult = await CheckJsonFeedAsync(apiUri, current, token, includePrerelease);
        if (apiResult.Status != DesktopUpdateStatus.Error)
        {
            return apiResult;
        }

        // Fall back to the unauthenticated Atom feed when GitHub REST API is rate-limited or unreachable.
        return await CheckAtomFeedAsync(current, token);
    }

    internal static async Task<string> DownloadUpdateAsync(
        DesktopUpdateInfo info,
        string updatesDirectory,
        IProgress<double>? progress,
        CancellationToken token)
    {
        if (string.IsNullOrWhiteSpace(info.DownloadUrl) ||
            !Uri.TryCreate(info.DownloadUrl, UriKind.Absolute, out var downloadUri) ||
            !IsAllowedUri(downloadUri))
        {
            throw new InvalidOperationException("Update asset URL is missing or unsupported.");
        }

        var rawName = string.IsNullOrWhiteSpace(info.AssetName)
            ? Path.GetFileName(downloadUri.LocalPath)
            : Path.GetFileName(info.AssetName);
        if (string.IsNullOrWhiteSpace(rawName) || FileExclusionFilter.ShouldExclude(rawName))
        {
            throw new InvalidOperationException("Update asset filename is not safe.");
        }

        Directory.CreateDirectory(updatesDirectory);
        var finalPath = Path.Combine(updatesDirectory, rawName);
        var partPath = Path.Combine(updatesDirectory, $"{rawName}.{Guid.NewGuid():N}.part");

        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, downloadUri);
            using var resp = await Http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, token);
            resp.EnsureSuccessStatusCode();

            var totalBytes = resp.Content.Headers.ContentLength ?? -1L;
            string actualSha256;
            await using (var remoteStream = await resp.Content.ReadAsStreamAsync(token))
            await using (var fileStream = new FileStream(partPath, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, true))
            using (var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256))
            {
                var buffer = new byte[81920];
                long readTotal = 0;
                int read;
                while ((read = await remoteStream.ReadAsync(buffer, token)) > 0)
                {
                    await fileStream.WriteAsync(buffer.AsMemory(0, read), token);
                    sha.AppendData(buffer, 0, read);
                    readTotal += read;
                    if (totalBytes > 0)
                    {
                        progress?.Report(Math.Clamp((double)readTotal / totalBytes, 0, 1));
                    }
                }
                actualSha256 = Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant();
            }

            if (!string.IsNullOrWhiteSpace(info.ChecksumUrl) &&
                Uri.TryCreate(info.ChecksumUrl, UriKind.Absolute, out var checksumUri) &&
                IsAllowedUri(checksumUri))
            {
                await VerifyChecksumAsync(checksumUri, rawName, actualSha256, token);
            }

            File.Move(partPath, finalPath, overwrite: true);
            progress?.Report(1.0);
            return finalPath;
        }
        catch
        {
            TryDeleteFile(partPath);
            throw;
        }
    }

    private static async Task VerifyChecksumAsync(Uri checksumUri, string assetName, string actualSha256, CancellationToken token)
    {
        var text = await Http.GetStringAsync(checksumUri, token);
        foreach (var rawLine in text.Split('\n'))
        {
            var line = rawLine.Trim();
            if (line.Length < 65) continue;
            var parts = line.Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length < 2) continue;
            var expectedHash = parts[0].Trim().ToLowerInvariant();
            var entryName = Path.GetFileName(parts[^1].Trim().TrimStart('*'));
            if (!string.Equals(entryName, assetName, StringComparison.OrdinalIgnoreCase)) continue;
            if (expectedHash.Length == 64 && !string.Equals(expectedHash, actualSha256, StringComparison.Ordinal))
            {
                throw new InvalidDataException($"SHA-256 verification failed for {assetName}.");
            }
            return;
        }
    }

    private static async Task<DesktopUpdateCheckResult> CheckJsonFeedAsync(Uri uri, Version current, CancellationToken token, bool includePrerelease = false)
    {
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(token);
            cts.CancelAfter(TimeSpan.FromSeconds(10));
            using var resp = await Http.GetAsync(uri, cts.Token);
            if (resp.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests)
            {
                return new DesktopUpdateCheckResult(DesktopUpdateStatus.Error, current,
                    ErrorMessage: $"GitHub API rate-limited (HTTP {(int)resp.StatusCode}).");
            }
            if (!resp.IsSuccessStatusCode)
            {
                return new DesktopUpdateCheckResult(DesktopUpdateStatus.Error, current,
                    ErrorMessage: $"Update check failed (HTTP {(int)resp.StatusCode}).");
            }

            await using var stream = await resp.Content.ReadAsStreamAsync(cts.Token);
            using var doc = await JsonDocument.ParseAsync(stream, cancellationToken: cts.Token);

            DesktopUpdateInfo? best = null;
            if (doc.RootElement.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in doc.RootElement.EnumerateArray())
                {
                    if (TryParseRelease(item, includePrerelease) is { } parsed &&
                        (best is null || parsed.Version > best.Version))
                    {
                        best = parsed;
                    }
                }
            }
            else if (doc.RootElement.ValueKind == JsonValueKind.Object)
            {
                best = TryParseRelease(doc.RootElement, includePrerelease);
            }

            if (best is not null && best.Version > current)
            {
                return new DesktopUpdateCheckResult(DesktopUpdateStatus.Available, current, best);
            }

            return new DesktopUpdateCheckResult(DesktopUpdateStatus.UpToDate, current, best);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or JsonException)
        {
            return new DesktopUpdateCheckResult(DesktopUpdateStatus.Error, current,
                ErrorMessage: "Unable to reach the Windows update feed right now.");
        }
    }

    private static async Task<DesktopUpdateCheckResult> CheckAtomFeedAsync(Version current, CancellationToken token)
    {
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(token);
            cts.CancelAfter(TimeSpan.FromSeconds(12));
            var xmlText = await Http.GetStringAsync(ReleasesAtomUrl, cts.Token);
            var doc = XDocument.Parse(xmlText);
            XNamespace atom = "http://www.w3.org/2005/Atom";

            DesktopUpdateInfo? best = null;
            foreach (var entry in doc.Descendants(atom + "entry"))
            {
                var href = entry.Elements(atom + "link")
                    .Select(l => l.Attribute("href")?.Value)
                    .FirstOrDefault(h => !string.IsNullOrEmpty(h));
                if (string.IsNullOrEmpty(href)) continue;

                var idx = href.IndexOf("/releases/tag/", StringComparison.OrdinalIgnoreCase);
                if (idx < 0) continue;
                var tag = Uri.UnescapeDataString(href[(idx + "/releases/tag/".Length)..].Split('?')[0].Trim('/'));
                if (!TryParseWindowsTag(tag, out var version)) continue;

                if (best is null || version > best.Version)
                {
                    var shortVer = $"{version.Major}.{version.Minor}.{version.Build}";
                    var msixName = $"Makaw-{shortVer}-x64.msix";
                    var downloadUrl = $"https://github.com/hexadigitall/makaw/releases/download/{tag}/{msixName}";
                    var checksumUrl = $"https://github.com/hexadigitall/makaw/releases/download/{tag}/SHA256.txt";
                    best = new DesktopUpdateInfo(
                        tag,
                        version,
                        $"Makaw Windows {shortVer} is available on GitHub Releases.",
                        msixName,
                        downloadUrl,
                        checksumUrl,
                        href);
                }
            }

            if (best is not null && best.Version > current)
            {
                return new DesktopUpdateCheckResult(DesktopUpdateStatus.Available, current, best);
            }

            return new DesktopUpdateCheckResult(DesktopUpdateStatus.UpToDate, current, best);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Xml.XmlException)
        {
            return new DesktopUpdateCheckResult(DesktopUpdateStatus.Error, current,
                ErrorMessage: "Unable to reach GitHub Releases. Check your network connection and try again.");
        }
    }

    private static DesktopUpdateInfo? TryParseRelease(JsonElement item, bool includePrerelease = false)
    {
        if (item.ValueKind != JsonValueKind.Object) return null;
        if (item.TryGetProperty("draft", out var draft) && draft.ValueKind == JsonValueKind.True) return null;
        if (!includePrerelease && item.TryGetProperty("prerelease", out var pre) && pre.ValueKind == JsonValueKind.True) return null;

        var tag = item.TryGetProperty("tag_name", out var tagEl) ? tagEl.GetString() : null;
        if (string.IsNullOrWhiteSpace(tag) || !TryParseWindowsTag(tag, out var version)) return null;

        var body = item.TryGetProperty("body", out var bodyEl) ? bodyEl.GetString() ?? "" : "";
        var htmlUrl = item.TryGetProperty("html_url", out var htmlEl) && !string.IsNullOrWhiteSpace(htmlEl.GetString())
            ? htmlEl.GetString()!
            : ReleasesPageUrl;

        string? msixName = null;
        string? msixUrl = null;
        string? portableZipName = null;
        string? portableZipUrl = null;
        string? fallbackZipName = null;
        string? fallbackZipUrl = null;
        string? checksumUrl = null;

        if (item.TryGetProperty("assets", out var assets) && assets.ValueKind == JsonValueKind.Array)
        {
            foreach (var asset in assets.EnumerateArray())
            {
                var name = asset.TryGetProperty("name", out var nameEl) ? nameEl.GetString() : null;
                var url = asset.TryGetProperty("browser_download_url", out var urlEl) ? urlEl.GetString() : null;
                if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(url)) continue;

                if (name.Equals("SHA256.txt", StringComparison.OrdinalIgnoreCase))
                {
                    checksumUrl = url;
                }
                else if (name.EndsWith(".msix", StringComparison.OrdinalIgnoreCase) &&
                         name.Contains("x64", StringComparison.OrdinalIgnoreCase))
                {
                    msixName ??= name;
                    msixUrl ??= url;
                }
                else if (name.EndsWith("win-x64-portable.zip", StringComparison.OrdinalIgnoreCase))
                {
                    portableZipName ??= name;
                    portableZipUrl ??= url;
                }
                else if (name.EndsWith(".zip", StringComparison.OrdinalIgnoreCase) &&
                         name.Contains("win", StringComparison.OrdinalIgnoreCase))
                {
                    fallbackZipName ??= name;
                    fallbackZipUrl ??= url;
                }
            }
        }

        var chosenName = msixName ?? portableZipName ?? fallbackZipName;
        var chosenUrl = msixUrl ?? portableZipUrl ?? fallbackZipUrl;
        return new DesktopUpdateInfo(tag, version, body, chosenName, chosenUrl, checksumUrl, htmlUrl);
    }

    internal static bool TryParseWindowsTag(string tag, out Version version)
    {
        var m = WindowsTagPattern.Match(tag.Trim());
        if (m.Success &&
            int.TryParse(m.Groups[1].Value, out var major) &&
            int.TryParse(m.Groups[2].Value, out var minor) &&
            int.TryParse(m.Groups[3].Value, out var patch))
        {
            version = new Version(major, minor, patch);
            return true;
        }
        version = new Version(0, 0, 0);
        return false;
    }

    private static bool IsAllowedUri(Uri uri) =>
        uri.Scheme == Uri.UriSchemeHttps ||
        (uri.Scheme == Uri.UriSchemeHttp && uri.IsLoopback);

    private static void TryDeleteFile(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch { }
    }
}
