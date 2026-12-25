using System.Net;
using System.Net.Sockets;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Loopback static HTTP server for Studio Live HTML Preview.
/// Strictly contained to the active project root and filtered via FileExclusionFilter.
/// </summary>
internal sealed class StudioPreviewServer : IDisposable
{
    private readonly string _rootPath;
    private readonly string _rootWithSep;
    private readonly string? _defaultFile;
    private readonly HttpListener _listener = new();
    private readonly CancellationTokenSource _cts = new();
    private readonly Task _loopTask;
    private bool _disposed;

    internal Uri BaseUrl { get; }
    internal Uri EntryUrl { get; }

    private StudioPreviewServer(string rootPath, string? entryRelativePath, int port)
    {
        _rootPath = Path.GetFullPath(rootPath);
        _rootWithSep = _rootPath.EndsWith(Path.DirectorySeparatorChar) ? _rootPath : _rootPath + Path.DirectorySeparatorChar;
        _defaultFile = entryRelativePath;
        BaseUrl = new Uri($"http://127.0.0.1:{port}/", UriKind.Absolute);
        var rel = string.IsNullOrWhiteSpace(entryRelativePath) ? "" : entryRelativePath.Replace('\\', '/').TrimStart('/');
        EntryUrl = new Uri(BaseUrl, rel);
        _listener.Prefixes.Add(BaseUrl.AbsoluteUri);
        _listener.Start();
        _loopTask = Task.Run(() => ServeLoopAsync(_cts.Token));
    }

    internal static StudioPreviewServer Start(string projectRoot, string? preferredEntryFile = null)
    {
        var port = FindFreeLoopbackPort();
        string? relEntry = null;
        var fullRoot = Path.GetFullPath(projectRoot);
        var rootSep = fullRoot.EndsWith(Path.DirectorySeparatorChar) ? fullRoot : fullRoot + Path.DirectorySeparatorChar;

        if (!string.IsNullOrWhiteSpace(preferredEntryFile))
        {
            var fullPref = Path.GetFullPath(preferredEntryFile);
            var ext = Path.GetExtension(fullPref);
            if ((string.Equals(ext, ".html", StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(ext, ".htm", StringComparison.OrdinalIgnoreCase)) &&
                fullPref.StartsWith(rootSep, StringComparison.OrdinalIgnoreCase) &&
                File.Exists(fullPref))
            {
                relEntry = Path.GetRelativePath(fullRoot, fullPref);
            }
        }

        if (relEntry is null && File.Exists(Path.Combine(fullRoot, "index.html")))
        {
            relEntry = "index.html";
        }
        else if (relEntry is null && File.Exists(Path.Combine(fullRoot, "index.htm")))
        {
            relEntry = "index.htm";
        }

        return new StudioPreviewServer(fullRoot, relEntry, port);
    }

    private static int FindFreeLoopbackPort()
    {
        using var tcp = new TcpListener(IPAddress.Loopback, 0);
        tcp.Start();
        return ((IPEndPoint)tcp.LocalEndpoint).Port;
    }

    private async Task ServeLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested && _listener.IsListening)
        {
            HttpListenerContext ctx;
            try
            {
                ctx = await _listener.GetContextAsync().WaitAsync(token);
            }
            catch (OperationCanceledException) { break; }
            catch (HttpListenerException) { break; }
            catch (ObjectDisposedException) { break; }
            _ = Task.Run(() => HandleRequestAsync(ctx, token), CancellationToken.None);
        }
    }

    private async Task HandleRequestAsync(HttpListenerContext ctx, CancellationToken token)
    {
        try
        {
            var method = ctx.Request.HttpMethod;
            if (!string.Equals(method, "GET", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(method, "HEAD", StringComparison.OrdinalIgnoreCase))
            {
                ctx.Response.StatusCode = 405;
                ctx.Response.Close();
                return;
            }

            var rawRel = Uri.UnescapeDataString((ctx.Request.Url?.AbsolutePath ?? "/").TrimStart('/'));
            if (string.IsNullOrWhiteSpace(rawRel))
            {
                rawRel = _defaultFile ?? "index.html";
            }

            if (rawRel.Contains("..", StringComparison.Ordinal))
            {
                ctx.Response.StatusCode = 403;
                ctx.Response.Close();
                return;
            }

            var normalizedRel = rawRel.Replace('/', Path.DirectorySeparatorChar);
            var candidate = Path.GetFullPath(Path.Combine(_rootPath, normalizedRel));

            if (!candidate.StartsWith(_rootWithSep, StringComparison.OrdinalIgnoreCase))
            {
                ctx.Response.StatusCode = 403;
                ctx.Response.Close();
                return;
            }

            if (Directory.Exists(candidate))
            {
                var idx = Path.Combine(candidate, "index.html");
                if (!File.Exists(idx)) idx = Path.Combine(candidate, "index.htm");
                candidate = idx;
            }

            if (FileExclusionFilter.ShouldExclude(candidate) || IsReparseOrHiddenSegment(candidate))
            {
                ctx.Response.StatusCode = 403;
                ctx.Response.Close();
                return;
            }

            if (!File.Exists(candidate))
            {
                ctx.Response.StatusCode = 404;
                ctx.Response.Close();
                return;
            }

            var bytes = await File.ReadAllBytesAsync(candidate, token);
            ctx.Response.StatusCode = 200;
            ctx.Response.ContentType = ContentTypeFor(candidate);
            ctx.Response.Headers["Cache-Control"] = "no-store";
            ctx.Response.ContentLength64 = bytes.Length;
            if (!string.Equals(method, "HEAD", StringComparison.OrdinalIgnoreCase))
            {
                await ctx.Response.OutputStream.WriteAsync(bytes, token);
            }
            ctx.Response.Close();
        }
        catch
        {
            try { ctx.Response.Abort(); } catch { }
        }
    }

    private bool IsReparseOrHiddenSegment(string fullPath)
    {
        try
        {
            var rel = Path.GetRelativePath(_rootPath, fullPath);
            var cur = _rootPath;
            foreach (var part in rel.Split(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar))
            {
                if (string.IsNullOrEmpty(part) || part == ".") continue;
                cur = Path.Combine(cur, part);
                if (!File.Exists(cur) && !Directory.Exists(cur)) continue;
                var attrs = File.GetAttributes(cur);
                if ((attrs & FileAttributes.ReparsePoint) != 0) return true;
                if (part.StartsWith(".", StringComparison.Ordinal)) return true;
            }
        }
        catch { return true; }
        return false;
    }

    private static string ContentTypeFor(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".html" or ".htm" => "text/html; charset=utf-8",
        ".css" => "text/css; charset=utf-8",
        ".js" or ".mjs" => "application/javascript; charset=utf-8",
        ".json" => "application/json; charset=utf-8",
        ".svg" => "image/svg+xml",
        ".png" => "image/png",
        ".jpg" or ".jpeg" => "image/jpeg",
        ".gif" => "image/gif",
        ".webp" => "image/webp",
        ".ico" => "image/x-icon",
        ".txt" or ".md" => "text/plain; charset=utf-8",
        ".woff2" => "font/woff2",
        ".wasm" => "application/wasm",
        _ => "application/octet-stream",
    };

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _cts.Cancel();
        try { _listener.Stop(); } catch { }
        try { _listener.Close(); } catch { }
        try { _cts.Dispose(); } catch { }
    }
}
