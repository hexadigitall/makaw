using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal sealed record LspServerSpec(
    string ServerKey,
    string DisplayName,
    string Executable,
    string[] Arguments,
    string[] LanguageIds,
    string InstallCommand,
    string Category);

internal sealed record LspLanguagePackStatus(LspServerSpec Spec, bool Installed, string? ResolvedPath)
{
    public string StatusBadge => Installed ? "Installed ✓" : "Installable";
    public string DisplayLine => $"{Spec.DisplayName} ({string.Join(", ", Spec.LanguageIds)}) · {(Installed ? ResolvedPath : Spec.InstallCommand)}";
}

internal sealed record LspCompletionItem(string Label, string Detail, string InsertText, int Kind);

internal sealed record LspHoverResult(string Markdown);

internal sealed record LspLocation(string Path, int Line, int Column);

internal sealed record LspTextEdit(int StartLine, int StartCol, int EndLine, int EndCol, string NewText);

internal static class LspLanguagePackCatalog
{
    internal static readonly IReadOnlyList<LspServerSpec> Specs =
    [
        new("csharp-ls", "C# / .NET (csharp-ls)", "csharp-ls.exe", [], ["csharp"], "dotnet tool install -g csharp-ls", "LSP"),
        new("typescript-ls", "TypeScript / JavaScript", "typescript-language-server.cmd", ["--stdio"], ["typescript", "javascript"], "npm i -g typescript-language-server typescript", "LSP"),
        new("basedpyright", "Python (basedpyright)", "basedpyright-langserver.exe", ["--stdio"], ["python"], "pip install basedpyright", "LSP"),
        new("ruff-lsp", "Python Lint/Format (ruff)", "ruff.exe", ["server"], ["python"], "pip install ruff", "LSP"),
        new("rust-analyzer", "Rust (rust-analyzer)", "rust-analyzer.exe", [], ["rust"], "rustup component add rust-analyzer", "LSP"),
        new("gopls", "Go (gopls)", "gopls.exe", ["serve"], ["go"], "go install golang.org/x/tools/gopls@latest", "LSP"),
        new("clangd", "C / C++ (clangd)", "clangd.exe", [], ["c", "cpp", "objective-c"], "winget install LLVM.LLVM", "LSP"),
        new("jdtls", "Java (Eclipse JDT.LS)", "jdtls.bat", [], ["java"], "winget install EclipseAdoptium.Temurin.21.JDK", "LSP"),
        new("dart-lsp", "Dart / Flutter Language Server", "dart.exe", ["language-server", "--protocol=lsp"], ["dart"], "winget install Google.Flutter", "LSP"),
        new("kotlin-ls", "Kotlin Language Server", "kotlin-language-server.bat", [], ["kotlin"], "Install kotlin-language-server release", "LSP"),
        new("sourcekit-lsp", "Swift (sourcekit-lsp)", "sourcekit-lsp.exe", [], ["swift"], "winget install Swift.Toolchain", "LSP"),
        new("lemminx", "XML / Maven (Eclipse LemMinX)", "lemminx.exe", [], ["xml"], "Install Eclipse LemMinX binary", "LSP"),
        new("yaml-ls", "YAML Language Server", "yaml-language-server.cmd", ["--stdio"], ["yaml"], "npm i -g yaml-language-server", "LSP"),
        new("taplo", "TOML (Taplo LSP)", "taplo.exe", ["lsp", "stdio"], ["ini"], "cargo install taplo-cli --features lsp", "LSP"),
    ];

    internal static IReadOnlyList<LspLanguagePackStatus> DetectAll()
    {
        var searchDirs = BuildSearchDirs();
        var list = new List<LspLanguagePackStatus>(Specs.Count);
        foreach (var spec in Specs)
        {
            var resolved = ResolveExecutable(spec.Executable, searchDirs);
            list.Add(new LspLanguagePackStatus(spec, resolved is not null, resolved));
        }
        return list;
    }

