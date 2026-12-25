namespace Makaw.Desktop.Platform;

// A response is held before WebView2 turns its body into a download. The random
// parameter added at approval binds the later engine event to that exact response.
internal sealed class BrowserDownloadRequest(Uri address, string name, long total, string disposition,
    Func<string?, Task> settle) : IDisposable
{
    private readonly string _approvedDisposition = $"{disposition}; makaw-approval={Guid.NewGuid():N}";
    private Func<string?, Task>? _settle = settle;
    private Task _decision = Task.CompletedTask;
    private string? _approvedPath;
    internal Uri Address { get; } = address;
    internal string Name { get; } = name;
    internal long Total { get; } = total;
    internal NativeDownloadOperation? Operation { get; private set; }

    internal Task StartAsync(string path)
    {
        var decide = _settle ?? throw new InvalidOperationException("This response is no longer waiting for approval.");
        _settle = null;
        _approvedPath = path;
        return _decision = decide(_approvedDisposition);
    }

    internal bool TryAccept(NativeDownloadStartingArgs args, NativeDownloadOperation operation)
    {
        if (_approvedPath is not { } path) return false;
        if (operation.ContentDisposition != _approvedDisposition ||
            !Uri.TryCreate(operation.Uri, UriKind.Absolute, out var target) || !SameAddress(Address, target) ||
            (Total >= 0 && operation.TotalBytesToReceive != Total)) return false;

        _approvedPath = null;
        Operation = operation;
        args.SetResultFilePath(path);
        args.SetCancel(false);
        return true;
    }

    internal Task CancelAsync()
    {
        _approvedPath = null;
        var decide = _settle;
        _settle = null;
        if (decide is not null) return _decision = decide(null);
        Operation?.Cancel();
        return _decision;
    }

    public void Dispose()
    {
        Operation?.Dispose();
        Operation = null;
    }

    internal static bool SameAddress(Uri a, Uri b) => Uri.Compare(a, b, UriComponents.HttpRequestUrl,
        UriFormat.UriEscaped, StringComparison.Ordinal) == 0;
}
