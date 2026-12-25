using System.Diagnostics;
using Makaw.Desktop.Domain;
using Windows.Media;
using Windows.Media.Audio;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Media.Render;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Makaw.Desktop.Platform;

internal sealed class MusicPlayer : IDisposable
{
    private readonly MediaPlayer _engine;
    private readonly MediaSource _source;
    private readonly IRandomAccessStream _randomAccess;
    private readonly FileStream _stream;
    private readonly Stopwatch _opening = Stopwatch.StartNew();
    private readonly string? _sourcePath;
    private readonly Action? _onTogglePlayPause;
    private readonly Action? _onNext;
    private readonly Action? _onPrevious;
    private SystemMediaTransportControls? _smtc;
    private AudioGraph? _eqGraph;
    private AudioFileInputNode? _eqFileNode;
    private AudioDeviceOutputNode? _eqOutputNode;
    private EqualizerEffectDefinition? _eqLowDef;
    private EqualizerEffectDefinition? _eqHighDef;
    private bool _usingEqGraph;
    private bool _eqPlaying;
    private double _eqPreampGain = 1.0;
    private bool _playRequested;
    private int _eqApplyGeneration;
    private double _volume;
    private int _failure;
    private int _ended;
    private bool _opened;
    private bool _disposed;

    internal bool IsHardwareEqActive => _usingEqGraph;

    internal MusicPlayer(FileStream stream, string contentType, double volume,
        string? title = null, string? artist = null, string? album = null,
        Action? onTogglePlayPause = null, Action? onNext = null, Action? onPrevious = null,
        string? sourcePath = null)
    {
        _stream = stream;
        _randomAccess = stream.AsRandomAccessStream();
        _volume = Math.Clamp(volume, 0.0, 1.0);
        _sourcePath = sourcePath;
        _onTogglePlayPause = onTogglePlayPause;
        _onNext = onNext;
        _onPrevious = onPrevious;
        try
        {
            _source = MediaSource.CreateFromStream(_randomAccess, contentType);
            try
            {
                _engine = new MediaPlayer { AutoPlay = false, Volume = _volume };
                try
                {
                    _engine.CommandManager.IsEnabled = false;
                    _engine.MediaFailed += OnFailed;
                    _engine.MediaEnded += OnEnded;
                    _engine.Source = _source;
                    ConfigureSmtc(title, artist, album);
                }
                catch { _engine.Dispose(); throw; }
            }
            catch { _source.Dispose(); throw; }
        }
        catch { _randomAccess.Dispose(); throw; }
    }