    internal static (LspServerSpec Spec, string ResolvedExecutable)? FindForLanguage(string monacoLanguageId)
    {
        if (string.IsNullOrWhiteSpace(monacoLanguageId)) return null;

        // Hermetic QA / user custom override: MAKAW_LSP_QA_SERVER="csharp=C:\path\to\exe|--arg1|--arg2"
        var qaOverride = Environment.GetEnvironmentVariable("MAKAW_LSP_QA_SERVER");
        if (!string.IsNullOrWhiteSpace(qaOverride))
        {
            foreach (var rule in qaOverride.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                var eq = rule.IndexOf('=');
                if (eq <= 0) continue;
                var langs = rule[..eq].Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
                if (!langs.Contains(monacoLanguageId, StringComparer.OrdinalIgnoreCase)) continue;
                var parts = rule[(eq + 1)..].Split('|', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length > 0 && File.Exists(parts[0]))
                {
                    var spec = new LspServerSpec($"custom-{monacoLanguageId}", $"LSP ({monacoLanguageId})", parts[0], parts[1..], langs, "", "Custom");
                    return (spec, parts[0]);
                }
            }
        }

        var searchDirs = BuildSearchDirs();
        foreach (var spec in Specs)
        {
            if (!spec.LanguageIds.Contains(monacoLanguageId, StringComparer.OrdinalIgnoreCase)) continue;
            var resolved = ResolveExecutable(spec.Executable, searchDirs);
            if (resolved is not null) return (spec, resolved);
        }
        return null;
    }

    private static List<string> BuildSearchDirs()
    {
        var dirs = new List<string>();
        var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (!string.IsNullOrWhiteSpace(localApp))
            dirs.Add(Path.Combine(localApp, "Makaw", "Desktop", "extensions", "language-packs"));

        var userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (!string.IsNullOrWhiteSpace(userProfile))
            dirs.Add(Path.Combine(userProfile, ".dotnet", "tools"));

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var p in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            dirs.Add(p);

        return dirs;
    }

    private static string? ResolveExecutable(string exeName, List<string> dirs)
    {
        if (Path.IsPathRooted(exeName) && File.Exists(exeName)) return exeName;
        var stem = Path.GetFileNameWithoutExtension(exeName);
        string[] candidates = exeName.Contains('.') ? [exeName, stem + ".exe", stem + ".cmd", stem + ".bat"] : [exeName + ".exe", exeName + ".cmd", exeName + ".bat"];

        foreach (var dir in dirs)
        {
            try
            {
                if (!Directory.Exists(dir)) continue;
                foreach (var c in candidates)
                {
                    var full = Path.Combine(dir, c);
                    if (File.Exists(full)) return full;
                }
            }
            catch { }
        }
        return null;
    }
}

internal static class LspJsonRpcFraming
{
    private static readonly Encoding Utf8NoBom = new UTF8Encoding(false);

    internal static async Task WriteMessageAsync(Stream stream, string jsonPayload, CancellationToken ct)
    {
        var body = Utf8NoBom.GetBytes(jsonPayload);
        var header = Encoding.ASCII.GetBytes($"Content-Length: {body.Length}\r\n\r\n");
        var packet = new byte[header.Length + body.Length];
        Buffer.BlockCopy(header, 0, packet, 0, header.Length);
        Buffer.BlockCopy(body, 0, packet, header.Length, body.Length);
        await stream.WriteAsync(packet.AsMemory(), ct);
        await stream.FlushAsync(ct);
    }

    internal static async Task<string?> ReadMessageAsync(Stream stream, CancellationToken ct)
    {
        var headerBytes = new List<byte>(64);
        var one = new byte[1];
        while (true)
        {
            var n = await stream.ReadAsync(one.AsMemory(0, 1), ct);
            if (n == 0) return null;
            headerBytes.Add(one[0]);
            var cnt = headerBytes.Count;
            if (cnt >= 4 &&
                headerBytes[cnt - 4] == (byte)'\r' &&
                headerBytes[cnt - 3] == (byte)'\n' &&
                headerBytes[cnt - 2] == (byte)'\r' &&
                headerBytes[cnt - 1] == (byte)'\n')
                break;
            if (cnt > 8192) throw new IOException("Oversized JSON-RPC header.");
        }

        var headerText = Encoding.ASCII.GetString(headerBytes.ToArray());
        var contentLength = -1;
        foreach (var line in headerText.Split("\r\n", StringSplitOptions.RemoveEmptyEntries))
        {
            const string prefix = "Content-Length:";
            if (line.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) &&
                int.TryParse(line[prefix.Length..].Trim(), out var parsed))
            {
                contentLength = parsed;
                break;
            }
        }
        if (contentLength <= 0 || contentLength > 32 * 1024 * 1024)
            return null;

