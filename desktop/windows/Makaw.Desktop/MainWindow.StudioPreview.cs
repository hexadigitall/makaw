using Makaw.Desktop.Platform;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Makaw.Desktop;

public sealed partial class MainWindow
{
    private StudioPreviewServer? _studioPreviewServer;
    private bool _studioPreviewVisible;
    private bool _studioPreviewWebInitialized;

    private Control[] RegisterStudioPreviewCommands()
    {
        if (!_unified) return [];

        Add("StudioPreviewToggle", () => _ = ToggleStudioPreviewAsync(),
            () => InStudio && _studio.Project is not null && !_closing && !_studioClosePrompt);
        Add("StudioPreviewReload", ReloadStudioPreview,
            () => InStudio && _studioPreviewVisible && _studioPreviewServer is not null);
        Add("StudioPreviewOpenBrowser", OpenStudioPreviewInBrowser,
            () => InStudio && _studioPreviewVisible && _studioPreviewServer is not null);
        Add("StudioPreviewStop", StopStudioPreview,
            () => InStudio && _studioPreviewVisible);

        StudioPreviewToggleButton.Visibility = Visibility.Visible;
        return [StudioPreviewToggleButton, StudioPreviewReloadButton, StudioPreviewOpenBrowserButton, StudioPreviewStopButton];
    }

    private async Task ToggleStudioPreviewAsync()
    {
        if (_studioPreviewVisible)
        {
            StopStudioPreview();
            return;
        }
        if (_studio.Project is not { } project) return;

        // Share the right pane cleanly with Git so the code editor keeps full breathing room.
        if (_studioGitOpen)
        {
            _studioGitOpen = false;
            StudioGitDrawer.Visibility = Visibility.Collapsed;
        }

        try
        {
            _studioPreviewServer?.Dispose();
            _studioPreviewServer = StudioPreviewServer.Start(project.Root, _studio.Document?.Path);
        }
        catch (Exception ex)
        {
            StudioMessageText($"Couldn’t start preview server: {ex.Message}");
            StopStudioPreview();
            return;
        }

        _studioPreviewVisible = true;
        StudioPreviewUrlText.Text = _studioPreviewServer.EntryUrl.AbsoluteUri;
        StudioPreviewDrawer.Visibility = Visibility.Visible;
        UpdateStudioRightPaneWidth();
        RefreshCommands();

        try
        {
            if (!_studioPreviewWebInitialized)
            {
                var env = await GetBrowserEnvironmentAsync();
                await StudioPreviewWebView.EnsureCoreWebView2Async(env);
                if (StudioPreviewWebView.CoreWebView2 is { } core)
                {
                    core.Settings.AreHostObjectsAllowed = false;
                    core.Settings.IsWebMessageEnabled = false;
                    core.Settings.AreDevToolsEnabled = false;
                    core.Settings.AreBrowserAcceleratorKeysEnabled = false;
                }
                _studioPreviewWebInitialized = true;
            }
            if (_studioPreviewVisible && _studioPreviewServer is not null)
            {
                StudioPreviewWebView.Source = _studioPreviewServer.EntryUrl;
                StudioMessageText($"Live preview serving {_studioPreviewServer.EntryUrl}");
            }
        }
        catch (Exception ex)
        {
            StudioMessageText($"Preview WebView unavailable ({ex.Message}); URL still live at {_studioPreviewServer.EntryUrl}");
        }
    }

    private void ReloadStudioPreview()
    {
        if (!_studioPreviewVisible || _studioPreviewServer is null) return;
        try
        {
            if (StudioPreviewWebView.CoreWebView2 is { } core) core.Reload();
            else StudioPreviewWebView.Source = _studioPreviewServer.EntryUrl;
        }
        catch { }
    }

    private void OpenStudioPreviewInBrowser()
    {
        if (_studioPreviewServer is { EntryUrl: { } url })
        {
            OpenUrlInActiveTab(url.AbsoluteUri);
        }
    }

    private void NotifyStudioPreviewFileSaved()
    {
        if (_studioPreviewVisible && _studioPreviewServer is not null)
        {
            ReloadStudioPreview();
        }
    }

    private void StopStudioPreview()
    {
        _studioPreviewVisible = false;
        if (_studioPreviewWebInitialized)
        {
            try { StudioPreviewWebView.Source = new Uri("about:blank"); } catch { }
        }
        _studioPreviewServer?.Dispose();
        _studioPreviewServer = null;
        StudioPreviewUrlText.Text = "Stopped";
        StudioPreviewDrawer.Visibility = Visibility.Collapsed;
        UpdateStudioRightPaneWidth();
        RefreshCommands();
    }
}
