using System.Globalization;
using System.Net.Http.Headers;
using System.Text.Json;
using Makaw.Desktop.Domain;
using Microsoft.Web.WebView2.Core;

namespace Makaw.Desktop.Platform;

// DownloadStarting fires too late to prevent an unapproved body from reaching
// disk. Hold document responses with attachment headers at WebView2's response
// interception boundary instead. This adapter is enabled only in Downloads QA.
internal sealed class BrowserAttachmentGate(CoreWebView2 core,
    Func<Uri, BrowserDownloadRequest?, bool> offer, Action<Exception> failed) : IDisposable
{
    private sealed record Header(string name, string value);
    private static readonly TimeSpan CommandTimeout = TimeSpan.FromSeconds(15);
    private CoreWebView2DevToolsProtocolEventReceiver? _receiver;
    private string? _mainFrame;
    private BrowserDownloadRequest? _offer;
    private bool _disposed;

    internal async Task EnableAsync(CancellationToken lifetime)
    {
        using var tree = JsonDocument.Parse(await SendAsync("Page.getFrameTree", new { }).WaitAsync(lifetime));
        _mainFrame = tree.RootElement.GetProperty("frameTree").GetProperty("frame").GetProperty("id").GetString()
            ?? throw new InvalidOperationException("The browser has no primary frame.");
        if (_disposed || lifetime.IsCancellationRequested) return;
        _receiver = core.GetDevToolsProtocolEventReceiver("Fetch.requestPaused");
        _receiver.DevToolsProtocolEventReceived += OnResponse;
        await SendAsync("Fetch.enable", new { patterns = new[] { new { resourceType = "Document", requestStage = "Response" } } })
            .WaitAsync(lifetime);
    }

    internal bool TryAccept(NativeDownloadStartingArgs args, NativeDownloadOperation operation)
    {
        if (_disposed || _offer?.TryAccept(args, operation) != true) return false;
        _offer = null;
        return true;
    }

    private async void OnResponse(CoreWebView2 sender, CoreWebView2DevToolsProtocolEventReceivedEventArgs args)
    {
        if (_disposed) return;
        string? requestId = null;
        try
        {
            using var message = JsonDocument.Parse(args.ParameterObjectAsJson);
            var response = message.RootElement;
            requestId = response.GetProperty("requestId").GetString() ?? throw new JsonException("Missing request identity.");
            if (!response.TryGetProperty("responseHeaders", out var fields) ||
                !response.TryGetProperty("responseStatusCode", out var status) || status.GetInt32() is >= 300 and < 400)
            {
                await ContinueAsync(requestId);
                return;
            }

            var headers = fields.EnumerateArray().Select(field => new Header(field.GetProperty("name").GetString()!,
                field.GetProperty("value").GetString()!)).ToArray();
            var dispositions = headers.Where(field => field.name.Equals("Content-Disposition", StringComparison.OrdinalIgnoreCase)).ToArray();
            if (!dispositions.Any(field => field.value.TrimStart().StartsWith("attachment", StringComparison.OrdinalIgnoreCase)))
            {
                await ContinueAsync(requestId);
                return;
            }

            var request = response.GetProperty("request");
            if (!Uri.TryCreate(request.GetProperty("url").GetString(), UriKind.Absolute, out var address) ||
                !BrowserAddress.Allows(address) || response.GetProperty("frameId").GetString() != _mainFrame)
            {
                await AbortAsync(requestId);
                return;
            }

            var pending = status.GetInt32() == 200 && request.GetProperty("method").GetString() == "GET" && dispositions.Length == 1 &&
                ContentDispositionHeaderValue.TryParse(dispositions[0].value, out var disposition) &&
                disposition.DispositionType.Equals("attachment", StringComparison.OrdinalIgnoreCase) &&
                !disposition.Parameters.Any(parameter => parameter.Name.Equals("makaw-approval", StringComparison.OrdinalIgnoreCase)) &&
                !disposition.Parameters.GroupBy(parameter => parameter.Name, StringComparer.OrdinalIgnoreCase).Any(group => group.Count() > 1) &&
                (disposition.FileNameStar ?? disposition.FileName?.Trim('"')) is { } name && BrowserDownloadName.IsAllowed(name)
                ? MakeOffer(requestId, address, name, status.GetInt32(), dispositions[0], headers, response) : null;
            if (offer(address, pending) && pending is not null) _offer = pending;
            else await AbortAsync(requestId);
        }
        catch (Exception ex) when (ex is JsonException or KeyNotFoundException or IOException or ArgumentException or
            System.Runtime.InteropServices.COMException or InvalidOperationException or TimeoutException)
        {
            if (requestId is not null && !_disposed) await TryAbortAsync(requestId);
            if (!_disposed) failed(ex);
        }
    }

    private BrowserDownloadRequest MakeOffer(string id, Uri address, string name, int code, Header original, Header[] headers,
        JsonElement response)
    {
        var length = headers.FirstOrDefault(field => field.name.Equals("Content-Length", StringComparison.OrdinalIgnoreCase));
        var total = length is not null && long.TryParse(length.value, NumberStyles.None, CultureInfo.InvariantCulture, out var size)
            ? size : -1;
        var phrase = response.TryGetProperty("responseStatusText", out var statusText) ? statusText.GetString() : null;
        return new(address, name, total, original.value, stamped => SettleAsync(id, code, phrase, original, headers, stamped));
    }

    private async Task SettleAsync(string id, int code, string? phrase, Header original, Header[] headers, string? stamped)
    {
        if (stamped is null) { await AbortAsync(id); return; }
        try
        {
            // Preserve original status and headers, including repeated ones such
            // as Set-Cookie. Only add an in-memory, single-response permit.
            var approved = headers.Select(field => field == original ? original with { value = stamped } : field).ToArray();
            await SendAsync("Fetch.continueResponse", new { requestId = id, responseCode = code, responsePhrase = phrase ?? "OK", responseHeaders = approved });
        }
        catch
        {
            await TryAbortAsync(id);
            throw;
        }
    }

    private Task ContinueAsync(string id) => SendAsync("Fetch.continueRequest", new { requestId = id });
    private Task AbortAsync(string id) => SendAsync("Fetch.failRequest", new { requestId = id, errorReason = "Aborted" });

    private async Task TryAbortAsync(string id)
    {
        try { await AbortAsync(id); }
        catch (Exception ex) when (ex is ArgumentException or System.Runtime.InteropServices.COMException or
            InvalidOperationException or TimeoutException) { }
    }

    private Task<string> SendAsync(string method, object parameters) => core.CallDevToolsProtocolMethodAsync(method,
        JsonSerializer.Serialize(parameters)).AsTask().WaitAsync(CommandTimeout);

    public void Dispose()
    {
        _disposed = true;
        if (_receiver is not null) _receiver.DevToolsProtocolEventReceived -= OnResponse;
        _receiver = null;
        _offer?.Dispose();
        _offer = null;
    }
}