        var body = new byte[contentLength];
        var offset = 0;
        while (offset < contentLength)
        {
            var read = await stream.ReadAsync(body.AsMemory(offset, contentLength - offset), ct);
            if (read == 0) return null;
            offset += read;
        }
        return Utf8NoBom.GetString(body);
    }
}

internal sealed class LspClientSession : IDisposable
{
    private readonly LspServerSpec _spec;
    private readonly string _executablePath;
    private readonly string _workspaceRoot;
    private readonly Process _process;
    private readonly SemaphoreSlim _writeLock = new(1, 1);
    private readonly ConcurrentDictionary<int, TaskCompletionSource<JsonElement>> _pending = new();
    private readonly CancellationTokenSource _readerCts = new();
    private int _nextId;
    private bool _disposed;

    internal LspServerSpec Spec => _spec;
    internal bool HasExited => _process.HasExited;
    internal event Action<string, IReadOnlyList<StudioDiagnostic>>? DiagnosticsReceived;

    internal LspClientSession(LspServerSpec spec, string executablePath, string workspaceRoot)
    {
        _spec = spec;
        _executablePath = executablePath;
        _workspaceRoot = workspaceRoot;

        var psi = new ProcessStartInfo(executablePath)
        {
            WorkingDirectory = Directory.Exists(workspaceRoot) ? workspaceRoot : Environment.CurrentDirectory,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        foreach (var arg in spec.Arguments) psi.ArgumentList.Add(arg);

        _process = Process.Start(psi) ?? throw new InvalidOperationException($"Could not start LSP server {spec.DisplayName}.");
        _ = Task.Run(ReadLoopAsync);
        _ = Task.Run(async () =>
        {
            try
            {
                while (!_disposed && !_process.HasExited)
                {
                    var line = await _process.StandardError.ReadLineAsync();
                    if (line is null) break;
                }
            }
            catch { }
        });
    }

    internal async Task<bool> InitializeAsync(CancellationToken ct)
    {
        var rootUri = PathToUri(_workspaceRoot);
        var @params = new
        {
            processId = Environment.ProcessId,
            rootUri,
            workspaceFolders = new[] { new { uri = rootUri, name = Path.GetFileName(_workspaceRoot) } },
            capabilities = new
            {
                textDocument = new
                {
                    synchronization = new { didSave = true, willSave = false, dynamicRegistration = false },
                    completion = new { completionItem = new { snippetSupport = false, documentationFormat = new[] { "markdown", "plaintext" } } },
                    hover = new { contentFormat = new[] { "markdown", "plaintext" } },
                    definition = new { linkSupport = false },
                    publishDiagnostics = new { relatedInformation = false },
                    documentSymbol = new { hierarchicalDocumentSymbolSupport = false },
                    formatting = new { dynamicRegistration = false },
                    rename = new { prepareSupport = false },
                },
            },
        };
        var res = await SendRequestAsync("initialize", @params, ct);
        if (res is null) return false;
        await SendNotificationAsync("initialized", new { }, ct);
        return true;
    }

    internal Task DidOpenAsync(string filePath, string languageId, int version, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return Task.CompletedTask;
        return SendNotificationAsync("textDocument/didOpen", new
        {
            textDocument = new { uri = PathToUri(filePath), languageId, version, text },
        }, ct);
    }

    internal Task DidChangeAsync(string filePath, int version, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return Task.CompletedTask;
        return SendNotificationAsync("textDocument/didChange", new
        {
            textDocument = new { uri = PathToUri(filePath), version },
            contentChanges = new[] { new { text } },
        }, ct);
    }

    internal Task DidSaveAsync(string filePath, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return Task.CompletedTask;
        return SendNotificationAsync("textDocument/didSave", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            text,
        }, ct);
    }

    internal Task DidCloseAsync(string filePath, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return Task.CompletedTask;
        return SendNotificationAsync("textDocument/didClose", new
        {
            textDocument = new { uri = PathToUri(filePath) },
        }, ct);
    }