    internal async Task<(bool Active, string Status)> ApplyEqualizerAsync(AudioEqualizerProfile profile)
    {
        if (_disposed) return (false, "Player closed.");
        var applyGen = Interlocked.Increment(ref _eqApplyGeneration);
        var normalized = AudioEqualizerService.Normalize(profile);

        if (!normalized.Enabled)
        {
            _eqPreampGain = 1.0;
            if (_usingEqGraph && _eqFileNode is { } node)
            {
                var wasPlaying = _playRequested || _eqPlaying;
                var pos = node.Position;
                DisposeEqGraph();
                try
                {
                    if (_engine.PlaybackSession.CanSeek && _engine.PlaybackSession.NaturalDuration > TimeSpan.Zero)
                    {
                        var clamped = Math.Clamp(pos.Ticks, 0, _engine.PlaybackSession.NaturalDuration.Ticks);
                        _engine.PlaybackSession.Position = TimeSpan.FromTicks(clamped);
                    }
                    if (wasPlaying) Play(); else Pause();
                }
                catch { }
            }
            return (false, "Equalizer bypassed (MediaPlayer direct).");
        }

        if (_usingEqGraph && _eqLowDef is not null && _eqHighDef is not null && _eqFileNode is not null)
        {
            try
            {
                ApplyBands(_eqLowDef, _eqHighDef, _eqFileNode, normalized);
                return (true, $"Hardware DSP EQ active ({normalized.PresetName}).");
            }
            catch { }
        }

        if (string.IsNullOrWhiteSpace(_sourcePath) || !File.Exists(_sourcePath))
        {
            return (false, "Saved preset (no local file path for AudioGraph DSP).");
        }

        try
        {
            var settings = new AudioGraphSettings(AudioRenderCategory.Media);
            var graphResult = await AudioGraph.CreateAsync(settings);
            if (_disposed || applyGen != Volatile.Read(ref _eqApplyGeneration))
            {
                try { graphResult.Graph?.Dispose(); } catch { }
                return (false, "Equalizer update superseded.");
            }
            if (graphResult.Status != AudioGraphCreationStatus.Success || graphResult.Graph is not { } graph)
            {
                return (false, "Hardware AudioGraph unavailable on this audio device — preset saved; playing via MediaPlayer.");
            }

            AudioDeviceOutputNode? outNode = null;
            AudioFileInputNode? fileNode = null;
            try
            {
                var outResult = await graph.CreateDeviceOutputNodeAsync();
                if (_disposed || applyGen != Volatile.Read(ref _eqApplyGeneration))
                {
                    try { outResult.DeviceOutputNode?.Dispose(); } catch { }
                    try { graph.Dispose(); } catch { }
                    return (false, "Equalizer update superseded.");
                }
                if (outResult.Status != AudioDeviceNodeCreationStatus.Success || outResult.DeviceOutputNode is null)
                {
                    graph.Dispose();
                    return (false, "No audio output endpoint available — preset saved; playing via MediaPlayer.");
                }
                outNode = outResult.DeviceOutputNode;

                var storage = await StorageFile.GetFileFromPathAsync(_sourcePath);
                if (_disposed || applyGen != Volatile.Read(ref _eqApplyGeneration))
                {
                    try { outNode.Dispose(); } catch { }
                    try { graph.Dispose(); } catch { }
                    return (false, "Equalizer update superseded.");
                }
                var fileResult = await graph.CreateFileInputNodeAsync(storage);
                if (_disposed || applyGen != Volatile.Read(ref _eqApplyGeneration))
                {
                    try { fileResult.FileInputNode?.Dispose(); } catch { }
                    try { outNode.Dispose(); } catch { }
                    try { graph.Dispose(); } catch { }
                    return (false, "Equalizer update superseded.");
                }
                if (fileResult.Status != AudioFileNodeCreationStatus.Success || fileResult.FileInputNode is null)
                {
                    outNode.Dispose();
                    graph.Dispose();
                    return (false, "Codec not supported by AudioGraph DSP — preset saved; playing via MediaPlayer.");
                }
                fileNode = fileResult.FileInputNode;

                var lowDef = new EqualizerEffectDefinition(graph);
                var highDef = new EqualizerEffectDefinition(graph);
                ApplyBands(lowDef, highDef, fileNode, normalized);

                fileNode.EffectDefinitions.Add(lowDef);
                fileNode.EffectDefinitions.Add(highDef);
                fileNode.AddOutgoingConnection(outNode);
                fileNode.FileCompleted += OnEqFileCompleted;

                var wasPlaying = _playRequested || _engine.PlaybackSession.PlaybackState == MediaPlaybackState.Playing;
                var currentPos = _engine.PlaybackSession.Position;
                if (currentPos > TimeSpan.Zero && fileNode.Duration > TimeSpan.Zero)
                {
                    var clamped = Math.Clamp(currentPos.Ticks, 0, Math.Max(0, fileNode.Duration.Ticks - TimeSpan.TicksPerMillisecond));
                    fileNode.Seek(TimeSpan.FromTicks(clamped));
                }

                _engine.Pause();
                DisposeEqGraph();
                _eqGraph = graph;
                _eqFileNode = fileNode;
                _eqOutputNode = outNode;
                _eqLowDef = lowDef;
                _eqHighDef = highDef;
                _usingEqGraph = true;
                _eqPlaying = wasPlaying;
                _opened = true;

                if (wasPlaying)
                {
                    graph.Start();
                    if (_smtc is { } smtc)
                    {
                        try { smtc.PlaybackStatus = MediaPlaybackStatus.Playing; } catch { }
                    }
                }

                return (true, $"Hardware 5-Band DSP EQ active ({normalized.PresetName}).");
            }
            catch
            {
                try { fileNode?.Dispose(); } catch { }
                try { outNode?.Dispose(); } catch { }
                try { graph.Dispose(); } catch { }
                return (false, "Hardware AudioGraph unavailable — preset saved; playing via MediaPlayer.");
            }
        }
        catch
        {
            return (false, "Hardware AudioGraph unavailable — preset saved; playing via MediaPlayer.");
        }
    }

