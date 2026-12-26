using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

internal enum SegmentedDownloadStatus
{
    Queued,
    Probing,
    Downloading,
    Paused,
    Merging,
    Completed,
    Cancelled,
    Failed
}

internal sealed class SegmentedDownloadItem
{
    private long _bytesReceived;

    internal string Id { get; init; } = "";
    internal string Url { get; init; } = "";
    internal string FileName { get; set; } = "";
    internal string DestinationFolder { get; init; } = "";
    internal string FinalPath { get; set; } = "";
    internal string StageDirectory { get; init; } = "";
    internal long TotalBytes { get; set; } = -1;
    internal long BytesReceived
    {
        get => Volatile.Read(ref _bytesReceived);
        set => Volatile.Write(ref _bytesReceived, value);
    }
    internal int SegmentCount { get; set; } = 1;
    internal string ETag { get; set; } = "";
    internal bool SupportsRanges { get; set; }
    internal double BytesPerSecond { get; set; }
    internal long SessionStartBytes { get; set; }
    internal long? EtaSeconds => BytesPerSecond > 128 && TotalBytes > BytesReceived
        ? (long)Math.Ceiling((TotalBytes - BytesReceived) / BytesPerSecond)
        : null;
    internal bool IsPrivate { get; init; }
    internal SegmentedDownloadStatus Status { get; set; } = SegmentedDownloadStatus.Queued;
    internal string Message { get; set; } = "";
    internal int MaxSegments { get; set; } = 4;
    internal long MinSegmentTotalBytes { get; set; } = 256 * 1024;
    internal List<(long Start, long End, string PartPath)> Segments { get; } = [];

    internal void AddReceived(long delta) => Interlocked.Add(ref _bytesReceived, delta);
}

internal sealed class SegmentedDownloadManager : IDisposable
{
    private readonly DownloadStageJournal? _journal;
    private readonly HttpClient _http;
    private readonly ConcurrentDictionary<string, SegmentedDownloadItem> _items = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, CancellationTokenSource> _activeCts = new(StringComparer.Ordinal);
    private readonly object _rateGate = new();
    private int _bandwidthCapKBps;
    private double _rateBudgetBytes;
    private long _rateLastTicks = Stopwatch.GetTimestamp();
    private bool _disposed;

    internal SegmentedDownloadManager(DownloadStageJournal? journal = null, int bandwidthCapKBps = 0, HttpClient? httpOverride = null)
    {
        _journal = journal;
        _bandwidthCapKBps = Math.Max(0, bandwidthCapKBps);
        _http = httpOverride ?? new HttpClient(new HttpClientHandler
        {
            AutomaticDecompression = DecompressionMethods.None,
            AllowAutoRedirect = true,
        })
        {
            Timeout = TimeSpan.FromMinutes(30),
        };
    }

    internal int BandwidthCapKBps => Volatile.Read(ref _bandwidthCapKBps);

    internal void SetBandwidthCapKBps(int kbps)
    {
        lock (_rateGate)
        {
            _bandwidthCapKBps = Math.Max(0, kbps);
            _rateBudgetBytes = _bandwidthCapKBps > 0 ? Math.Max(4096, _bandwidthCapKBps * 256.0) : 0;
            _rateLastTicks = Stopwatch.GetTimestamp();
        }
    }

    internal IReadOnlyList<SegmentedDownloadItem> Snapshot() =>
        _items.Values.OrderBy(i => i.FileName, StringComparer.OrdinalIgnoreCase).ToArray();