    internal async Task<IReadOnlyList<LspCompletionItem>> CompletionAsync(string filePath, int line1, int col1, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return [];
        var res = await SendRequestAsync("textDocument/completion", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            position = new { line = Math.Max(0, line1 - 1), character = Math.Max(0, col1 - 1) },
        }, ct);
        if (res is null) return [];

        JsonElement arr = res.Value.ValueKind == JsonValueKind.Array
            ? res.Value
            : res.Value.ValueKind == JsonValueKind.Object && res.Value.TryGetProperty("items", out var itemsEl)
                ? itemsEl
                : default;
        if (arr.ValueKind != JsonValueKind.Array) return [];

        var list = new List<LspCompletionItem>();
        foreach (var item in arr.EnumerateArray())
        {
            if (list.Count >= 120) break;
            var label = item.TryGetProperty("label", out var lEl) ? lEl.GetString() : null;
            if (string.IsNullOrEmpty(label)) continue;
            var detail = item.TryGetProperty("detail", out var dEl) ? dEl.GetString() ?? "" : "";
            var insertText = item.TryGetProperty("insertText", out var iEl) ? iEl.GetString() ?? label : label;
            var kind = item.TryGetProperty("kind", out var kEl) && kEl.TryGetInt32(out var k) ? k : 1;
            list.Add(new LspCompletionItem(label, detail, insertText, kind));
        }
        return list;
    }

    internal async Task<LspHoverResult?> HoverAsync(string filePath, int line1, int col1, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return null;
        var res = await SendRequestAsync("textDocument/hover", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            position = new { line = Math.Max(0, line1 - 1), character = Math.Max(0, col1 - 1) },
        }, ct);
        if (res is null || res.Value.ValueKind != JsonValueKind.Object) return null;
        if (!res.Value.TryGetProperty("contents", out var contents)) return null;

        if (contents.ValueKind == JsonValueKind.String)
            return new LspHoverResult(contents.GetString() ?? "");
        if (contents.ValueKind == JsonValueKind.Object && contents.TryGetProperty("value", out var vEl))
            return new LspHoverResult(vEl.GetString() ?? "");
        if (contents.ValueKind == JsonValueKind.Array)
        {
            var sb = new StringBuilder();
            foreach (var el in contents.EnumerateArray())
            {
                var chunk = el.ValueKind == JsonValueKind.String
                    ? el.GetString()
                    : el.TryGetProperty("value", out var sv) ? sv.GetString() : null;
                if (!string.IsNullOrWhiteSpace(chunk))
                {
                    if (sb.Length > 0) sb.AppendLine("\n---");
                    sb.Append(chunk);
                }
            }
            return sb.Length > 0 ? new LspHoverResult(sb.ToString()) : null;
        }
        return null;
    }

    internal async Task<IReadOnlyList<LspLocation>> DefinitionAsync(string filePath, int line1, int col1, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return [];
        var res = await SendRequestAsync("textDocument/definition", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            position = new { line = Math.Max(0, line1 - 1), character = Math.Max(0, col1 - 1) },
        }, ct);
        return ParseLocations(res);
    }

    internal async Task<IReadOnlyList<StudioSymbolItem>> DocumentSymbolsAsync(string filePath, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return [];
        var res = await SendRequestAsync("textDocument/documentSymbol", new
        {
            textDocument = new { uri = PathToUri(filePath) },
        }, ct);
        if (res is null || res.Value.ValueKind != JsonValueKind.Array) return [];

        var list = new List<StudioSymbolItem>();
        foreach (var el in res.Value.EnumerateArray())
        {
            var name = el.TryGetProperty("name", out var nEl) ? nEl.GetString() : null;
            if (string.IsNullOrWhiteSpace(name)) continue;
            var line = 1;
            var col = 1;
            if (el.TryGetProperty("range", out var rEl) && rEl.TryGetProperty("start", out var st))
            {
                line = (st.TryGetProperty("line", out var l) ? l.GetInt32() : 0) + 1;
                col = (st.TryGetProperty("character", out var c) ? c.GetInt32() : 0) + 1;
            }
            else if (el.TryGetProperty("location", out var loc) && loc.TryGetProperty("range", out var lr) && lr.TryGetProperty("start", out var lst))
            {
                line = (lst.TryGetProperty("line", out var l) ? l.GetInt32() : 0) + 1;
                col = (lst.TryGetProperty("character", out var c) ? c.GetInt32() : 0) + 1;
            }
            var kindNum = el.TryGetProperty("kind", out var kEl) && kEl.TryGetInt32(out var kv) ? kv : 12;
            var kind = kindNum switch
            {
                5 => "class",
                6 or 9 or 12 => "method",
                10 => "enum",
                11 => "interface",
                23 => "struct",
                _ => "symbol",
            };
            list.Add(new StudioSymbolItem(name, kind, line, col));
        }
        return list;
    }

    internal async Task<IReadOnlyList<LspTextEdit>> FormattingAsync(string filePath, int tabSize, bool insertSpaces, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath)) return [];
        var res = await SendRequestAsync("textDocument/formatting", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            options = new { tabSize, insertSpaces },
        }, ct);
        return ParseTextEdits(res);
    }

    internal async Task<Dictionary<string, List<LspTextEdit>>> RenameAsync(string filePath, int line1, int col1, string newName, CancellationToken ct)
    {
        var map = new Dictionary<string, List<LspTextEdit>>(StringComparer.OrdinalIgnoreCase);
        if (FileExclusionFilter.ShouldExclude(filePath) || string.IsNullOrWhiteSpace(newName)) return map;
        var res = await SendRequestAsync("textDocument/rename", new
        {
            textDocument = new { uri = PathToUri(filePath) },
            position = new { line = Math.Max(0, line1 - 1), character = Math.Max(0, col1 - 1) },
            newName,
        }, ct);
        if (res is null || res.Value.ValueKind != JsonValueKind.Object) return map;

        if (res.Value.TryGetProperty("changes", out var changes) && changes.ValueKind == JsonValueKind.Object)
        {
            foreach (var prop in changes.EnumerateObject())
            {
                var p = UriToPath(prop.Name);
                if (FileExclusionFilter.ShouldExclude(p)) continue;
                var edits = ParseTextEditArray(prop.Value);
                if (edits.Count > 0) map[p] = edits;
            }
        }
        return map;
    }

    internal static string ApplyTextEdits(string originalText, IReadOnlyList<LspTextEdit> edits)
    {
        if (edits.Count == 0) return originalText;
        var norm = StudioText.NormalizeEditor(originalText);
        var lineStarts = new List<int> { 0 };
        for (var i = 0; i < norm.Length; i++)
        {
            if (norm[i] == '\n') lineStarts.Add(i + 1);
        }

        int ToOffset(int line0, int col0)
        {
            var clampedLine = Math.Clamp(line0, 0, lineStarts.Count - 1);
            var start = lineStarts[clampedLine];
            var end = clampedLine + 1 < lineStarts.Count ? lineStarts[clampedLine + 1] - 1 : norm.Length;
            return Math.Clamp(start + Math.Max(0, col0), start, end);
        }

        var ordered = edits
            .OrderByDescending(e => e.StartLine)
            .ThenByDescending(e => e.StartCol)
            .ToArray();

        var sb = new StringBuilder(norm);
        foreach (var e in ordered)
        {
            var s = ToOffset(e.StartLine, e.StartCol);
            var end = ToOffset(e.EndLine, e.EndCol);
            if (end < s) end = s;
            sb.Remove(s, end - s);
            sb.Insert(s, StudioText.NormalizeEditor(e.NewText));
        }
        return sb.ToString();
    }

    private async Task<JsonElement?> SendRequestAsync(string method, object? @params, CancellationToken ct)
    {
        if (_disposed || _process.HasExited) return null;
        var id = Interlocked.Increment(ref _nextId);
        var tcs = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        _pending[id] = tcs;
        try
        {
            var payload = JsonSerializer.Serialize(new { jsonrpc = "2.0", id, method, @params });
            await _writeLock.WaitAsync(ct);
            try { await LspJsonRpcFraming.WriteMessageAsync(_process.StandardInput.BaseStream, payload, ct); }
            finally { _writeLock.Release(); }

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(5));
            using var reg = timeoutCts.Token.Register(() => tcs.TrySetCanceled());
            return await tcs.Task;
        }
        catch { return null; }
        finally { _pending.TryRemove(id, out _); }
    }

    private async Task SendNotificationAsync(string method, object? @params, CancellationToken ct)
    {
        if (_disposed || _process.HasExited) return;
        try
        {
            var payload = JsonSerializer.Serialize(new { jsonrpc = "2.0", method, @params });
            await _writeLock.WaitAsync(ct);
            try { await LspJsonRpcFraming.WriteMessageAsync(_process.StandardInput.BaseStream, payload, ct); }
            finally { _writeLock.Release(); }
        }
        catch { }
    }

    private async Task ReadLoopAsync()
    {
        try
        {
            var stream = _process.StandardOutput.BaseStream;
            while (!_readerCts.IsCancellationRequested && !_disposed)
            {
                var json = await LspJsonRpcFraming.ReadMessageAsync(stream, _readerCts.Token);
                if (json is null) break;
                using var doc = JsonDocument.Parse(json);
                var root = doc.RootElement;
                if (root.ValueKind != JsonValueKind.Object) continue;

                if (root.TryGetProperty("id", out var idEl) && idEl.TryGetInt32(out var id))
                {
                    if (_pending.TryRemove(id, out var tcs))
                    {
                        if (root.TryGetProperty("result", out var resEl))
                            tcs.TrySetResult(resEl.Clone());
                        else
                            tcs.TrySetResult(default);
                    }
                    continue;
                }

                if (root.TryGetProperty("method", out var mEl) &&
                    mEl.GetString() == "textDocument/publishDiagnostics" &&
                    root.TryGetProperty("params", out var pEl) &&
                    pEl.TryGetProperty("uri", out var uriEl) &&
                    pEl.TryGetProperty("diagnostics", out var diagEl) &&
                    diagEl.ValueKind == JsonValueKind.Array)
                {
                    var path = UriToPath(uriEl.GetString() ?? "");
                    if (FileExclusionFilter.ShouldExclude(path)) continue;
                    var list = new List<StudioDiagnostic>();
                    foreach (var d in diagEl.EnumerateArray())
                    {
                        if (list.Count >= StudioDiagnostics.MaxDiagnostics) break;
                        var msg = d.TryGetProperty("message", out var mg) ? mg.GetString() ?? "" : "";
                        var sevNum = d.TryGetProperty("severity", out var sv) && sv.TryGetInt32(out var s) ? s : 1;
                        var sev = sevNum == 2 ? "warning" : "error";
                        var src = d.TryGetProperty("source", out var sr) ? sr.GetString() ?? _spec.ServerKey : _spec.ServerKey;
                        int sl = 1, sc = 1, el = 1, ec = 2;
                        if (d.TryGetProperty("range", out var rng))
                        {
                            if (rng.TryGetProperty("start", out var st))
                            {
                                sl = (st.TryGetProperty("line", out var l) ? l.GetInt32() : 0) + 1;
                                sc = (st.TryGetProperty("character", out var c) ? c.GetInt32() : 0) + 1;
                            }
                            if (rng.TryGetProperty("end", out var en))
                            {
                                el = (en.TryGetProperty("line", out var l) ? l.GetInt32() : 0) + 1;
                                ec = (en.TryGetProperty("character", out var c) ? c.GetInt32() : 0) + 1;
                            }
                        }
                        list.Add(new StudioDiagnostic(sl, sc, el, ec, sev, msg, src));
                    }
                    DiagnosticsReceived?.Invoke(path, list);
                }
            }
        }
        catch { }
    }

    private static List<LspLocation> ParseLocations(JsonElement? res)
    {
        var list = new List<LspLocation>();
        if (res is null) return list;

        void AddLoc(JsonElement el)
        {
            if (!el.TryGetProperty("uri", out var uEl)) return;
            var path = UriToPath(uEl.GetString() ?? "");
            if (FileExclusionFilter.ShouldExclude(path)) return;
            int line = 1, col = 1;
            if (el.TryGetProperty("range", out var rng) && rng.TryGetProperty("start", out var st))
            {
                line = (st.TryGetProperty("line", out var l) ? l.GetInt32() : 0) + 1;
                col = (st.TryGetProperty("character", out var c) ? c.GetInt32() : 0) + 1;
            }
            list.Add(new LspLocation(path, line, col));
        }

        if (res.Value.ValueKind == JsonValueKind.Object) AddLoc(res.Value);
        else if (res.Value.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in res.Value.EnumerateArray()) AddLoc(item);
        }
        return list;
    }

    private static List<LspTextEdit> ParseTextEdits(JsonElement? res) =>
        res is { } el ? ParseTextEditArray(el) : [];

    private static List<LspTextEdit> ParseTextEditArray(JsonElement arr)
    {
        var list = new List<LspTextEdit>();
        if (arr.ValueKind != JsonValueKind.Array) return list;
        foreach (var e in arr.EnumerateArray())
        {
            var newText = e.TryGetProperty("newText", out var nt) ? nt.GetString() ?? "" : "";
            int sl = 0, sc = 0, el = 0, ec = 0;
            if (e.TryGetProperty("range", out var rng))
            {
                if (rng.TryGetProperty("start", out var st))
                {
                    sl = st.TryGetProperty("line", out var l) ? l.GetInt32() : 0;
                    sc = st.TryGetProperty("character", out var c) ? c.GetInt32() : 0;
                }
                if (rng.TryGetProperty("end", out var en))
                {
                    el = en.TryGetProperty("line", out var l) ? l.GetInt32() : 0;
                    ec = en.TryGetProperty("character", out var c) ? c.GetInt32() : 0;
                }
            }
            list.Add(new LspTextEdit(sl, sc, el, ec, newText));
        }
        return list;
    }

    internal static string PathToUri(string filePath)
    {
        var full = Path.GetFullPath(filePath);
        return new Uri(full).AbsoluteUri;
    }

    internal static string UriToPath(string uri)
    {
        try
        {
            return Uri.TryCreate(uri, UriKind.Absolute, out var u) && u.IsFile ? u.LocalPath : uri;
        }
        catch { return uri; }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _readerCts.Cancel();
        foreach (var kv in _pending) kv.Value.TrySetCanceled();
        _pending.Clear();
        try
        {
            if (!_process.HasExited)
            {
                try
                {
                    var shutdown = JsonSerializer.Serialize(new { jsonrpc = "2.0", id = 999999, method = "shutdown", @params = (object?)null });
                    var exit = JsonSerializer.Serialize(new { jsonrpc = "2.0", method = "exit" });
                    LspJsonRpcFraming.WriteMessageAsync(_process.StandardInput.BaseStream, shutdown, CancellationToken.None).Wait(250);
                    LspJsonRpcFraming.WriteMessageAsync(_process.StandardInput.BaseStream, exit, CancellationToken.None).Wait(150);
                }
                catch { }
                if (!_process.WaitForExit(350))
                    _process.Kill(entireProcessTree: true);
            }
        }
        catch { }
        try { _process.Dispose(); } catch { }
        _writeLock.Dispose();
        _readerCts.Dispose();
    }
}