    private void ApplyBands(EqualizerEffectDefinition lowDef, EqualizerEffectDefinition highDef,
        AudioFileInputNode fileNode, AudioEqualizerProfile profile)
    {
        for (var i = 0; i < 4 && i < lowDef.Bands.Count; i++)
        {
            lowDef.Bands[i].FrequencyCenter = AudioEqualizerService.StandardBandHz[i];
            lowDef.Bands[i].Bandwidth = 1.5;
            lowDef.Bands[i].Gain = AudioEqualizerService.DbToLinearGain(profile.BandGainsDb[i]);
        }

        if (highDef.Bands.Count > 0)
        {
            highDef.Bands[0].FrequencyCenter = AudioEqualizerService.StandardBandHz[4];
            highDef.Bands[0].Bandwidth = 1.5;
            highDef.Bands[0].Gain = AudioEqualizerService.DbToLinearGain(profile.BandGainsDb[4]);
            for (var i = 1; i < highDef.Bands.Count; i++)
            {
                highDef.Bands[i].FrequencyCenter = 16000.0;
                highDef.Bands[i].Bandwidth = 1.0;
                highDef.Bands[i].Gain = 1.0;
            }
        }

        _eqPreampGain = Math.Clamp(
            AudioEqualizerService.DbToLinearGain(profile.PreampDb + profile.LoudnessBoostDb * 0.6),
            0.126,
            2.2);
        fileNode.OutgoingGain = Math.Clamp(_volume * _eqPreampGain, 0.0, 2.2);
    }

    private void OnEqFileCompleted(AudioFileInputNode sender, object args)
    {
        Volatile.Write(ref _ended, 1);
        _playRequested = false;
        _eqPlaying = false;
        if (_smtc is { } smtc)
        {
            try { smtc.PlaybackStatus = MediaPlaybackStatus.Stopped; } catch { }
        }
    }

    private void DisposeEqGraph()
    {
        _usingEqGraph = false;
        _eqPlaying = false;
        if (_eqFileNode is { } fn)
        {
            try { fn.FileCompleted -= OnEqFileCompleted; } catch { }
            try { fn.Dispose(); } catch { }
        }
        try { _eqOutputNode?.Dispose(); } catch { }
        try { _eqGraph?.Stop(); } catch { }
        try { _eqGraph?.Dispose(); } catch { }
        _eqFileNode = null;
        _eqOutputNode = null;
        _eqLowDef = null;
        _eqHighDef = null;
        _eqGraph = null;
    }

    private void ConfigureSmtc(string? title, string? artist, string? album)
    {
        if (string.IsNullOrWhiteSpace(title) && _onTogglePlayPause is null && _onNext is null && _onPrevious is null)
            return;
        try
        {
            var smtc = _engine.SystemMediaTransportControls;
            smtc.IsEnabled = true;
            smtc.IsPlayEnabled = true;
            smtc.IsPauseEnabled = true;
            smtc.IsNextEnabled = _onNext is not null;
            smtc.IsPreviousEnabled = _onPrevious is not null;
            smtc.PlaybackStatus = MediaPlaybackStatus.Stopped;
            smtc.ButtonPressed += OnSmtcButtonPressed;
            _smtc = smtc;
            UpdateMetadata(title, artist, album, thumbnail: null);
        }
        catch { }
    }

