using System.Runtime.CompilerServices;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;
using Windows.UI.Core;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Enhances WinUI 3 ScrollViewers with horizontal mouse-wheel / Shift+Wheel scrolling
/// across toolbars, tabs, sheets, slides, previews, and code/diff panes without trapping vertical wheels.
/// </summary>
internal static class ScrollEnhancer
{
    private sealed class AttachedMarker;
    private static readonly ConditionalWeakTable<ScrollViewer, AttachedMarker> Attached = new();

    internal static void AttachAll(DependencyObject? root)
    {
        if (root is null) return;
        if (root is ScrollViewer sv)
        {
            Attach(sv);
        }

        var count = VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < count; i++)
        {
            AttachAll(VisualTreeHelper.GetChild(root, i));
        }
    }

    internal static void Attach(ScrollViewer sv)
    {
        if (Attached.TryGetValue(sv, out _)) return;
        Attached.Add(sv, new AttachedMarker());
        sv.PointerWheelChanged += OnScrollViewerPointerWheelChanged;
    }

    private static void OnScrollViewerPointerWheelChanged(object sender, PointerRoutedEventArgs e)
    {
        if (sender is not ScrollViewer sv || sv.ScrollableWidth <= 0) return;

        var props = e.GetCurrentPoint(sv).Properties;
        var delta = props.MouseWheelDelta;
        if (delta == 0) return;

        var isHorizontalStrip = sv.VerticalScrollMode == ScrollMode.Disabled && sv.HorizontalScrollMode != ScrollMode.Disabled;
        var shiftDown = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift)
            .HasFlag(CoreVirtualKeyStates.Down);

        if (props.IsHorizontalMouseWheel)
        {
            var next = Math.Clamp(sv.HorizontalOffset + delta * 0.85, 0, sv.ScrollableWidth);
            sv.ChangeView(next, null, null, disableAnimation: true);
            e.Handled = true;
            return;
        }

        if (isHorizontalStrip || shiftDown)
        {
            var next = Math.Clamp(sv.HorizontalOffset - delta * 0.85, 0, sv.ScrollableWidth);
            sv.ChangeView(next, null, null, disableAnimation: true);
            e.Handled = true;
        }
    }
}