internal sealed class LspWorkspaceManager : IDisposable
{
    private readonly Lock _gate = new();
    private readonly Dictionary<string, LspClientSession> _sessions = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, int> _docVersions = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, IReadOnlyList<StudioDiagnostic>> _latestDiagnostics = new(StringComparer.OrdinalIgnoreCase);
    private bool _disposed;

    internal event Action<string, IReadOnlyList<StudioDiagnostic>>? DiagnosticsUpdated;
    internal event Action<string>? ServerStatusChanged;

    internal string ActiveStatusLabel { get; private set; } = "LSP: Ready";

    internal IReadOnlyList<StudioDiagnostic> GetDiagnosticsForFile(string filePath)
    {
        lock (_gate)
        {
            return _latestDiagnostics.TryGetValue(filePath, out var diags) ? diags : [];
        }
    }

    internal async Task<LspClientSession?> GetOrStartSessionAsync(string workspaceRoot, string monacoLanguageId, CancellationToken ct)
    {
        if (_disposed || string.IsNullOrWhiteSpace(workspaceRoot) || string.IsNullOrWhiteSpace(monacoLanguageId))
            return null;

        var found = LspLanguagePackCatalog.FindForLanguage(monacoLanguageId);
        if (found is not { } match)
        {
            ActiveStatusLabel = $"LSP: {monacoLanguageId} (offline)";
            ServerStatusChanged?.Invoke(ActiveStatusLabel);
            return null;
        }

        var key = $"{workspaceRoot}|{match.Spec.ServerKey}";
        LspClientSession? existing;
        lock (_gate)
        {
            if (_sessions.TryGetValue(key, out existing) && !existing.HasExited)
                return existing;
            if (existing is not null)
            {
                _sessions.Remove(key);
                existing.Dispose();
            }
        }

        try
        {
            var created = new LspClientSession(match.Spec, match.ResolvedExecutable, workspaceRoot);
            created.DiagnosticsReceived += (path, diags) =>
            {
                lock (_gate) { _latestDiagnostics[path] = diags; }
                DiagnosticsUpdated?.Invoke(path, diags);
            };
            var ok = await created.InitializeAsync(ct);
            if (!ok)
            {
                created.Dispose();
                return null;
            }
            lock (_gate)
            {
                if (_disposed) { created.Dispose(); return null; }
                _sessions[key] = created;
            }
            ActiveStatusLabel = $"LSP: {match.Spec.ServerKey}";
            ServerStatusChanged?.Invoke(ActiveStatusLabel);
            return created;
        }
        catch
        {
            ActiveStatusLabel = $"LSP: {match.Spec.ServerKey} unavailable";
            ServerStatusChanged?.Invoke(ActiveStatusLabel);
            return null;
        }
    }