    internal void UpdateMetadata(string? title, string? artist, string? album, RandomAccessStreamReference? thumbnail = null)
    {
        if (_smtc is not { } smtc) return;
        try
        {
            var updater = smtc.DisplayUpdater;
            updater.Type = MediaPlaybackType.Music;
            if (!string.IsNullOrWhiteSpace(title)) updater.MusicProperties.Title = title;
            if (!string.IsNullOrWhiteSpace(artist)) updater.MusicProperties.Artist = artist;
            if (!string.IsNullOrWhiteSpace(album)) updater.MusicProperties.AlbumTitle = album;
            if (thumbnail is not null) updater.Thumbnail = thumbnail;
            updater.Update();
        }
        catch { }
    }

    private void OnSmtcButtonPressed(SystemMediaTransportControls sender, SystemMediaTransportControlsButtonPressedEventArgs args)
    {
        switch (args.Button)
        {
            case SystemMediaTransportControlsButton.Play:
            case SystemMediaTransportControlsButton.Pause:
                _onTogglePlayPause?.Invoke();
                break;
            case SystemMediaTransportControlsButton.Next:
                _onNext?.Invoke();
                break;
            case SystemMediaTransportControlsButton.Previous:
                _onPrevious?.Invoke();
                break;
        }
    }

    internal void Play()
    {
        _playRequested = true;
        if (_usingEqGraph && _eqGraph is not null && _eqFileNode is not null)
        {
            if (Interlocked.Exchange(ref _ended, 0) != 0)
                _eqFileNode.Seek(TimeSpan.Zero);
            _eqGraph.Start();
            _eqPlaying = true;
            if (_smtc is not null)
            {
                try { _smtc.PlaybackStatus = MediaPlaybackStatus.Playing; } catch { }
            }
            return;
        }

        if (Interlocked.Exchange(ref _ended, 0) != 0)
            _engine.PlaybackSession.Position = TimeSpan.Zero;
        _engine.Play();
        if (_smtc is not null)
        {
            try { _smtc.PlaybackStatus = MediaPlaybackStatus.Playing; } catch { }
        }
    }

    internal void Pause()
    {
        _playRequested = false;
        if (_usingEqGraph && _eqGraph is not null)
        {
            _eqGraph.Stop();
            _eqPlaying = false;
            if (_smtc is not null)
            {
                try { _smtc.PlaybackStatus = MediaPlaybackStatus.Paused; } catch { }
            }
            return;
        }

        _engine.Pause();
        if (_smtc is not null)
        {
            try { _smtc.PlaybackStatus = MediaPlaybackStatus.Paused; } catch { }
        }
    }

    internal void SetVolume(double volume)
    {
        _volume = Math.Clamp(volume, 0.0, 1.0);
        if (_usingEqGraph && _eqFileNode is not null)
        {
            _eqFileNode.OutgoingGain = Math.Clamp(_volume * _eqPreampGain, 0.0, 2.0);
            return;
        }
        _engine.Volume = _volume;
    }

    internal void SeekBy(TimeSpan amount)
    {
        if (_usingEqGraph && _eqFileNode is not null)
        {
            if (_eqFileNode.Duration <= TimeSpan.Zero) return;
            var ticks = Math.Clamp((_eqFileNode.Position + amount).Ticks, 0, Math.Max(0, _eqFileNode.Duration.Ticks - TimeSpan.TicksPerMillisecond));
            Volatile.Write(ref _ended, 0);
            _eqFileNode.Seek(TimeSpan.FromTicks(ticks));
            return;
        }

        var session = _engine.PlaybackSession;
        if (!session.CanSeek || session.NaturalDuration <= TimeSpan.Zero) return;
        var mpTicks = Math.Clamp((session.Position + amount).Ticks, 0, Math.Max(0, session.NaturalDuration.Ticks - TimeSpan.TicksPerMillisecond));
        Volatile.Write(ref _ended, 0);
        session.Position = TimeSpan.FromTicks(mpTicks);
    }

