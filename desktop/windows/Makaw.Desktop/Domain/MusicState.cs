using System.ComponentModel;

namespace Makaw.Desktop.Domain;

internal sealed record MusicTrack(string Path, string FileName, string ContentType, string Title,
    string Artist, TimeSpan? Duration, string Album = "", string Genre = "", uint Year = 0) : INotifyPropertyChanged
{
    private object? _artworkSource;
    private bool _isActiveTrack;
    private string _playCountBadge = "";

    public string ArtistLabel => string.IsNullOrWhiteSpace(Artist) ? "—" : Artist;
    public string AlbumLabel => string.IsNullOrWhiteSpace(Album) ? "—" : Album;
    public string ArtistAlbumLabel => string.IsNullOrWhiteSpace(Album) ? ArtistLabel : $"{ArtistLabel} · {Album}";
    public string FormatBadge => System.IO.Path.GetExtension(FileName).TrimStart('.').ToUpperInvariant();
    public string DurationLabel => Duration is { } duration ? FormatTime(duration) : "—";
    public bool NeedsAttention => string.IsNullOrWhiteSpace(Artist) || string.IsNullOrWhiteSpace(Album);
    public bool IsLossless => System.IO.Path.GetExtension(FileName).ToLowerInvariant() is ".flac" or ".wav";

    public object? ArtworkSource
    {
        get => _artworkSource;
        internal set
        {
            if (ReferenceEquals(_artworkSource, value)) return;
            _artworkSource = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ArtworkSource)));
        }
    }

    public bool IsActiveTrack
    {
        get => _isActiveTrack;
        internal set
        {
            if (_isActiveTrack == value) return;
            _isActiveTrack = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsActiveTrack)));
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ActiveGlyphOpacity)));
        }
    }

    public double ActiveGlyphOpacity => _isActiveTrack ? 1.0 : 0.0;

    public string PlayCountBadge
    {
        get => _playCountBadge;
        internal set
        {
            if (_playCountBadge == value) return;
            _playCountBadge = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(PlayCountBadge)));
        }
    }

    public bool Equals(MusicTrack? other) =>
        other is not null &&
        string.Equals(Path, other.Path, StringComparison.OrdinalIgnoreCase) &&
        Title == other.Title &&
        Artist == other.Artist &&
        Album == other.Album &&
        Genre == other.Genre &&
        Year == other.Year;

    public override int GetHashCode() =>
        HashCode.Combine(StringComparer.OrdinalIgnoreCase.GetHashCode(Path), Title, Artist, Album);

    public event PropertyChangedEventHandler? PropertyChanged;

    internal static string? ContentTypeFor(string name) => System.IO.Path.GetExtension(name).ToLowerInvariant() switch
    {
        ".mp3" => "audio/mpeg",
        ".wav" => "audio/wav",
        ".m4a" => "audio/mp4",
        ".flac" => "audio/flac",
        ".aac" => "audio/aac",
        ".ogg" or ".opus" => "audio/ogg",
        ".wma" => "audio/x-ms-wma",
        _ => null,
    };

    internal bool Matches(string query) => Title.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        Artist.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        Album.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        Genre.Contains(query, StringComparison.OrdinalIgnoreCase) ||
        FileName.Contains(query, StringComparison.OrdinalIgnoreCase);

    public static string FormatTime(TimeSpan time) => $"{(long)time.TotalMinutes}:{time.Seconds:00}";
}

internal sealed record MusicCollection(string Root, IReadOnlyList<MusicTrack> Tracks, bool IsPartial);

internal enum MusicPlaybackState { Opening, Playing, Paused, Ended, Failed }

internal sealed record MusicPlayback(MusicPlaybackState State, TimeSpan Position, TimeSpan Duration, bool CanSeek);
