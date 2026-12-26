using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Makaw.Desktop.Platform;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Application;

internal enum DownloadPhase { Waiting, Transferring, Finishing, Saved, Cancelled, Failed }
internal readonly record struct DownloadEnd(DownloadPhase Phase, string? Message);

// The dispatcher owns the decision and WebView2 operation. Potentially blocking
// filesystem work runs off that thread. Presentation owns focus and the picker.
internal sealed class BrowserDownload(BrowserDownloadRequest request, DownloadStageJournal? journal = null)
{
    private static readonly TimeSpan StallTimeout = TimeSpan.FromSeconds(20);
    private long _lastProgress;
    private long _highestReceived;
    private readonly long _requestedAt = Stopwatch.GetTimestamp();
    private BrowserDownloadRequest? _request = request;
    private DownloadDestination? _destination;
    internal string RequestAddress { get; } = request.Address.AbsoluteUri;
    internal string? SavedPath { get; private set; }
    internal bool HasDestination => _destination is not null;
    internal DownloadPhase Phase { get; private set; }
    internal string? Message { get; set; }
    internal long Received { get; private set; }
    internal long Total { get; private set; } = request.Total;

    internal async Task ChooseFolderAsync(string folder, string name, CancellationToken cancellation)
    {
        var destination = await Task.Run(() => DownloadDestination.Create(folder, name, journal), cancellation);
        if (Phase != DownloadPhase.Waiting || cancellation.IsCancellationRequested)
        {
            if (!await Task.Run(destination.DiscardAsync))
                Message = "No file was saved, but a staging folder could not be removed from the chosen location.";
            return;
        }
        _destination = destination;
        await _request!.StartAsync(destination.StagedPath);
        if (Phase != DownloadPhase.Waiting || cancellation.IsCancellationRequested) return;
        _lastProgress = Stopwatch.GetTimestamp();
        Phase = DownloadPhase.Transferring;
    }

    internal DownloadEnd? Poll()
    {
        if (Phase == DownloadPhase.Waiting)
            return Stopwatch.GetElapsedTime(_requestedAt) >= TimeSpan.FromMinutes(2)
                ? new(DownloadPhase.Cancelled, "The save request expired. Start the download again from the page.") : null;
        if (Phase != DownloadPhase.Transferring || _request is null) return null;
        try
        {
            var operation = _request.Operation;
            if (operation is null)
                return Stopwatch.GetElapsedTime(_lastProgress) >= StallTimeout
                    ? new(DownloadPhase.Failed, "The browser engine did not start the transfer. No file was saved.") : null;
            Received = operation.BytesReceived;
            Total = _request.Total >= 0 ? _request.Total : operation.TotalBytesToReceive;
            if (operation.State == CoreWebView2DownloadState.Interrupted)
                return new(DownloadPhase.Failed, "The browser engine interrupted the transfer. No file was saved.");
            if (operation.State == CoreWebView2DownloadState.Completed)
                return string.Equals(operation.ResultFilePath, _destination!.StagedPath, StringComparison.OrdinalIgnoreCase)
                    ? new(DownloadPhase.Saved, null)
                    : new(DownloadPhase.Failed, "The engine returned a different save path. No file was saved to your chosen location.");
            // A runtime retry can stay InProgress while its byte count resets or
            // stops. Repeated progress over the same bytes cannot keep it alive.
            if (Received > _highestReceived)
            {
                _highestReceived = Received;
                _lastProgress = Stopwatch.GetTimestamp();
            }
            if (Stopwatch.GetElapsedTime(_lastProgress) >= StallTimeout)
                return new(DownloadPhase.Failed, "The transfer stopped making progress. No file was saved. Start it again from the page.");
        }
        catch (Exception ex) when (IsError(ex))
        {
            TraceError(ex);
            return new(DownloadPhase.Failed, "The browser engine stopped responding. No file was saved.");
        }
        return null;
    }

    internal async Task FinishAsync(DownloadPhase result, string? message)
    {
        Phase = DownloadPhase.Finishing;
        Message = null;
        if (result != DownloadPhase.Saved)
        {
            try { if (_request is not null) await _request.CancelAsync(); }
            catch (Exception ex) when (IsError(ex)) { TraceError(ex); }
        }
        _request?.Dispose();
        _request = null;
        if (_destination is { } destination)
        {
            _destination = null;
            if (result == DownloadPhase.Saved)
            {
                try
                {
                    await Task.Run(() => destination.Commit(Received, Total));
                    SavedPath = destination.FinalPath;
                    message = "Saved to " + destination.FinalPath;
                }
                catch (Exception ex) when (IsError(ex))
                {
                    result = DownloadPhase.Failed;
                    message = ErrorMessage(ex, "Couldn't finish saving to the chosen folder. No file was saved.");
                }
            }
            if (!await Task.Run(destination.DiscardAsync))
                message += " A staging folder could not be removed from the chosen location.";
        }
        Phase = result;
        Message = message;
    }

    internal static bool IsError(Exception ex) => ex is IOException or UnauthorizedAccessException or Win32Exception or
        COMException or InvalidOperationException or ArgumentException or NotSupportedException or TimeoutException;

    internal static string ErrorMessage(Exception ex, string fallback)
    {
        TraceError(ex);
        if (ex is DownloadLocationException location) return location.Message;
        return (ex is Win32Exception win32 ? win32.NativeErrorCode : ex.HResult & 0xffff) switch
        {
            39 or 112 => "There isn't enough free space in this location. No file was saved.",
            5 => "Windows denied access to this location. Choose another folder.",
            _ => fallback,
        };
    }

    internal static void TraceError(Exception ex) => Debug.WriteLine($"Browser Downloads: {ex.GetType().Name} (0x{ex.HResult:X8})");
}