    internal void SeekTo(TimeSpan position)
    {
        if (_usingEqGraph && _eqFileNode is not null)
        {
            if (_eqFileNode.Duration <= TimeSpan.Zero) return;
            var ticks = Math.Clamp(position.Ticks, 0, Math.Max(0, _eqFileNode.Duration.Ticks - TimeSpan.TicksPerMillisecond));
            Volatile.Write(ref _ended, 0);
            _eqFileNode.Seek(TimeSpan.FromTicks(ticks));
            return;
        }

        var session = _engine.PlaybackSession;
        if (!session.CanSeek || session.NaturalDuration <= TimeSpan.Zero) return;
        var mpTicks = Math.Clamp(position.Ticks, 0, Math.Max(0, session.NaturalDuration.Ticks - TimeSpan.TicksPerMillisecond));
        Volatile.Write(ref _ended, 0);
        session.Position = TimeSpan.FromTicks(mpTicks);
    }

    internal MusicPlayback Read()
    {
        if (_usingEqGraph && _eqFileNode is not null)
        {
            var dur = _eqFileNode.Duration;
            var state = Volatile.Read(ref _ended) != 0
                ? MusicPlaybackState.Ended
                : _eqPlaying ? MusicPlaybackState.Playing : MusicPlaybackState.Paused;
            return new MusicPlayback(
                state,
                state == MusicPlaybackState.Ended ? dur : _eqFileNode.Position,
                dur,
                dur > TimeSpan.Zero);
        }

        var session = _engine.PlaybackSession;
        var playback = session.PlaybackState;
        _opened |= playback is MediaPlaybackState.Playing or MediaPlaybackState.Paused;
        var mpState = Volatile.Read(ref _failure) != 0 || (!_opened && _opening.Elapsed > TimeSpan.FromSeconds(15))
            ? MusicPlaybackState.Failed
            : Volatile.Read(ref _ended) != 0 ? MusicPlaybackState.Ended : playback switch
            {
                MediaPlaybackState.Playing => MusicPlaybackState.Playing,
                MediaPlaybackState.Paused => MusicPlaybackState.Paused,
                _ => MusicPlaybackState.Opening,
            };
        return new MusicPlayback(mpState, mpState == MusicPlaybackState.Ended ? session.NaturalDuration : session.Position,
            session.NaturalDuration, session.CanSeek && mpState is MusicPlaybackState.Playing or MusicPlaybackState.Paused);
    }

    private void OnFailed(MediaPlayer sender, MediaPlayerFailedEventArgs args) => Volatile.Write(ref _failure, 1);
    private void OnEnded(MediaPlayer sender, object args)
    {
        Volatile.Write(ref _ended, 1);
        _playRequested = false;
        if (_smtc is { } smtc)
        {
            try { smtc.PlaybackStatus = MediaPlaybackStatus.Stopped; } catch { }
        }
    }

    public void Dispose()
    {
        _disposed = true;
        DisposeEqGraph();
        if (_smtc is { } smtc)
        {
            try
            {
                smtc.ButtonPressed -= OnSmtcButtonPressed;
                smtc.PlaybackStatus = MediaPlaybackStatus.Closed;
                smtc.IsEnabled = false;
            }
            catch { }
            _smtc = null;
        }
        _engine.MediaFailed -= OnFailed;
        _engine.MediaEnded -= OnEnded;
        try { _engine.Dispose(); }
        finally
        {
            try { _source.Dispose(); }
            finally
            {
                try { _randomAccess.Dispose(); }
                finally { _stream.Dispose(); }
            }
        }
    }
}
