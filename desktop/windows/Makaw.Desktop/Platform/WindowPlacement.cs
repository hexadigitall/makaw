using System.Runtime.InteropServices;
using Makaw.Desktop.Domain;
using Microsoft.UI.Windowing;
using Windows.Graphics;

namespace Makaw.Desktop.Platform;

internal static class WindowPlacement
{
    public static RectInt32 Restore(AppWindow window, nint handle, WindowState? saved)
    {
        var scale = Math.Max(GetDpiForWindow(handle), 96u) / 96d;
        var work = (saved is { Width: > 0, Height: > 0 }
            ? DisplayArea.GetFromRect(new RectInt32(saved.X, saved.Y, saved.Width, saved.Height), DisplayAreaFallback.Primary)
            : DisplayArea.Primary).WorkArea;
        var width = Math.Min(work.Width, Math.Max((int)(560 * scale), saved?.Width ?? (int)(1280 * scale)));
        var height = Math.Min(work.Height, Math.Max((int)(420 * scale), saved?.Height ?? (int)(800 * scale)));
        var x = Math.Clamp(saved?.X ?? work.X + (work.Width - width) / 2, work.X, work.X + work.Width - width);
        var y = Math.Clamp(saved?.Y ?? work.Y + (work.Height - height) / 2, work.Y, work.Y + work.Height - height);
        var bounds = new RectInt32(x, y, width, height);
        window.MoveAndResize(bounds);
        if (saved?.Maximized is true && window.Presenter is OverlappedPresenter presenter)
        {
            presenter.Maximize();
        }

        return bounds;
    }

    public static RectInt32 GetBounds(AppWindow window)
        => new(window.Position.X, window.Position.Y, window.Size.Width, window.Size.Height);

    public static double DpiScale(nint handle) => Math.Max(GetDpiForWindow(handle), 96u) / 96d;

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint handle);
}
