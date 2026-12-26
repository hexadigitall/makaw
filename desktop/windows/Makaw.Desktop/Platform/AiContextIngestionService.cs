using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Ingests files (docs, spreadsheets, decks, code, images), HTTP/GitHub links,
/// and local code repositories read-only for Makaw AI grounded chat.
/// Reuses Makaw's native readers (<see cref="DocumentAiSourceLoader"/>,
/// <see cref="XlsxWorkbookReader"/>, <see cref="PptxDeckReader"/>, <see cref="WindowsOcrService"/>).
/// </summary>
internal static partial class AiContextIngestionService
{
    private const int MaxTextChars = 42_000;
    private const int MaxLinkTextChars = 28_000;
    private const int MaxHttpDownloadBytes = 1_500_000;
    private const long MaxImageInlineBytes = 4 * 1024 * 1024;
    private const int MaxRepoTreeEntries = 240;

    private static readonly HttpClient LinkHttp = CreateLinkClient();

    private static readonly HashSet<string> SkippedRepoDirs = new(StringComparer.OrdinalIgnoreCase)
    {
        ".git", ".svn", ".hg", "bin", "obj", "node_modules", ".vs", ".idea",
        "dist", "build", "out", "__pycache__", "packages", "target", ".venv", "venv",
        ".gradle", ".next", ".nuxt", "coverage"
    };

    private static readonly HashSet<string> PriorityRepoFiles = new(StringComparer.OrdinalIgnoreCase)
    {
        "README.md", "README.txt", "README", "package.json", "pyproject.toml",
        "requirements.txt", "Cargo.toml", "go.mod", "pom.xml", "build.gradle",
        "CMakeLists.txt", "Makefile", "Dockerfile", "docker-compose.yml", ".gitignore"
    };