    internal async Task NotifyDocumentOpenedAsync(string workspaceRoot, string filePath, string languageId, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath) || text.Length >= StudioText.LargeFileThreshold)
            return;
        var session = await GetOrStartSessionAsync(workspaceRoot, languageId, ct);
        if (session is null) return;
        int ver;
        lock (_gate)
        {
            ver = _docVersions.TryGetValue(filePath, out var cur) ? cur + 1 : 1;
            _docVersions[filePath] = ver;
        }
        await session.DidOpenAsync(filePath, languageId, ver, text, ct);
    }

    internal async Task NotifyDocumentChangedAsync(string workspaceRoot, string filePath, string languageId, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath) || text.Length >= StudioText.LargeFileThreshold)
            return;
        var session = FindExistingSession(workspaceRoot, languageId);
        if (session is null) return;
        int ver;
        lock (_gate)
        {
            ver = _docVersions.TryGetValue(filePath, out var cur) ? cur + 1 : 1;
            _docVersions[filePath] = ver;
        }
        await session.DidChangeAsync(filePath, ver, text, ct);
    }

    internal async Task NotifyDocumentSavedAsync(string workspaceRoot, string filePath, string languageId, string text, CancellationToken ct)
    {
        if (FileExclusionFilter.ShouldExclude(filePath) || text.Length >= StudioText.LargeFileThreshold)
            return;
        var session = FindExistingSession(workspaceRoot, languageId);
        if (session is not null) await session.DidSaveAsync(filePath, text, ct);
    }

    internal async Task NotifyDocumentClosedAsync(string workspaceRoot, string filePath, string languageId, CancellationToken ct)
    {
        lock (_gate)
        {
            _docVersions.Remove(filePath);
            _latestDiagnostics.Remove(filePath);
        }
        var session = FindExistingSession(workspaceRoot, languageId);
        if (session is not null) await session.DidCloseAsync(filePath, ct);
    }

    internal LspClientSession? FindExistingSession(string workspaceRoot, string monacoLanguageId)
    {
        var found = LspLanguagePackCatalog.FindForLanguage(monacoLanguageId);
        if (found is not { } match) return null;
        var key = $"{workspaceRoot}|{match.Spec.ServerKey}";
        lock (_gate)
        {
            return _sessions.TryGetValue(key, out var sess) && !sess.HasExited ? sess : null;
        }
    }

    internal void StopAll()
    {
        List<LspClientSession> list;
        lock (_gate)
        {
            list = _sessions.Values.ToList();
            _sessions.Clear();
            _docVersions.Clear();
            _latestDiagnostics.Clear();
        }
        foreach (var s in list)
        {
            try { s.Dispose(); } catch { }
        }
        ActiveStatusLabel = "LSP: Ready";
        ServerStatusChanged?.Invoke(ActiveStatusLabel);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        StopAll();
    }
}
