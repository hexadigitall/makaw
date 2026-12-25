using System.ComponentModel;
using Microsoft.UI.Xaml.Media;

namespace Makaw.Desktop.Domain;

public sealed class VideoItem(
    string path,
    string fileName,
    string title,
    string contentType,
    string sizeLabel,
    string extensionBadge,
    TimeSpan? duration) : INotifyPropertyChanged
{
    private ImageSource? _thumbnail;
    private string _seriesBadge = "";
    private double _resumePercent;
    private string _resumeLabel = "";
    private bool _isWatched;

    public string Path { get; } = path;
    public string FileName { get; } = fileName;
    public string Title { get; } = title;
    public string ContentType { get; } = contentType;
    public string SizeLabel { get; } = sizeLabel;
    public string ExtensionBadge { get; } = extensionBadge;
    public TimeSpan? Duration { get; } = duration;

    public ImageSource? Thumbnail
    {
        get => _thumbnail;
        internal set
        {
            if (Equals(_thumbnail, value)) return;
            _thumbnail = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Thumbnail)));
        }
    }

    public string SeriesBadge
    {
        get => _seriesBadge;
        internal set
        {
            if (_seriesBadge == value) return;
            _seriesBadge = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(SeriesBadge)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(DisplaySubtitle)));
        }
    }

    public double ResumePercent
    {
        get => _resumePercent;
        internal set
        {
            var clamped = Math.Clamp(value, 0.0, 100.0);
            if (Math.Abs(_resumePercent - clamped) < 0.1) return;
            _resumePercent = clamped;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ResumePercent)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ResumeBarVisibility)));
        }
    }

    public Microsoft.UI.Xaml.Visibility ResumeBarVisibility =>
        _resumePercent > 1.0 ? Microsoft.UI.Xaml.Visibility.Visible : Microsoft.UI.Xaml.Visibility.Collapsed;

    public string ResumeLabel
    {
        get => _resumeLabel;
        internal set
        {
            if (_resumeLabel == value) return;
            _resumeLabel = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ResumeLabel)));
        }
    }

    public bool IsWatched
    {
        get => _isWatched;
        internal set
        {
            if (_isWatched == value) return;
            _isWatched = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsWatched)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(WatchedBadgeVisibility)));
        }
    }

    public Microsoft.UI.Xaml.Visibility WatchedBadgeVisibility =>
        _isWatched ? Microsoft.UI.Xaml.Visibility.Visible : Microsoft.UI.Xaml.Visibility.Collapsed;

    public string DurationLabel => Duration is { } d ? MusicTrack.FormatTime(d) : "";
    public string DurationBadge => string.IsNullOrEmpty(DurationLabel) ? ExtensionBadge : DurationLabel;
    public string SubtitleLabel => string.IsNullOrEmpty(DurationLabel)
        ? $"{ExtensionBadge} · {SizeLabel}"
        : $"{DurationLabel} · {ExtensionBadge} · {SizeLabel}";
    public string DisplaySubtitle => string.IsNullOrEmpty(_seriesBadge)
        ? SubtitleLabel
        : $"{_seriesBadge} · {SubtitleLabel}";

    public event PropertyChangedEventHandler? PropertyChanged;

    internal bool Matches(string query) =>
        Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        FileName.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        ExtensionBadge.Contains(query, StringComparison.OrdinalIgnoreCase);

    internal static string? VideoContentTypeFor(string name) =>
        System.IO.Path.GetExtension(name).ToLowerInvariant() switch
        {
            ".mp4" or ".m4v" => "video/mp4",
            ".mkv" => "video/x-matroska",
            ".webm" => "video/webm",
            ".mov" => "video/quicktime",
            ".wmv" => "video/x-ms-wmv",
            ".avi" => "video/x-msvideo",
            _ => null,
        };

    internal static bool IsVideoPath(string path) => VideoContentTypeFor(path) is not null;
}

public sealed class PhotoItem(
    string path,
    string fileName,
    string title,
    string sizeLabel,
    string dimensionsLabel,
    string extensionBadge) : INotifyPropertyChanged
{
    private ImageSource? _thumbnail;

    public string Path { get; } = path;
    public string FileName { get; } = fileName;
    public string Title { get; } = title;
    public string SizeLabel { get; } = sizeLabel;
    public string DimensionsLabel { get; } = dimensionsLabel;
    public string ExtensionBadge { get; } = extensionBadge;

    public ImageSource? Thumbnail
    {
        get => _thumbnail;
        internal set
        {
            if (Equals(_thumbnail, value)) return;
            _thumbnail = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Thumbnail)));
        }
    }

    public string SubtitleLabel => string.IsNullOrEmpty(DimensionsLabel)
        ? $"{ExtensionBadge} · {SizeLabel}"
        : $"{DimensionsLabel} · {SizeLabel}";

    public event PropertyChangedEventHandler? PropertyChanged;

    internal bool Matches(string query) =>
        Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        FileName.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        ExtensionBadge.Contains(query, StringComparison.OrdinalIgnoreCase);

    internal static bool IsPhotoPath(string path) =>
        System.IO.Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".jpg" or ".jpeg" or ".png" or ".webp" or ".bmp" or ".gif" or ".tif" or ".tiff" => true,
            _ => false,
        };
}

internal static class MediaSizeFormat
{
    internal static string Format(long bytes) => bytes switch
    {
        >= 1024L * 1024 * 1024 => $"{bytes / (1024d * 1024 * 1024):0.##} GB",
        >= 1024L * 1024 => $"{bytes / (1024d * 1024):0.#} MB",
        >= 1024L => $"{bytes / 1024d:0.#} KB",
        _ => $"{bytes} B",
    };
}

internal sealed record VideoCollection(string Root, IReadOnlyList<VideoItem> Videos, bool IsPartial);
internal sealed record PhotoCollection(string Root, IReadOnlyList<PhotoItem> Photos, bool IsPartial);