    private static readonly HashSet<string> CodeAndTextExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".cs", ".xaml", ".razor", ".fs", ".vb", ".c", ".cpp", ".h", ".hpp",
        ".py", ".js", ".jsx", ".ts", ".tsx", ".mjs", ".cjs", ".vue", ".svelte",
        ".html", ".htm", ".css", ".scss", ".less", ".xml", ".svg", ".json", ".jsonc",
        ".yaml", ".yml", ".toml", ".ini", ".cfg", ".conf", ".env.example", ".props", ".targets",
        ".csproj", ".sln", ".slnx", ".fsproj", ".java", ".kt", ".kts", ".scala", ".go", ".rs",
        ".rb", ".php", ".swift", ".dart", ".r", ".sql", ".sh", ".bash", ".zsh", ".ps1", ".psm1",
        ".bat", ".cmd", ".tex", ".latex", ".bib", ".md", ".markdown", ".txt", ".csv", ".tsv", ".log", ".graphql"
    };

    private static HttpClient CreateLinkClient()
    {
        var handler = new HttpClientHandler
        {
            AllowAutoRedirect = true,
            AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate | DecompressionMethods.Brotli,
        };
        var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(15) };
        client.DefaultRequestHeaders.UserAgent.Clear();
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("MakawDesktop", "3.15"));
        client.DefaultRequestHeaders.Accept.ParseAdd("text/html,application/json,text/plain,application/xhtml+xml;q=0.9,*/*;q=0.5");
        return client;
    }

    internal static async Task<AiAttachmentRecord> LoadFileAsync(string path, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            throw new FileNotFoundException("Selected file does not exist.", path);

        var fileName = Path.GetFileName(path);
        if (FileExclusionFilter.ShouldExclude(fileName))
            throw new ReaderException("This file is excluded by Makaw’s privacy rules.");

        var ext = Path.GetExtension(path).ToLowerInvariant();
        var dir = Path.GetDirectoryName(path) ?? ".";
        var id = Guid.NewGuid().ToString("N")[..8];

        if (ext is ".png" or ".jpg" or ".jpeg" or ".webp" or ".bmp" or ".gif")
        {
            var bytes = await Task.Run(() =>
            {
                using var s = LocalMusicFile.OpenReadShared(dir, path);
                using var ms = new MemoryStream();
                s.CopyTo(ms);
                return ms.ToArray();
            }, ct);

            string? dataUri = null;
            if (bytes.Length > 0 && bytes.Length <= MaxImageInlineBytes)
            {
                var mime = ext switch
                {
                    ".jpg" or ".jpeg" => "image/jpeg",
                    ".webp" => "image/webp",
                    ".bmp" => "image/bmp",
                    ".gif" => "image/gif",
                    _ => "image/png",
                };
                dataUri = $"data:{mime};base64,{Convert.ToBase64String(bytes)}";
            }

            var ocrText = "";
            if (WindowsOcrService.IsAvailable(out _))
            {
                try { ocrText = (await WindowsOcrService.RecognizeImageFileAsync(path, ct)).Text.Trim(); }
                catch (OperationCanceledException) { throw; }
                catch { }
            }

            var ctx = string.IsNullOrWhiteSpace(ocrText)
                ? $"Attached image '{fileName}' ({bytes.Length:N0} bytes)."
                : $"Attached image '{fileName}' ({bytes.Length:N0} bytes).\n[OCR Text Extracted from Image]\n{ocrText}";
            return new AiAttachmentRecord(id, "image", fileName, path, ctx, dataUri);
        }

        if (ext is ".xlsx" or ".xlsm")
        {
            var md = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.OpenReadShared(dir, path);
                var wb = XlsxWorkbookReader.Read(fileName, stream, ct);
                var sb = new StringBuilder();
                foreach (var sheet in wb.Sheets.Take(6))
                {
                    sb.AppendLine($"### Sheet: {sheet.Name} ({sheet.RowCount} rows × {sheet.ColumnCount} cols)");
                    var maxR = Math.Min(sheet.RowCount, 120);
                    var maxC = Math.Min(sheet.ColumnCount, 20);
                    if (maxR == 0 || maxC == 0) { sb.AppendLine("(Empty sheet)"); continue; }

                    for (var r = 1; r <= maxR; r++)
                    {
                        var cells = new List<string>(maxC);
                        for (var c = 1; c <= maxC; c++)
                        {
                            var val = sheet.ReadFormula(r, c) ?? sheet.ReadCell(r, c) ?? "";
                            cells.Add(val.Replace("|", "\\|").Replace("\r", " ").Replace("\n", " ").Trim());
                        }
                        sb.Append("| ").Append(string.Join(" | ", cells)).AppendLine(" |");
                        if (r == 1)
                        {
                            sb.Append("| ").Append(string.Join(" | ", Enumerable.Repeat("---", maxC))).AppendLine(" |");
                        }
                    }
                    sb.AppendLine();
                }
                return ClipText(sb.ToString(), MaxTextChars);
            }, ct);
            return new AiAttachmentRecord(id, "file", fileName, path, md);
        }

        if (ext is ".pptx" or ".pptm")
        {
            var md = await Task.Run(() =>
            {
                using var stream = LocalMusicFile.OpenReadShared(dir, path);
                var deck = PptxDeckReader.Read(fileName, stream, ct);
                var sb = new StringBuilder();
                for (var i = 0; i < deck.Slides.Count; i++)
                {
                    var s = deck.Slides[i];
                    sb.AppendLine($"### Slide {i + 1}: {(string.IsNullOrWhiteSpace(s.Title) ? "Untitled" : s.Title)}");
                    if (!string.IsNullOrWhiteSpace(s.Body)) sb.AppendLine(s.Body.Trim());
                    if (!string.IsNullOrWhiteSpace(s.RightColumn)) sb.AppendLine(s.RightColumn.Trim());
                    if (!string.IsNullOrWhiteSpace(s.Notes)) sb.AppendLine($"*Speaker notes:* {s.Notes.Trim()}");
                    sb.AppendLine();
                }
                return ClipText(sb.ToString(), MaxTextChars);
            }, ct);
            return new AiAttachmentRecord(id, "file", fileName, path, md);
        }

        if (ext is ".docx" or ".docm" or ".dotx" or ".dotm" or ".pdf" or ".odt" or ".fodt" or ".ott" or ".rtf" or ".doc")
        {
            var imgs = new Dictionary<string, byte[]>(StringComparer.OrdinalIgnoreCase);
            var (text, _) = await DocumentAiSourceLoader.ReadFileAsTextForAiAsync(path, 1, imgs, ct);
            var clipped = ClipText(text, MaxTextChars);
            if (string.IsNullOrWhiteSpace(clipped))
                clipped = $"(Attached file {fileName} had no extractable text.)";
            return new AiAttachmentRecord(id, "file", fileName, path, clipped);
        }

        var rawText = await Task.Run(() =>
        {
            using var stream = LocalMusicFile.OpenReadShared(dir, path);
            using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
            var buf = new char[MaxTextChars + 1];
            var read = sr.ReadBlock(buf, 0, buf.Length);
            var content = new string(buf, 0, read);
            if (content.Length > MaxTextChars)
                content = $"{content[..MaxTextChars]}\n\n[…truncated at {MaxTextChars:N0} chars…]";
            var lang = ext.TrimStart('.');
            return lang.Length > 0 && ext is not ".txt" and not ".md" and not ".markdown"
                ? $"```{lang}\n{content}\n```"
                : content;
        }, ct);

        return new AiAttachmentRecord(id, "file", fileName, path, rawText);
    }

    internal static async Task<AiAttachmentRecord> LoadLinkAsync(string rawUrl, CancellationToken ct)
    {
        var candidate = (rawUrl ?? "").Trim();
        if (candidate.Length == 0)
            throw new InvalidOperationException("Enter a URL starting with https:// or http://.");
        if (!candidate.Contains("://", StringComparison.Ordinal))
            candidate = "https://" + candidate;
        if (!Uri.TryCreate(candidate, UriKind.Absolute, out var uri) ||
            (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) ||
            uri.IsLoopback)
        {
            throw new InvalidOperationException("Only public http:// or https:// web links are supported.");
        }

        var id = Guid.NewGuid().ToString("N")[..8];
        if (string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase))
        {
            var gh = await TryLoadGitHubRepoAsync(uri, ct);
            if (gh is not null)
                return gh with { Id = id };
        }

        using var resp = await LinkHttp.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, ct);
        resp.EnsureSuccessStatusCode();
        var raw = await ReadBoundedStringAsync(resp.Content, MaxHttpDownloadBytes, ct);
        var mediaType = resp.Content.Headers.ContentType?.MediaType ?? "";
        string label = uri.Host;
        string extracted;

        if (mediaType.Contains("html", StringComparison.OrdinalIgnoreCase) || raw.Contains("<html", StringComparison.OrdinalIgnoreCase))
        {
            var titleMatch = Regex.Match(raw, @"<title[^>]*>([\s\S]*?)</title>", RegexOptions.IgnoreCase);
            if (titleMatch.Success)
            {
                var t = WebUtility.HtmlDecode(Regex.Replace(titleMatch.Groups[1].Value, @"\s+", " ")).Trim();
                if (t.Length > 0) label = t.Length > 60 ? t[..60] + "…" : t;
            }
            extracted = HtmlToReadableText(raw);
        }
        else
        {
            extracted = raw;
        }

        extracted = ClipText(extracted, MaxLinkTextChars);
        if (string.IsNullOrWhiteSpace(extracted))
            extracted = $"URL fetched ({uri}), no readable text extracted.";
        return new AiAttachmentRecord(id, "link", label, uri.ToString(), $"Source URL: {uri}\n\n{extracted}");
    }

    internal static async Task<AiAttachmentRecord> LoadRepoFolderAsync(string folderPath, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(folderPath) || !Directory.Exists(folderPath))
            throw new DirectoryNotFoundException("Selected repository folder does not exist.");

        return await Task.Run(() =>
        {
            var rootInfo = new DirectoryInfo(folderPath);
            var files = new List<FileInfo>();
            var stack = new Stack<DirectoryInfo>();
            stack.Push(rootInfo);

            while (stack.Count > 0 && files.Count < 1500)
            {
                ct.ThrowIfCancellationRequested();
                var dir = stack.Pop();
                IEnumerable<DirectoryInfo> subdirs;
                try { subdirs = dir.EnumerateDirectories(); }
                catch { continue; }

                foreach (var sub in subdirs)
                {
                    if ((sub.Attributes & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0)
                        continue;
                    if (SkippedRepoDirs.Contains(sub.Name)) continue;
                    stack.Push(sub);
                }

                IEnumerable<FileInfo> dirFiles;
                try { dirFiles = dir.EnumerateFiles(); }
                catch { continue; }

                foreach (var f in dirFiles)
                {
                    if ((f.Attributes & (FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint)) != 0)
                        continue;
                    if (FileExclusionFilter.ShouldExclude(f.Name)) continue;
                    files.Add(f);
                }
            }

            var rels = files
                .Select(f => (File: f, Rel: Path.GetRelativePath(rootInfo.FullName, f.FullName).Replace('\\', '/')))
                .OrderBy(x => x.Rel, StringComparer.OrdinalIgnoreCase)
                .ToList();

            var sb = new StringBuilder();
            sb.AppendLine($"### Repository: {rootInfo.Name} ({rels.Count} files indexed)");
            sb.AppendLine("```text");
            foreach (var x in rels.Take(MaxRepoTreeEntries))
                sb.AppendLine(x.Rel);
            if (rels.Count > MaxRepoTreeEntries)
                sb.AppendLine($"... (+{rels.Count - MaxRepoTreeEntries} more files)");
            sb.AppendLine("```");

            var orderedContent = rels
                .Where(x => PriorityRepoFiles.Contains(x.File.Name) ||
                            x.File.Extension.Equals(".csproj", StringComparison.OrdinalIgnoreCase) ||
                            x.File.Extension.Equals(".sln", StringComparison.OrdinalIgnoreCase) ||
                            CodeAndTextExtensions.Contains(x.File.Extension))
                .OrderByDescending(x => PriorityRepoFiles.Contains(x.File.Name) ||
                                        x.File.Extension.Equals(".csproj", StringComparison.OrdinalIgnoreCase) ||
                                        x.File.Extension.Equals(".sln", StringComparison.OrdinalIgnoreCase))
                .ThenBy(x => x.File.Length)
                .ToList();

            var remaining = MaxTextChars - sb.Length;
            foreach (var item in orderedContent)
            {
                ct.ThrowIfCancellationRequested();
                if (remaining < 400) break;
                if (item.File.Length > 128_000) continue;
                try
                {
                    using var stream = LocalMusicFile.OpenReadShared(item.File.DirectoryName ?? rootInfo.FullName, item.File.FullName);
                    using var sr = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
                    var slice = Math.Min(remaining - 120, 6_000);
                    var buf = new char[slice];
                    var read = sr.ReadBlock(buf, 0, buf.Length);
                    if (read <= 0) continue;
                    var text = new string(buf, 0, read);
                    if (text.Contains('\0')) continue;
                    var lang = item.File.Extension.TrimStart('.');
                    var block = $"\n#### File: `{item.Rel}`\n```{lang}\n{text}\n```\n";
                    sb.Append(block);
                    remaining -= block.Length;
                }
                catch { }
            }

            var id = Guid.NewGuid().ToString("N")[..8];
            return new AiAttachmentRecord(
                id,
                "repo",
                $"{rootInfo.Name} ({rels.Count} files)",
                rootInfo.FullName,
                ClipText(sb.ToString(), MaxTextChars));
        }, ct);
    }

    private static async Task<AiAttachmentRecord?> TryLoadGitHubRepoAsync(Uri uri, CancellationToken ct)
    {
        var segs = uri.AbsolutePath.Trim('/').Split('/', StringSplitOptions.RemoveEmptyEntries);
        if (segs.Length < 2) return null;
        var owner = segs[0];
        var repo = segs[1].EndsWith(".git", StringComparison.OrdinalIgnoreCase) ? segs[1][..^4] : segs[1];

        try
        {
            if (segs.Length >= 5 && segs[2] == "blob")
            {
                var branch = segs[3];
                var filePath = string.Join('/', segs.Skip(4));
                var rawUrl = $"https://raw.githubusercontent.com/{owner}/{repo}/{branch}/{filePath}";
                using var r = await LinkHttp.GetAsync(rawUrl, HttpCompletionOption.ResponseHeadersRead, ct);
                if (r.IsSuccessStatusCode)
                {
                    var text = ClipText(await ReadBoundedStringAsync(r.Content, MaxHttpDownloadBytes, ct), MaxLinkTextChars);
                    var ext = Path.GetExtension(filePath).TrimStart('.');
                    return new AiAttachmentRecord("", "link", $"{owner}/{repo}: {Path.GetFileName(filePath)}", uri.ToString(), $"GitHub file `{filePath}` ({uri}):\n```{ext}\n{text}\n```");
                }
            }

            using var metaResp = await LinkHttp.GetAsync($"https://api.github.com/repos/{owner}/{repo}", ct);
            var sb = new StringBuilder();
            if (metaResp.IsSuccessStatusCode)
            {
                var json = await ReadBoundedStringAsync(metaResp.Content, 200_000, ct);
                using var doc = JsonDocument.Parse(json);
                var root = doc.RootElement;
                var desc = root.TryGetProperty("description", out var d) ? d.GetString() : "";
                var lang = root.TryGetProperty("language", out var l) ? l.GetString() : "";
                var branch = root.TryGetProperty("default_branch", out var b) ? b.GetString() : "main";
                sb.AppendLine($"### GitHub Repository: {owner}/{repo}");
                if (!string.IsNullOrWhiteSpace(desc)) sb.AppendLine($"Description: {desc}");
                if (!string.IsNullOrWhiteSpace(lang)) sb.AppendLine($"Primary language: {lang}");
                sb.AppendLine($"URL: {uri}");

                foreach (var readmeName in new[] { "README.md", "readme.md", "README.txt" })
                {
                    using var rmResp = await LinkHttp.GetAsync($"https://raw.githubusercontent.com/{owner}/{repo}/{branch}/{readmeName}", ct);
                    if (rmResp.IsSuccessStatusCode)
                    {
                        var rm = ClipText(await ReadBoundedStringAsync(rmResp.Content, MaxHttpDownloadBytes, ct), MaxLinkTextChars - 500);
                        sb.AppendLine().AppendLine($"#### {readmeName}").AppendLine(rm);
                        break;
                    }
                }
                return new AiAttachmentRecord("", "link", $"GitHub · {owner}/{repo}", uri.ToString(), sb.ToString());
            }
        }
        catch (OperationCanceledException) { throw; }
        catch { }
        return null;
    }

    private static async Task<string> ReadBoundedStringAsync(HttpContent content, int maxBytes, CancellationToken ct)
    {
        await using var stream = await content.ReadAsStreamAsync(ct);
        using var ms = new MemoryStream();
        var buf = new byte[16_384];
        var total = 0;
        while (total < maxBytes)
        {
            var n = await stream.ReadAsync(buf.AsMemory(0, Math.Min(buf.Length, maxBytes - total)), ct);
            if (n <= 0) break;
            ms.Write(buf, 0, n);
            total += n;
        }
        return Encoding.UTF8.GetString(ms.ToArray());
    }

    private static string HtmlToReadableText(string html)
    {
        var cleaned = ScriptStyleRegex().Replace(html ?? "", " ");
        cleaned = BlockTagRegex().Replace(cleaned, "\n");
        cleaned = AllTagRegex().Replace(cleaned, " ");
        cleaned = WebUtility.HtmlDecode(cleaned);
        cleaned = Regex.Replace(cleaned, @"[ \t]{2,}", " ");
        cleaned = Regex.Replace(cleaned, @"(\r?\n[ \t]*){3,}", "\n\n");
        return cleaned.Trim();
    }

    private static string ClipText(string? text, int maxChars)
    {
        var s = (text ?? "").Trim();
        return s.Length <= maxChars ? s : $"{s[..maxChars]}\n\n[…truncated at {maxChars:N0} chars…]";
    }

    [GeneratedRegex(@"<(script|style|noscript|svg)[^>]*>[\s\S]*?</\1>", RegexOptions.IgnoreCase)]
    private static partial Regex ScriptStyleRegex();

    [GeneratedRegex(@"</?(?:p|div|h[1-6]|li|tr|section|article|header|footer|br|blockquote|pre)[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex BlockTagRegex();

    [GeneratedRegex(@"<[^>]+>")]
    private static partial Regex AllTagRegex();
}