    internal Task<SegmentedDownloadItem> EnqueueAsync(
        string url,
        string destinationFolder,
        string? suggestedFileName = null,
        int maxSegments = 4,
        long minSegmentTotalBytes = 256 * 1024,
        bool isPrivate = false)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);

        if (!Uri.TryCreate(url.Trim(), UriKind.Absolute, out var uri) ||
            uri.Scheme is not ("http" or "https"))
        {
            throw new ReaderException("Enter a valid HTTP or HTTPS download URL.");
        }

        if (string.IsNullOrWhiteSpace(destinationFolder))
            throw new ReaderException("Choose a destination folder.");

        var fullDest = Path.GetFullPath(destinationFolder.Trim());
        if (FileExclusionFilter.ShouldExclude(fullDest))
            throw new ReaderException("Destination folder is excluded by Makaw's security rules.");
        Directory.CreateDirectory(fullDest);

        var candidate = !string.IsNullOrWhiteSpace(suggestedFileName)
            ? Path.GetFileName(suggestedFileName.Trim())
            : Path.GetFileName(uri.LocalPath);
        if (string.IsNullOrWhiteSpace(candidate) || candidate == "/")
        {
            candidate = $"download-{DateTime.UtcNow:yyyyMMddHHmmss}.bin";
        }
        candidate = BrowserDownloadName.FromSuggestedPath(candidate) ?? SanitizeFileName(candidate);

        var id = Guid.NewGuid().ToString("N")[..12];
        var stageDir = Path.Combine(fullDest, ".makaw-download-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stageDir);
        try { File.SetAttributes(stageDir, File.GetAttributes(stageDir) | FileAttributes.Hidden); } catch { }
        _journal?.Record(stageDir);

        var finalPath = ResolveUniqueFinalPath(fullDest, candidate);
        var item = new SegmentedDownloadItem
        {
            Id = id,
            Url = uri.AbsoluteUri,
            FileName = Path.GetFileName(finalPath),
            DestinationFolder = fullDest,
            FinalPath = finalPath,
            StageDirectory = stageDir,
            Status = SegmentedDownloadStatus.Probing,
            Message = "Probing server capabilities…",
            MaxSegments = Math.Clamp(maxSegments, 1, 4),
            MinSegmentTotalBytes = Math.Max(64 * 1024, minSegmentTotalBytes),
            IsPrivate = isPrivate,
        };
        _items[id] = item;

        _ = RunDownloadAsync(item);
        return Task.FromResult(item);
    }

    internal void PauseItem(string id)
    {
        if (!_items.TryGetValue(id, out var item)) return;
        if (item.Status is not (SegmentedDownloadStatus.Downloading or SegmentedDownloadStatus.Probing or SegmentedDownloadStatus.Queued))
            return;

        item.Status = SegmentedDownloadStatus.Paused;
        item.Message = "Paused by user";
        if (_activeCts.TryGetValue(id, out var cts))
        {
            try { cts.Cancel(); } catch { }
        }
    }

    internal void ResumeItem(string id)
    {
        if (_disposed || !_items.TryGetValue(id, out var item)) return;
        if (item.Status is not (SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Failed))
            return;

        item.Status = SegmentedDownloadStatus.Downloading;
        item.Message = "Resuming…";
        _ = RunDownloadAsync(item);
    }

    internal void CancelItem(string id)
    {
        if (!_items.TryGetValue(id, out var item)) return;
        item.Status = SegmentedDownloadStatus.Cancelled;
        item.Message = "Cancelled";
        if (_activeCts.TryGetValue(id, out var cts))
        {
            try { cts.Cancel(); } catch { }
        }
        CleanupStage(item);
    }

    internal void PauseAll()
    {
        foreach (var item in _items.Values) PauseItem(item.Id);
    }

    internal void ResumeAll()
    {
        foreach (var item in _items.Values) ResumeItem(item.Id);
    }

    internal void CancelAll()
    {
        foreach (var item in _items.Values) CancelItem(item.Id);
    }

    private async Task RunDownloadAsync(SegmentedDownloadItem item)
    {
        var cts = new CancellationTokenSource();
        if (_activeCts.TryGetValue(item.Id, out var prev))
        {
            try { prev.Cancel(); prev.Dispose(); } catch { }
        }
        _activeCts[item.Id] = cts;
        var token = cts.Token;

        try
        {
            var startWatch = Stopwatch.StartNew();
            if (item.Segments.Count == 0)
            {
                await ProbeServerAsync(item, token);
                BuildSegments(item);
            }

            if (item.Status == SegmentedDownloadStatus.Paused || item.Status == SegmentedDownloadStatus.Cancelled)
                return;

            item.Status = SegmentedDownloadStatus.Downloading;
            item.BytesReceived = ComputeDiskReceived(item);
            item.SessionStartBytes = item.BytesReceived;
            item.BytesPerSecond = 0;
            item.Message = item.SupportsRanges && item.SegmentCount > 1
                ? $"Downloading ({item.SegmentCount} segments)"
                : "Downloading (single stream)";

            if (item.Segments.Count > 1)
            {
                var workers = item.Segments
                    .Select(seg => DownloadSegmentAsync(item, seg.Start, seg.End, seg.PartPath, startWatch, token))
                    .ToArray();
                await Task.WhenAll(workers);
            }
            else if (item.Segments.Count == 1)
            {
                var seg = item.Segments[0];
                await DownloadSingleStreamAsync(item, seg.Start, seg.End, seg.PartPath, startWatch, token);
            }
            else
            {
                var part = Path.Combine(item.StageDirectory, "stream.part.0");
                item.Segments.Add((0, -1, part));
                await DownloadSingleStreamAsync(item, 0, -1, part, startWatch, token);
            }

            token.ThrowIfCancellationRequested();

            item.Status = SegmentedDownloadStatus.Merging;
            item.Message = "Merging & committing file…";
            var finalTarget = ResolveUniqueFinalPath(item.DestinationFolder, item.FileName);
            var mergedPart = Path.Combine(item.StageDirectory, "merged.part");
            using (var dest = new FileStream(mergedPart, FileMode.Create, FileAccess.Write, FileShare.None, 81920))
            {
                foreach (var seg in item.Segments)
                {
                    using var src = new FileStream(seg.PartPath, FileMode.Open, FileAccess.Read, FileShare.Read, 81920);
                    await src.CopyToAsync(dest, token);
                }
                await dest.FlushAsync(token);
            }

            File.Move(mergedPart, finalTarget, overwrite: false);
            item.FinalPath = finalTarget;
            item.FileName = Path.GetFileName(finalTarget);
            item.BytesReceived = new FileInfo(finalTarget).Length;
            item.BytesPerSecond = startWatch.Elapsed.TotalSeconds > 0.05
                ? item.BytesReceived / startWatch.Elapsed.TotalSeconds
                : item.BytesReceived;
            item.Status = SegmentedDownloadStatus.Completed;
            item.Message = $"Saved ({item.SegmentCount}x) to {finalTarget}";
            CleanupStage(item);
        }
        catch (OperationCanceledException)
        {
            if (item.Status == SegmentedDownloadStatus.Cancelled)
            {
                CleanupStage(item);
            }
            else if (item.Status != SegmentedDownloadStatus.Paused)
            {
                item.Status = SegmentedDownloadStatus.Paused;
                item.Message = "Paused";
            }
        }
        catch (Exception ex) when (ex is HttpRequestException or IOException or UnauthorizedAccessException or ReaderException)
        {
            if (item.Status is not (SegmentedDownloadStatus.Paused or SegmentedDownloadStatus.Cancelled))
            {
                item.Status = SegmentedDownloadStatus.Failed;
                item.Message = ex.Message;
            }
        }
        finally
        {
            if (_activeCts.TryRemove(item.Id, out var owned))
            {
                owned.Dispose();
            }
        }
    }

    private async Task ProbeServerAsync(SegmentedDownloadItem item, CancellationToken token)
    {
        item.Status = SegmentedDownloadStatus.Probing;
        using var headReq = new HttpRequestMessage(HttpMethod.Head, item.Url);
        using var headResp = await _http.SendAsync(headReq, HttpCompletionOption.ResponseHeadersRead, token);
        if (headResp.IsSuccessStatusCode)
        {
            ApplyProbeHeaders(item, headResp);
            if (item.SupportsRanges && item.TotalBytes > 0) return;
        }

        using var rangeReq = new HttpRequestMessage(HttpMethod.Get, item.Url);
        rangeReq.Headers.Range = new RangeHeaderValue(0, 0);
        using var rangeResp = await _http.SendAsync(rangeReq, HttpCompletionOption.ResponseHeadersRead, token);
        if (rangeResp.StatusCode == HttpStatusCode.PartialContent)
        {
            item.SupportsRanges = true;
            if (rangeResp.Content.Headers.ContentRange?.Length is { } totalLen)
            {
                item.TotalBytes = totalLen;
            }
            if (rangeResp.Headers.ETag is { } etag)
            {
                item.ETag = etag.Tag;
            }
        }
        else if (rangeResp.IsSuccessStatusCode)
        {
            ApplyProbeHeaders(item, rangeResp);
        }
        else
        {
            headResp.EnsureSuccessStatusCode();
        }
    }

    private static void ApplyProbeHeaders(SegmentedDownloadItem item, HttpResponseMessage resp)
    {
        if (resp.Content.Headers.ContentLength is { } len)
        {
            item.TotalBytes = len;
        }
        if (resp.Headers.AcceptRanges.Any(v => string.Equals(v, "bytes", StringComparison.OrdinalIgnoreCase)))
        {
            item.SupportsRanges = true;
        }
        if (resp.Headers.ETag is { } etag)
        {
            item.ETag = etag.Tag;
        }
    }

    private static void BuildSegments(SegmentedDownloadItem item)
    {
        item.Segments.Clear();
        if (item.SupportsRanges && item.TotalBytes >= item.MinSegmentTotalBytes && item.MaxSegments > 1)
        {
            var count = Math.Clamp(item.MaxSegments, 2, 4);
            var chunk = item.TotalBytes / count;
            for (var i = 0; i < count; i++)
            {
                var start = i * chunk;
                var end = (i == count - 1) ? item.TotalBytes - 1 : ((i + 1) * chunk) - 1;
                item.Segments.Add((start, end, Path.Combine(item.StageDirectory, $"seg.{i}.part")));
            }
            item.SegmentCount = count;
        }
        else
        {
            var end = item.TotalBytes > 0 ? item.TotalBytes - 1 : -1;
            item.Segments.Add((0, end, Path.Combine(item.StageDirectory, "seg.0.part")));
            item.SegmentCount = 1;
        }
    }

    private async Task DownloadSegmentAsync(
        SegmentedDownloadItem item,
        long segStart,
        long segEnd,
        string partPath,
        Stopwatch elapsed,
        CancellationToken token)
    {
        var existingLen = File.Exists(partPath) ? new FileInfo(partPath).Length : 0;
        var expectedLen = (segEnd - segStart) + 1;
        if (existingLen >= expectedLen) return;

        var offsetStart = segStart + existingLen;
        using var req = new HttpRequestMessage(HttpMethod.Get, item.Url);
        req.Headers.Range = new RangeHeaderValue(offsetStart, segEnd);
        if (!string.IsNullOrEmpty(item.ETag) && EntityTagHeaderValue.TryParse(item.ETag, out var parsedTag))
        {
            req.Headers.IfRange = new RangeConditionHeaderValue(parsedTag);
        }

        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, token);
        resp.EnsureSuccessStatusCode();

        // If server rejected the ETag/range and returned full 200 OK instead of 206 PartialContent,
        // rewrite from start cleanly.
        var append = resp.StatusCode == HttpStatusCode.PartialContent && existingLen > 0;
        if (resp.StatusCode != HttpStatusCode.PartialContent && segStart > 0)
        {
            throw new IOException("Server returned non-partial content for segmented range request.");
        }

        await CopyHttpStreamWithThrottleAsync(resp, item, partPath, append, elapsed, token);
    }

    private async Task DownloadSingleStreamAsync(
        SegmentedDownloadItem item,
        long segStart,
        long segEnd,
        string partPath,
        Stopwatch elapsed,
        CancellationToken token)
    {
        var existingLen = item.SupportsRanges && File.Exists(partPath) ? new FileInfo(partPath).Length : 0;
        if (segEnd >= 0 && existingLen >= (segEnd - segStart + 1)) return;

        using var req = new HttpRequestMessage(HttpMethod.Get, item.Url);
        if (item.SupportsRanges && existingLen > 0)
        {
            req.Headers.Range = segEnd >= 0 ? new RangeHeaderValue(segStart + existingLen, segEnd) : new RangeHeaderValue(existingLen, null);
        }

        using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, token);
        resp.EnsureSuccessStatusCode();

        if (item.TotalBytes < 0 && resp.Content.Headers.ContentLength is { } len)
        {
            item.TotalBytes = len + (resp.StatusCode == HttpStatusCode.PartialContent ? existingLen : 0);
        }

        var append = resp.StatusCode == HttpStatusCode.PartialContent && existingLen > 0;
        await CopyHttpStreamWithThrottleAsync(resp, item, partPath, append, elapsed, token);
    }

    private async Task CopyHttpStreamWithThrottleAsync(
        HttpResponseMessage resp,
        SegmentedDownloadItem item,
        string partPath,
        bool append,
        Stopwatch elapsed,
        CancellationToken token)
    {
        var buffer = new byte[16 * 1024];
        await using var net = await resp.Content.ReadAsStreamAsync(token);
        await using var fs = new FileStream(
            partPath,
            append ? FileMode.Append : FileMode.Create,
            FileAccess.Write,
            FileShare.None,
            buffer.Length,
            FileOptions.Asynchronous);

        if (!append && item.BytesReceived > 0)
        {
            item.BytesReceived = ComputeDiskReceived(item);
        }

        int read;
        while ((read = await net.ReadAsync(buffer, token)) > 0)
        {
            await ConsumeBandwidthAsync(read, token);
            await fs.WriteAsync(buffer.AsMemory(0, read), token);
            item.AddReceived(read);
            var secs = Math.Max(0.2, elapsed.Elapsed.TotalSeconds);
            var sessionDelta = Math.Max(0, item.BytesReceived - item.SessionStartBytes);
            item.BytesPerSecond = sessionDelta / secs;
        }
        await fs.FlushAsync(token);
    }

    private async Task ConsumeBandwidthAsync(int bytes, CancellationToken token)
    {
        while (true)
        {
            var capKBps = Volatile.Read(ref _bandwidthCapKBps);
            if (capKBps <= 0) return;

            var delayMs = 0;
            lock (_rateGate)
            {
                capKBps = _bandwidthCapKBps;
                if (capKBps <= 0) return;
                var rateBytesPerSec = capKBps * 1024.0;
                var now = Stopwatch.GetTimestamp();
                var dt = Stopwatch.GetElapsedTime(_rateLastTicks, now).TotalSeconds;
                _rateLastTicks = now;
                _rateBudgetBytes = Math.Min(rateBytesPerSec, _rateBudgetBytes + dt * rateBytesPerSec);
                if (_rateBudgetBytes >= bytes)
                {
                    _rateBudgetBytes -= bytes;
                    return;
                }
                var deficit = bytes - _rateBudgetBytes;
                delayMs = Math.Clamp((int)Math.Ceiling((deficit / rateBytesPerSec) * 1000.0), 5, 250);
            }

            await Task.Delay(delayMs, token);
        }
    }

    private static long ComputeDiskReceived(SegmentedDownloadItem item)
    {
        long sum = 0;
        foreach (var seg in item.Segments)
        {
            if (File.Exists(seg.PartPath))
            {
                sum += new FileInfo(seg.PartPath).Length;
            }
        }
        return sum;
    }

    private void CleanupStage(SegmentedDownloadItem item)
    {
        try
        {
            if (!string.IsNullOrEmpty(item.StageDirectory) && Directory.Exists(item.StageDirectory))
            {
                foreach (var entry in Directory.EnumerateFiles(item.StageDirectory))
                {
                    try { File.Delete(entry); } catch { }
                }
                Directory.Delete(item.StageDirectory, recursive: false);
            }
            _journal?.Remove(item.StageDirectory);
        }
        catch { }
    }

    private static string ResolveUniqueFinalPath(string folder, string fileName)
    {
        var safe = Path.GetFileName(fileName);
        if (FileExclusionFilter.ShouldExclude(safe)) safe = "download.bin";
        var target = Path.Combine(folder, safe);
        var suffix = 2;
        while (File.Exists(target))
        {
            var stem = Path.GetFileNameWithoutExtension(safe);
            var ext = Path.GetExtension(safe);
            target = Path.Combine(folder, $"{stem} ({suffix++}){ext}");
        }
        return target;
    }

    private static string SanitizeFileName(string raw)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var cleaned = new string(raw.Select(c => invalid.Contains(c) ? '_' : c).ToArray()).Trim().TrimEnd('.');
        if (string.IsNullOrWhiteSpace(cleaned) || FileExclusionFilter.ShouldExclude(cleaned))
            return "download.bin";
        return cleaned.Length > 120 ? cleaned[..120] : cleaned;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        CancelAll();
        _http.Dispose();
    }
}
