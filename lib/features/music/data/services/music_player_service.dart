import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/platform/platform_paths.dart';
import '../../../../core/services/media_notification_service.dart';
import '../../../../core/utils/natural_sort.dart';
import '../../../../core/utils/stable_path_id.dart';
import '../../../../core/utils/media_filename_heuristics.dart';
import '../../../media/application/media_freshness_tracker.dart';
import '../../application/audio_tag_editor_service.dart';
import '../../application/music_smart_mixes.dart';
import '../../application/smart_shuffle.dart';
import '../../domain/entities/entities.dart';
export '../../application/audio_tag_editor_service.dart' show AudioTagMetadata;
export '../../application/music_smart_mixes.dart' show MusicSmartMix, SmartMixKind;
export '../../domain/entities/entities.dart';

/// Identifies where the current playback queue came from (Discover playlist,
/// user playlist, Downloads, Music Library, Cinema) so the player, mini
/// player and queue sheet can always show "Playing from <title>" and offer
/// one-tap navigation back to the source tool.
class PlaybackContext {
  final String playlistId;
  final String title;
  final String sourceName;
  final bool isDiscover;

  const PlaybackContext({
    required this.playlistId,
    required this.title,
    this.sourceName = '',
    this.isDiscover = false,
  });

  static const PlaybackContext library = PlaybackContext(
    playlistId: 'library',
    title: 'Music Library',
    sourceName: 'Makaw Music',
  );

  String get label => title.trim().isNotEmpty ? title.trim() : 'Music';
  String get sourceLabel => sourceName.trim();

  @override
  bool operator ==(Object other) =>
      other is PlaybackContext &&
      other.playlistId == playlistId &&
      other.title == title &&
      other.sourceName == sourceName &&
      other.isDiscover == isDiscover;

  @override
  int get hashCode => Object.hash(playlistId, title, sourceName, isDiscover);
}

/// Resolves an ephemeral stream sentinel (`yt-resolve:<videoId>`) to a fresh
/// playable audio URL right before playback.
typedef ExternalStreamResolver = Future<({String url, String format})?>
    Function(String videoId);

class MusicPlayerService extends ChangeNotifier {
  static MusicPlayerService? shared;

  MusicPlayerService() {
    shared = this;
    _setupPlayer();
  }

  Future<void> init() async {
    await _loadSettings();
    await _loadCachedSongs();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _sortMode = prefs.getString('music_sort_mode') ?? 'name';
      _bufferMs = prefs.getInt('music_buffer_ms') ?? 2000;
      _skipShortAudio = prefs.getBool('music_skip_short') ?? true;
      _crossfadeEnabled = prefs.getBool('music_crossfade') ?? false;
      _crossfadeSec = prefs.getInt('music_crossfade_sec') ?? 4;
      _autoFetchLyrics = prefs.getBool('music_auto_lyrics') ?? true;
      _saveLrcToFolder = prefs.getBool('music_save_lrc_folder') ?? true;
      _eqEnabled = prefs.getBool('music_eq_enabled') ?? false;
      _eqPreset = prefs.getString('music_eq_preset') ?? 'Flat';
      _bassBoost = prefs.getDouble('music_bass_boost') ?? 0.0;
      _loudnessGain = (prefs.getDouble('music_loudness_gain') ?? 0.0).clamp(0.0, 1.0);
      _gaplessEnabled = prefs.getBool('music_gapless') ?? true;
      // Smart shuffle is the default playback order; serial only when the
      // user explicitly untaps Shuffle (persisted below).
      _isShuffled = prefs.getString('music_shuffle_mode') != 'serial';
      await _loadPlayHistory(prefs);
      await loadTagOverrides();
      final savedBands = prefs.getString('music_eq_bands');
      if (savedBands != null) {
        _eqBandDb = (jsonDecode(savedBands) as List).map((e) => (e as num).toDouble()).toList();
      }
      final spd = prefs.getDouble('music_speed') ?? 1.0;
      if (spd != 1.0) {
        await player.setSpeed(spd.clamp(0.5, 2.0));
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveSettingsPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('music_sort_mode', _sortMode);
      await prefs.setInt('music_buffer_ms', _bufferMs);
      await prefs.setBool('music_skip_short', _skipShortAudio);
      await prefs.setBool('music_crossfade', _crossfadeEnabled);
      await prefs.setInt('music_crossfade_sec', _crossfadeSec);
      await prefs.setBool('music_auto_lyrics', _autoFetchLyrics);
      await prefs.setBool('music_save_lrc_folder', _saveLrcToFolder);
      await prefs.setBool('music_eq_enabled', _eqEnabled);
      await prefs.setString('music_eq_preset', _eqPreset);
      await prefs.setDouble('music_bass_boost', _bassBoost);
      await prefs.setDouble('music_loudness_gain', _loudnessGain);
      await prefs.setBool('music_gapless', _gaplessEnabled);
      await prefs.setString(
          'music_shuffle_mode', _isShuffled ? 'smart' : 'serial');
      await prefs.setString('music_eq_bands', jsonEncode(_eqBandDb));
      await prefs.setDouble('music_speed', player.speed);
    } catch (_) {}
  }

  Future<void> loadCachedSongs() => _loadCachedSongs();

  Future<void> _loadCachedSongs() async {
    await MediaFreshnessTracker.instance.load();
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('songList');
      if (cached != null) {
        final decoded = jsonDecode(cached) as List<dynamic>;
        _allSongs = decoded
            .map((e) => SongInfo.fromJson(Map<String, dynamic>.from(e as Map)))
            .where((s) =>
                !FileExclusionFilter.isPrivateManagedPath(s.filePath) &&
                !FileExclusionFilter.shouldExclude(s.filePath))
            .map(_applyTagOverride)
            .toList();
        _rebuildMultiFormatKeys(_allSongs);
        _applySort();
        notifyListeners();
      }
    } catch (_) {}
  }

  void _rebuildMultiFormatKeys(Iterable<SongInfo> songs) {
    _multiFormatKeys.clear();
    final songCounts = <String, int>{};
    for (final song in songs) {
      final normTitle = song.displayTitle.trim().toLowerCase();
      final normArtist = song.displayArtist.trim().toLowerCase();
      final baseKey = '$normTitle|$normArtist';
      songCounts[baseKey] = (songCounts[baseKey] ?? 0) + 1;
    }
    for (final e in songCounts.entries) {
      if (e.value > 1) {
        _multiFormatKeys.add(e.key);
      }
    }
  }

  Future<void> _saveSongsToCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_allSongs.map((s) => s.toJson()).toList());
      await prefs.setString('songList', encoded);
    } catch (_) {}
  }

  final AudioPlayer player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  VoidCallback? onNowPlaying;

  List<SongInfo> _allSongs = [];
  List<SongInfo> get allSongs => _allSongs;

  List<Playlist> _playlists = [];
  List<Playlist> get playlists => _playlists;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  String _scanError = '';
  String get scanError => _scanError;

  List<SongInfo> _queue = [];
  List<SongInfo> get queue => _queue;

  int _currentIndex = -1;
  int get currentIndex => _currentIndex;
  set currentIndex(int v) { _currentIndex = v; notifyListeners(); }
  SongInfo? get currentSong => _currentIndex >= 0 && _currentIndex < _queue.length ? _queue[_currentIndex] : null;

  bool _isShuffled = false;
  bool get isShuffled => _isShuffled;
  List<SongInfo>? _savedQueue;

  PlaybackContext? _playContext;
  PlaybackContext? get playContext => _playContext;

  ExternalStreamResolver? externalStreamResolver;
  int _playGeneration = 0;

  LoopMode _loopMode = LoopMode.all;
  LoopMode get loopMode => _loopMode;

  bool _isPlaying = false;
  bool get isPlaying => _isPlaying;

  Duration _position = Duration.zero;
  Duration get position => _position;
  Duration _duration = Duration.zero;
  Duration get duration => _duration;

  int _bufferMs = 2000;
  int get bufferMs => _bufferMs;

  static const String lyricsOffsetsPrefKey = 'music_lyrics_offset_v1';
  final Map<String, int> _lyricsOffsets = {};
  Map<String, AudioTagMetadata> _tagOverrides = {};

  AudioTagMetadata? tagOverrideForSong(String filePath) =>
      _tagOverrides[filePath.trim()];

  SongInfo _applyTagOverride(SongInfo song) {
    final ov = _tagOverrides[song.filePath];
    if (ov == null) return song;
    return song.copyWith(
      title: ov.title.isNotEmpty ? ov.title : song.title,
      artist: ov.artist.isNotEmpty ? ov.artist : song.artist,
      album: ov.album.isNotEmpty ? ov.album : song.album,
    );
  }
  void setBufferMs(int ms) {
    _bufferMs = ms;
    _saveSettingsPref();
    notifyListeners();
  }

  Future<void> setPlaybackSpeed(double speed) async {
    await player.setSpeed(speed.clamp(0.5, 2.0));
    await _saveSettingsPref();
    notifyListeners();
  }

  bool _skipShortAudio = true;
  bool get skipShortAudio => _skipShortAudio;
  void setSkipShortAudio(bool val) {
    _skipShortAudio = val;
    _saveSettingsPref();
    notifyListeners();
  }

  bool _crossfadeEnabled = false;
  bool get crossfadeEnabled => _crossfadeEnabled;
  int _crossfadeSec = 4;
  int get crossfadeSec => _crossfadeSec;
  void setCrossfade(bool enabled, [int? sec]) {
    _crossfadeEnabled = enabled;
    if (sec != null) _crossfadeSec = sec.clamp(1, 10);
    _saveSettingsPref();
    notifyListeners();
  }

  bool _gaplessEnabled = true;
  bool get gaplessEnabled => _gaplessEnabled;
  void setGaplessEnabled(bool val) {
    _gaplessEnabled = val;
    _saveSettingsPref();
    notifyListeners();
  }

  bool _autoFetchLyrics = true;
  bool get autoFetchLyrics => _autoFetchLyrics;
  void setAutoFetchLyrics(bool val) {
    _autoFetchLyrics = val;
    _saveSettingsPref();
    notifyListeners();
  }

  bool _saveLrcToFolder = true;
  bool get saveLrcToFolder => _saveLrcToFolder;
  void setSaveLrcToFolder(bool val) {
    _saveLrcToFolder = val;
    _saveSettingsPref();
    notifyListeners();
  }

  // Native Android Equalizer + BassBoost + LoudnessEnhancer state
  static const _audioFxChannel = MethodChannel('com.hexadigitall.makaw/audio_fx');
  @visibleForTesting
  bool debugForceAndroidAudioFx = false;
  @visibleForTesting
  bool debugSkipAudioPlayerPlayback = false;

  /// When set, scans without an explicit root override use these roots
  /// (host tests point it at temp directories).
  @visibleForTesting
  List<String>? debugScanRootsOverride;
  bool _eqEnabled = false;
  bool get eqEnabled => _eqEnabled;
  String _eqPreset = 'Flat';
  String get eqPreset => _eqPreset;
  double _bassBoost = 0.0;
  double get bassBoost => _bassBoost;
  double _loudnessGain = 0.0;
  double get loudnessGain => _loudnessGain;
  int _eqBandCount = 5;
  int get eqBandCount => _eqBandCount;
  List<int> _eqFreqsHz = [60, 230, 910, 3600, 14000];
  List<int> get eqFreqsHz => _eqFreqsHz;
  int _eqMinMb = -1500;
  int _eqMaxMb = 1500;
  List<double> _eqBandDb = [0, 0, 0, 0, 0];
  List<double> get eqBandDb => _eqBandDb;
  bool _eqSupported = Platform.isAndroid;
  bool get eqSupported => _eqSupported;

  static const Map<String, List<double>> eqPresets = {
    'Flat': [0, 0, 0, 0, 0],
    'Bass Boost': [6, 4, 0, 1, 2],
    'Rock': [5, 3, -1, 3, 5],
    'Pop': [-1, 2, 4, 2, -1],
    'Vocal': [-2, 1, 4, 3, 1],
    'Jazz': [3, 2, -1, 2, 4],
    'Classical': [4, 2, 0, 2, 5],
    'Electronic': [6, 3, 0, 2, 5],
    'Afrobeats': [6, 3, 1, 2, 4],
    'Cinema': [4, 2, 1, 3, 4],
  };

  Future<void> _attachAudioFx(int sessionId) async {
    if (!Platform.isAndroid || sessionId <= 0) return;
    try {
      final res = await _audioFxChannel.invokeMethod<Map<dynamic, dynamic>>(
        'attachSession',
        {'sessionId': sessionId},
      );
      if (res != null && res['supported'] == true) {
        _eqSupported = true;
        _eqBandCount = (res['bands'] as num?)?.toInt() ?? 5;
        _eqMinMb = (res['minLevel'] as num?)?.toInt() ?? -1500;
        _eqMaxMb = (res['maxLevel'] as num?)?.toInt() ?? 1500;
        final freqs = (res['freqsHz'] as List?)?.map((e) => (e as num).toInt()).toList();
        if (freqs != null && freqs.isNotEmpty) _eqFreqsHz = freqs;
        if (_eqBandDb.length != _eqBandCount) {
          _eqBandDb = List<double>.filled(_eqBandCount, 0.0);
        }
        await _applyAudioFx();
      }
    } catch (_) {}
  }

  Future<void> _applyAudioFx() async {
    if (!Platform.isAndroid && !debugForceAndroidAudioFx) return;
    try {
      await _audioFxChannel.invokeMethod('setEnabled', {'enabled': _eqEnabled});
      for (int i = 0; i < _eqBandDb.length && i < _eqBandCount; i++) {
        final mb = (_eqBandDb[i] * 100).round().clamp(_eqMinMb, _eqMaxMb);
        await _audioFxChannel.invokeMethod('setBandLevel', {'band': i, 'level': mb});
      }
      await _audioFxChannel.invokeMethod('setBassBoost', {
        'strength': (_bassBoost.clamp(0.0, 1.0) * 1000).round(),
      });
      await _audioFxChannel.invokeMethod('setLoudnessGain', {
        'gainMb': (_loudnessGain.clamp(0.0, 1.0) * 1000).round(),
      });
    } catch (_) {}
  }

  Future<void> setEqEnabled(bool enabled) async {
    _eqEnabled = enabled;
    await _applyAudioFx();
    await _saveSettingsPref();
    notifyListeners();
  }

  Future<void> applyEqPreset(String name) async {
    final curve = eqPresets[name];
    if (curve == null) return;
    _eqPreset = name;
    _eqBandDb = List<double>.generate(
      _eqBandCount,
      (i) => i < curve.length ? curve[i] : 0.0,
    );
    if (!_eqEnabled && name != 'Flat') {
      _eqEnabled = true;
    }
    await _applyAudioFx();
    await _saveSettingsPref();
    notifyListeners();
  }

  Future<void> setEqBandDb(int band, double db) async {
    if (band < 0 || band >= _eqBandDb.length) return;
    _eqPreset = 'Custom';
    _eqEnabled = true;
    _eqBandDb[band] = db.clamp(-12.0, 12.0);
    await _applyAudioFx();
    await _saveSettingsPref();
    notifyListeners();
  }

  Future<void> setBassBoost(double norm) async {
    _bassBoost = norm.clamp(0.0, 1.0);
    if (_bassBoost > 0 && !_eqEnabled) _eqEnabled = true;
    await _applyAudioFx();
    await _saveSettingsPref();
    notifyListeners();
  }

  /// Sets hardware loudness gain (normalized 0.0..1.0 -> 0..1000 mB).
  Future<void> setLoudnessGain(double norm) async {
    _loudnessGain = norm.clamp(0.0, 1.0);
    if (_loudnessGain > 0 && !_eqEnabled) _eqEnabled = true;
    await _applyAudioFx();
    await _saveSettingsPref();
    notifyListeners();
  }

  final Map<String, int> _playCounts = {};
  final Map<String, int> _lastPlayedMs = {};
  Map<String, int> get playCounts => Map.unmodifiable(_playCounts);
  Map<String, int> get lastPlayedMs => Map.unmodifiable(_lastPlayedMs);

  @visibleForTesting
  void setSongsForTest(List<SongInfo> songs) {
    _allSongs = List<SongInfo>.from(songs);
    _hasCompletedScan = true;
    _lastScanTime = DateTime.now();
    _catalogDirty = false;
    _rebuildMultiFormatKeys(_allSongs);
    notifyListeners();
  }

  Future<void> _loadPlayHistory(SharedPreferences prefs) async {
    try {
      _playCounts.clear();
      _lastPlayedMs.clear();
      final countsJson = prefs.getString('music_play_counts_v1');
      if (countsJson != null) {
        final decoded = jsonDecode(countsJson) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          if (FileExclusionFilter.shouldExclude(entry.key) ||
              FileExclusionFilter.isPrivateManagedPath(entry.key)) {
            continue;
          }
          _playCounts[entry.key] = (entry.value as num).toInt();
        }
      }
      final lastJson = prefs.getString('music_last_played_v1');
      if (lastJson != null) {
        final decoded = jsonDecode(lastJson) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          if (FileExclusionFilter.shouldExclude(entry.key) ||
              FileExclusionFilter.isPrivateManagedPath(entry.key)) {
            continue;
          }
          _lastPlayedMs[entry.key] = (entry.value as num).toInt();
        }
      }
    } catch (_) {}
  }

  Future<void> _savePlayHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('music_play_counts_v1', jsonEncode(_playCounts));
      await prefs.setString('music_last_played_v1', jsonEncode(_lastPlayedMs));
    } catch (_) {}
  }

  /// Records a track play into persisted play history (`MP5`), skipping
  /// excluded or private vault paths.
  void recordPlay(SongInfo song, {int? playedAtMs}) {
    if (FileExclusionFilter.shouldExclude(song.filePath) ||
        FileExclusionFilter.isPrivateManagedPath(song.filePath)) {
      return;
    }
    _playCounts[song.filePath] = (_playCounts[song.filePath] ?? 0) + 1;
    _lastPlayedMs[song.filePath] =
        playedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    unawaited(_savePlayHistory());
    notifyListeners();
  }

  /// Auto-generated offline smart mixes from local play history & favorites.
  List<MusicSmartMix> get smartMixes => MusicSmartMixes.buildAll(
        _allSongs,
        playCounts: _playCounts,
        lastPlayedMs: _lastPlayedMs,
        favoritePaths: favorites.map((s) => s.filePath).toSet(),
      );

  List<int> _favoriteIds = [];
  List<int> get favoriteIds => _favoriteIds;

  String _sortMode = 'name';
  String get sortMode => _sortMode;

  String _selectedTab = 'Songs';
  String get selectedTab => _selectedTab;

  bool get hasQueue => _queue.isNotEmpty;
  int get queueLength => _queue.length;

  bool _showNowPlaying = false;
  bool get showNowPlaying => _showNowPlaying;

  int _timerMinutes = 0;
  int get timerMinutes => _timerMinutes;
  bool get hasTimer => _timerMinutes > 0 || _sleepRemainingSeconds > 0 || _sleepFadeTimer != null;
  Timer? _sleepTimer;
  Timer? _sleepFadeTimer;
  int _sleepRemainingSeconds = 0;
  int get sleepRemainingSeconds => _sleepRemainingSeconds;
  bool get isSleepFading => _sleepFadeTimer != null;

  String notificationStatus = 'unknown';

  static const Duration defaultScanTtl = Duration(minutes: 15);
  final List<String> _audioExts = ['.mp3', '.flac', '.wav', '.ogg', '.aac', '.m4a', '.wma', '.opus'];
  final Set<String> _multiFormatKeys = {};
  final Map<String, DateTime?> _knownModifiedByPath = {};
  DateTime? _lastScanTime;
  bool _hasCompletedScan = false;
  bool get hasCompletedScan => _hasCompletedScan;
  bool _catalogDirty = false;
  bool get isCatalogDirty => _catalogDirty;
  int _catalogGeneration = 0;
  void markCatalogDirty() {
    _catalogDirty = true;
    _catalogGeneration++;
  }
  Future<void>? _activeScan;

  /// Stable song identity derived from the file path (FNV-1a 32-bit).
  /// Favorites and playlists persist song ids, so scan-assigned ids must
  /// survive rescans; positional enumeration ids silently repointed them
  /// at other songs whenever the library changed.
  static int stableIdForPath(String path) => stablePathId(path);

  bool hasMultipleFormats(SongInfo song) {
    final normTitle = song.displayTitle.trim().toLowerCase();
    final normArtist = song.displayArtist.trim().toLowerCase();
    return _multiFormatKeys.contains('$normTitle|$normArtist');
  }

  DateTime? _lookupSongModifiedMemoized(String filePath) {
    if (_knownModifiedByPath.containsKey(filePath)) {
      return _knownModifiedByPath[filePath];
    }
    try {
      final f = File(filePath);
      if (!f.existsSync()) {
        _knownModifiedByPath[filePath] = null;
        return null;
      }
      final modified = f.statSync().modified;
      _knownModifiedByPath[filePath] = modified;
      return modified;
    } catch (_) {
      return null;
    }
  }

  bool isNewSong(SongInfo song) {
    return MediaFreshnessTracker.instance.isNew(
      song.filePath,
      fileModifiedAt: _lookupSongModifiedMemoized(song.filePath),
      isCurrentlyActive: currentSong?.filePath == song.filePath,
    );
  }

  void markSongSighted(String filePath) {
    MediaFreshnessTracker.instance.markSighted(filePath);
  }

  void registerNewDownload(String path) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return;
    _knownModifiedByPath.remove(path);
    MediaFreshnessTracker.instance.markDownloaded(path);
    scanAllSongs(force: true);
  }

  bool _isValidAudioFile(String path, int size) {
    if (FileExclusionFilter.isPrivateManagedPath(path)) return false;
    if (FileExclusionFilter.shouldExclude(path)) return false;
    if (size <= 1024) return false; // Exclude 0-byte or corrupted dud files
    final lower = path.toLowerCase();
    final fileName = lower.split(Platform.pathSeparator).last;
    if (fileName.startsWith('.')) return false; // Exclude hidden files
    if (fileName.endsWith('.crdownload') ||
        fileName.endsWith('.part') ||
        fileName.endsWith('.tmp') ||
        fileName.endsWith('.download') ||
        fileName.endsWith('.pending')) {
      return false; // Exclude partial / temporary downloads
    }
    return _audioExts.any((ext) => lower.endsWith(ext));
  }

  void _setupPlayer() {
    _playerSubs.add(
      player.positionStream.listen((p) {
        if (_disposed) return;
        if (!debugSkipAudioPlayerPlayback && (p > Duration.zero || player.playing)) {
          _position = p;
        }
        if (_crossfadeEnabled && _duration.inMilliseconds > _crossfadeSec * 1500) {
          final remainingMs = _duration.inMilliseconds - p.inMilliseconds;
          final fadeWindowMs = _crossfadeSec * 1000;
          if (remainingMs > 0 && remainingMs <= fadeWindowMs && player.playing) {
            final targetVol = (remainingMs / fadeWindowMs).clamp(0.15, 1.0);
            player.setVolume(targetVol);
          }
        }
        notifyListeners();
      }),
    );
    if (Platform.isAndroid) {
      _playerSubs.add(
        player.androidAudioSessionIdStream.listen((sessionId) {
          if (_disposed) return;
          if (sessionId != null && sessionId > 0) {
            _attachAudioFx(sessionId);
          }
        }),
      );
    }
    _playerSubs.add(
      player.durationStream.listen((d) {
        if (_disposed) return;
        _duration = d ?? Duration.zero;
        notifyListeners();
      }),
    );
    _playerSubs.add(
      player.playerStateStream.listen((s) {
        if (_disposed) return;
        _isPlaying = s.playing;
        // Keep the system session/notification in step with ground truth
        // (Bluetooth/headset/audio-focus/notification-initiated changes),
        // not only with in-app button presses.
        MediaNotificationService.instance.syncPlaybackState(
          isPlaying: _isPlaying,
          position: _position,
        );
        if (s.processingState == ProcessingState.completed) {
          if (_loopMode == LoopMode.one) {
            player.seek(Duration.zero);
            _isPlaying = true;
            player.play();
            notifyNowPlaying();
          } else {
            _nextSong();
          }
        }
        notifyListeners();
      }),
    );
  }

  void _startPositionTimer() {
    if (_positionTimer != null) return;
    _positionTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (player.playing) {
        MediaNotificationService.instance.syncPlaybackState(
          isPlaying: true,
          position: _position,
        );
      }
    });
  }

  Timer? _positionTimer;

  static const _metadataChannel = MethodChannel('com.hexadigitall.makaw/metadata');

  String _cleanTitle(String raw) {
    final leaf = raw.split(Platform.pathSeparator).last;
    final name = MediaFilenameHeuristics.stripExtension(leaf).trim();
    return name.replaceAll(RegExp(r'^[\d\s\-\_\.]+'), '').trim();
  }

  Future<void> reconcileIfDirty({List<String>? scanRootsOverride}) async {
    if (!_catalogDirty) return;
    await scanAllSongs(force: true, scanRootsOverride: scanRootsOverride);
  }

  Future<void> scanAllSongs({
    bool force = false,
    List<String>? scanRootsOverride,
  }) {
    if (_activeScan != null) {
      if (!force) return _activeScan!;
      // A forced scan (e.g. right after a delete) must not be satisfied by
      // the in-flight scan, which enumerated files before the change.
      return _activeScan!.then(
        (_) => scanAllSongs(force: true, scanRootsOverride: scanRootsOverride),
      );
    }
    if (!force &&
        !_catalogDirty &&
        _hasCompletedScan &&
        _lastScanTime != null &&
        DateTime.now().difference(_lastScanTime!) < defaultScanTtl) {
      return Future.value();
    }
    final generation = _catalogGeneration;
    final future = _performScanAllSongs(
      force: force,
      scanRootsOverride: scanRootsOverride,
    );
    _activeScan = future;
    return future.whenComplete(() {
      if (identical(_activeScan, future)) {
        _activeScan = null;
      }
      // Only clear dirty when nothing marked it during this scan.
      if (_catalogGeneration == generation) {
        _catalogDirty = false;
      }
    });
  }

  /// Drops queue/favorite/playlist references to songs that vanished from
  /// a scan because their files were deleted. Entries whose files still
  /// exist (e.g. partial-root scans) are kept.
  void _pruneStaleAfterScan(List<SongInfo> previousCatalog) {
    if (previousCatalog.isEmpty) return;
    final newPaths = _allSongs.map((s) => s.filePath).toSet();
    final deleted = previousCatalog
        .where(
          (s) =>
              !newPaths.contains(s.filePath) && !File(s.filePath).existsSync(),
        )
        .toList();
    if (deleted.isEmpty) return;
    _applyRemovedTracks(
      removedPaths: deleted.map((s) => s.filePath).toSet(),
      removedIds: deleted.map((s) => s.id).toSet(),
      removeFromAllPlaylists: true,
    );
  }

  /// Keeps catalog, queue, favorites, playlists and persisted metadata in
  /// sync when a song file is moved or renamed in place (no playback stop).
  void remapSongPath(String oldPath, String newPath) {
    if (oldPath == newPath) return;
    final oldId = stableIdForPath(oldPath);
    final newId = stableIdForPath(newPath);
    SongInfo remap(SongInfo s) => s.filePath == oldPath
        ? s.copyWith(id: newId, filePath: newPath)
        : s;
    _allSongs = _allSongs.map(remap).toList();
    _queue = _queue.map(remap).toList();
    _savedQueue = _savedQueue?.map(remap).toList();
    _favoriteIds = _favoriteIds
        .map((id) => id == oldId ? newId : id)
        .toSet()
        .toList();
    for (final pl in _playlists) {
      for (var i = 0; i < pl.songIds.length; i++) {
        if (pl.songIds[i] == oldId) pl.songIds[i] = newId;
      }
    }
    final ov = _tagOverrides.remove(oldPath);
    if (ov != null) _tagOverrides[newPath] = ov;
    final offset = _lyricsOffsets.remove(oldPath);
    if (offset != null) _lyricsOffsets[newPath] = offset;
    final plays = _playCounts.remove(oldPath);
    if (plays != null) _playCounts[newPath] = plays;
    final lastMs = _lastPlayedMs.remove(oldPath);
    if (lastMs != null) _lastPlayedMs[newPath] = lastMs;
    unawaited(_saveSongsToCache());
    unawaited(_saveFavorites());
    unawaited(_savePlaylists());
    unawaited(_saveLyricsOffsets());
    unawaited(_savePlayHistory());
    notifyListeners();
  }

  /// Immediately removes deleted files from the catalog, queue, favorites,
  /// playlists and playback history. When the currently playing song was
  /// removed, playback resumes from the next surviving queue track.
  /// Call this right after a delete so UI and playback update before the
  /// asynchronous rescan finishes.
  void removeSongsByPaths(Iterable<String> paths) {
    final pathSet = paths.map((p) => p.trim()).where((p) => p.isNotEmpty).toSet();
    if (pathSet.isEmpty) return;
    final removed = _allSongs
        .where((s) => pathSet.contains(s.filePath))
        .toList();
    final ids = <int>{
      ...removed.map((s) => s.id),
      ..._queue
          .where((s) => pathSet.contains(s.filePath))
          .map((s) => s.id),
      for (final s in _savedQueue ?? const <SongInfo>[])
        if (pathSet.contains(s.filePath)) s.id,
    };
    _allSongs.removeWhere((s) => pathSet.contains(s.filePath));
    _playCounts.removeWhere((k, _) => pathSet.contains(k));
    _lastPlayedMs.removeWhere((k, _) => pathSet.contains(k));
    _applyRemovedTracks(
      removedPaths: pathSet,
      removedIds: ids,
      removeFromAllPlaylists: true,
    );
    _rebuildMultiFormatKeys(_allSongs);
    _applySort();
    unawaited(_saveSongsToCache());
    unawaited(_savePlayHistory());
    notifyListeners();
  }

  void _applyRemovedTracks({
    required Set<String> removedPaths,
    required Set<int> removedIds,
    required bool removeFromAllPlaylists,
    bool persist = true,
  }) {
    bool isRemoved(SongInfo s) =>
        removedPaths.contains(s.filePath) || removedIds.contains(s.id);
    final current = currentSong;
    final currentRemoved = current != null && isRemoved(current);
    SongInfo? nextTrack;
    if (currentRemoved) {
      // Pick the next surviving track in queue order (wrapping for Repeat
      // All); never repeat the removed track.
      for (var i = _currentIndex + 1; i < _queue.length; i++) {
        if (!isRemoved(_queue[i])) {
          nextTrack = _queue[i];
          break;
        }
      }
      if (nextTrack == null && _loopMode == LoopMode.all) {
        for (var i = 0; i < _currentIndex && i < _queue.length; i++) {
          if (!isRemoved(_queue[i])) {
            nextTrack = _queue[i];
            break;
          }
        }
      }
    }
    _queue.removeWhere(isRemoved);
    _savedQueue?.removeWhere(isRemoved);

    if (currentRemoved) {
      if (nextTrack != null) {
        final nt = nextTrack;
        final idx = _queue.indexWhere(
          (s) => s.id == nt.id && s.filePath == nt.filePath,
        );
        if (idx >= 0) {
          _currentIndex = idx;
          _playSource(_queue[_currentIndex]);
        } else {
          _currentIndex = -1;
          _isPlaying = false;
          _playContext = null;
          _playGeneration++;
          unawaited(player.stop().then((_) {}, onError: (_) {}));
        }
      } else {
        _currentIndex = -1;
        _isPlaying = false;
        _playContext = null;
        _playGeneration++;
        unawaited(player.stop().then((_) {}, onError: (_) {}));
      }
    } else if (current != null) {
      final idx = _queue.indexWhere((s) => s.filePath == current.filePath);
      if (idx >= 0) {
        _currentIndex = idx;
      }
    }

    _favoriteIds.removeWhere(removedIds.contains);
    if (removeFromAllPlaylists) {
      for (final pl in _playlists) {
        pl.songIds.removeWhere(removedIds.contains);
      }
    }
    if (persist) {
      unawaited(_saveFavorites());
      unawaited(_savePlaylists());
    }
    notifyListeners();
  }

  Future<void> _performScanAllSongs({
    required bool force,
    List<String>? scanRootsOverride,
  }) async {
    final previousCatalog = List<SongInfo>.from(_allSongs);
    final hadCachedSongs = _allSongs.isNotEmpty;
    _isScanning = true;
    _scanError = '';
    if (!hadCachedSongs || force) {
      notifyListeners();
    }

    try {
      final dirs = scanRootsOverride ?? debugScanRootsOverride ?? PlatformPaths.musicScanRoots();
      final foundRaw = <MapEntry<int, String>>[];
      final seen = <String>{};
      final scannedModified = <String, DateTime?>{};

      for (final dirPath in dirs) {
        final dir = Directory(dirPath);
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            final p = entity.path;
            try {
              final stat = await entity.stat();
              if (_isValidAudioFile(p, stat.size) && seen.add(p)) {
                foundRaw.add(MapEntry(stableIdForPath(p), p));
                scannedModified[p] = stat.modified;
              }
            } catch (_) {}
          }
        }
      }

      if (scanRootsOverride == null && Platform.isAndroid) {
        final root = Directory('/storage/emulated/0/');
        if (await root.exists()) {
          await for (final entity in root.list(recursive: false, followLinks: false)) {
            if (entity is File) {
              try {
                final stat = await entity.stat();
                if (_isValidAudioFile(entity.path, stat.size) && seen.add(entity.path)) {
                  foundRaw.add(MapEntry(stableIdForPath(entity.path), entity.path));
                  scannedModified[entity.path] = stat.modified;
                }
              } catch (_) {}
            }
          }
        }
      }

      // Extract metadata in batches
      final batchSize = 50;
      final metaMap = <String, Map<String, dynamic>>{};
      for (int i = 0; i < foundRaw.length; i += batchSize) {
        final batch = foundRaw.skip(i).take(batchSize).map((e) => e.value).toList();
        try {
          final results = await _metadataChannel.invokeMethod<List<dynamic>>(
            'extractMetadataBatch',
            {'paths': batch},
          );
          if (results != null) {
            for (final r in results) {
              final m = Map<String, dynamic>.from(r as Map);
              metaMap[m['path'] as String] = m;
            }
          }
        } catch (e) {
          print('MakawMetadata: batch invoke failed: $e');
        }
      }

      // Preload cached metadata
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('songMeta');
      Map<String, Map<String, dynamic>>? cache;
      if (cached != null) {
        try {
          final decoded = jsonDecode(cached) as Map<String, dynamic>;
          cache = decoded.map((k, v) => MapEntry(k, v as Map<String, dynamic>));
        } catch (_) {}
      }

      final found = <SongInfo>[];
      for (final entry in foundRaw) {
        final p = entry.value;
        var meta = metaMap[p];
        if (meta != null) {
          final t = (meta['title'] as String? ?? '').trim();
          if (t.isEmpty) meta = cache?[p];
        } else {
          meta = cache?[p];
        }
        final title = (meta?['title'] as String? ?? '').trim();
        final artist = (meta?['artist'] as String? ?? '').trim();
        final album = (meta?['album'] as String? ?? '').trim();
        final durationMs = (meta?['duration'] as int? ?? 0);
        int fileSize = 0;
        try {
          fileSize = File(p).lengthSync();
        } catch (_) {}

        found.add(SongInfo(
          id: entry.key,
          title: title.isNotEmpty ? title : _cleanTitle(p.split(Platform.pathSeparator).last),
          artist: artist,
          album: album,
          filePath: p,
          duration: durationMs,
          size: fileSize,
        ));
      }

      // Deduplicate identical title + artist + format tracks
      final deduped = <String, SongInfo>{};
      for (final song in found) {
        final normTitle = song.displayTitle.trim().toLowerCase();
        final normArtist = song.displayArtist.trim().toLowerCase();
        final format = song.formatBadge.toUpperCase();
        final formatKey = '$normTitle|$normArtist|$format';

        if (deduped.containsKey(formatKey)) {
          final existing = deduped[formatKey]!;
          if (song.size > existing.size || (song.size == existing.size && song.duration > existing.duration)) {
            deduped[formatKey] = song;
          }
        } else {
          deduped[formatKey] = song;
        }
      }

      // Identify multi-format tracks (e.g., MP3 vs FLAC vs WAV for same song)
      _rebuildMultiFormatKeys(deduped.values);

      _allSongs = deduped.values
          .where((s) => !_skipShortAudio || s.duration == 0 || s.duration >= 30000)
          .toList();
      _pruneStaleAfterScan(previousCatalog);
      _knownModifiedByPath
        ..clear()
        ..addAll(scannedModified);
      MediaFreshnessTracker.instance.recordCatalog(_knownModifiedByPath);
      _hasCompletedScan = true;
      _lastScanTime = DateTime.now();
      if (_allSongs.isEmpty) _scanError = 'No music files found. Tap Scan to try again.';

      // Cache only entries that have actual metadata
      final goodMeta = <String, Map<String, dynamic>>{};
      for (final entry in metaMap.entries) {
        if ((entry.value['title'] as String? ?? '').trim().isNotEmpty ||
            (entry.value['artist'] as String? ?? '').trim().isNotEmpty) {
          goodMeta[entry.key] = entry.value;
        }
      }
      if (goodMeta.isNotEmpty) {
        try {
          await prefs.setString('songMeta', jsonEncode(goodMeta));
        } catch (_) {}
      }
    } catch (e) {
      _scanError = 'Scan failed: $e';
    }

    _applySort();
    await _saveSongsToCache();
    _isScanning = false;
    notifyListeners();
  }

  /// Smart-shuffle order for [songs] (see SmartShuffle); [keepFirst] stays
  /// pinned at the front when set (the tapped/current track keeps playing).
  List<SongInfo> _smartOrder(List<SongInfo> songs, {SongInfo? keepFirst}) {
    final rest = keepFirst == null
        ? songs
        : songs.where((s) => s.id != keepFirst.id).toList();
    final ordered = SmartShuffle.order(
      rest,
      random: Random(),
      favoriteIds: _favoriteIds.toSet(),
      playCounts: _playCounts,
      lastPlayedMs: _lastPlayedMs,
    );
    return keepFirst == null ? ordered : [keepFirst, ...ordered];
  }

  void playSong(
    int index, {
    List<SongInfo>? fromList,
    PlaybackContext? context,
  }) {
    final list = fromList ?? _allSongs;
    if (index < 0 || index >= list.length) return;
    final picked = list[index];
    if (_isShuffled) {
      final inQueue = _queue.indexWhere((s) => s.id == picked.id);
      if (fromList != null || inQueue < 0) {
        _savedQueue = List.from(list);
        _queue = _smartOrder(list, keepFirst: picked);
        _currentIndex = 0;
      } else {
        _currentIndex = inQueue;
      }
    } else if (fromList != null || _queue.isEmpty) {
      _queue = List.from(list);
      if (fromList != null) {
        _savedQueue = null;
      }
      _currentIndex = index;
    } else {
      final qi = _queue.indexWhere((s) => s.id == picked.id);
      _currentIndex = qi >= 0 ? qi : index;
    }
    if (context != null) {
      _playContext = context;
    } else if (fromList != null || _savedQueue == null) {
      _playContext = PlaybackContext.library;
    }
    _playSource(_queue[_currentIndex]);
  }

  void playShuffled(List<SongInfo> list, {PlaybackContext? context}) {
    if (list.isEmpty) return;
    _savedQueue = List.from(list);
    _isShuffled = true;
    _queue = _smartOrder(list);
    _currentIndex = 0;
    _playContext = context ?? PlaybackContext.library;
    _playSource(_queue[_currentIndex]);
  }

  /// Starts a whole playlist/context queue at [startIndex]. The tapped track
  /// plays immediately, the remaining tracks are smart-shuffled by default
  /// (anti-clustering, no repeats) unless [shuffle] is false. Repeat-one is
  /// only honoured when the user explicitly selected it.
  void playContextQueue({
    required List<SongInfo> tracks,
    required int startIndex,
    required PlaybackContext context,
    bool shuffle = true,
  }) {
    if (tracks.isEmpty || startIndex < 0 || startIndex >= tracks.length) {
      return;
    }
    final picked = tracks[startIndex];
    // Remove duplicate identities so a queue never repeats the same track.
    final seen = <String>{};
    final unique = <SongInfo>[];
    for (final t in tracks) {
      final key = '${t.id}|${t.filePath}';
      if (seen.add(key)) unique.add(t);
    }
    if (unique.isEmpty) return;
    final pickedIndex = unique.indexWhere(
      (t) => t.id == picked.id && t.filePath == picked.filePath,
    );
    _savedQueue = List.from(unique);
    _isShuffled = shuffle;
    if (shuffle) {
      _queue = _smartOrder(unique, keepFirst: picked);
      _currentIndex = 0;
    } else {
      _queue = List.from(unique);
      _currentIndex = pickedIndex >= 0 ? pickedIndex : 0;
    }
    _playContext = context;
    unawaited(_saveSettingsPref());
    _playSource(_queue[_currentIndex]);
  }

  /// Regenerates the smart order for the current queue; the playing track
  /// stays put while the upcoming order changes.
  void reshuffle() {
    if (!_isShuffled || _queue.isEmpty) return;
    final cur = currentSong;
    _queue = _smartOrder(_savedQueue ?? _queue, keepFirst: cur);
    _currentIndex = 0;
    notifyListeners();
  }

  void playSongInfo(SongInfo song) {
    final idx = _allSongs.indexOf(song);
    if (idx >= 0) { playSong(idx); return; }
    _queue = [song];
    _currentIndex = 0;
    _playSource(song);
  }

  void _playSource(SongInfo song) {
    MediaFreshnessTracker.instance.markOpened(song.filePath);
    recordPlay(song);
    _duration = Duration(milliseconds: song.duration);
    _position = Duration.zero;
    _isPlaying = true;
    final generation = ++_playGeneration;
    if (!debugSkipAudioPlayerPlayback) {
      player.setVolume(1.0);
      if (song.filePath.startsWith('yt-resolve:')) {
        final videoId = song.filePath.substring('yt-resolve:'.length);
        final resolver = externalStreamResolver;
        if (resolver == null) {
          _isPlaying = false;
        } else {
          unawaited(resolver(videoId).then((resolved) {
            if (_disposed || generation != _playGeneration) return;
            final url = resolved?.url ?? '';
            if (url.isEmpty) {
              _isPlaying = false;
              notifyNowPlaying();
              return;
            }
            unawaited(player.setAudioSource(AudioSource.uri(Uri.parse(url)))
                .then((_) {
              if (_disposed || generation != _playGeneration) return;
              unawaited(player.play());
            }).catchError((_) {
              if (_disposed || generation != _playGeneration) return null;
              _isPlaying = false;
              notifyNowPlaying();
              return null;
            }));
          }).catchError((_) {
            if (_disposed || generation != _playGeneration) return;
            _isPlaying = false;
            notifyNowPlaying();
          }));
        }
      } else {
        player.setAudioSource(
          song.filePath.startsWith('http://') ||
                  song.filePath.startsWith('https://')
              ? AudioSource.uri(Uri.parse(song.filePath))
              : AudioSource.file(song.filePath),
        ).catchError((_) {
          if (_disposed || generation != _playGeneration) return null;
          _isPlaying = false;
          notifyNowPlaying();
          return null;
        });
        player.play();
      }
    }
    notifyNowPlaying();
  }

  /// Hands off a local video file to background audio playback via `just_audio`
  /// and foreground `MediaSessionService` (`MP2` "Play as Audio"), preserving timestamp.
  Future<bool> playVideoAsAudio({
    required String filePath,
    required String title,
    Duration startPosition = Duration.zero,
    Duration duration = Duration.zero,
  }) async {
    if (filePath.trim().isEmpty) return false;
    final file = File(filePath);
    if (!debugSkipAudioPlayerPlayback && !file.existsSync()) {
      return false;
    }
    final cleanTitle = title.trim().isNotEmpty
        ? title.trim()
        : filePath.split(RegExp(r'[/\\]')).last;
    final size = file.existsSync() ? file.lengthSync() : 0;
    final track = SongInfo(
      id: filePath.hashCode.abs(),
      title: cleanTitle,
      artist: 'Video Audio',
      album: 'Play as Audio',
      filePath: filePath,
      duration: duration.inMilliseconds,
      size: size,
    );
    _queue = [track];
    _currentIndex = 0;
    _playContext = const PlaybackContext(
      playlistId: 'video-audio',
      title: 'Play as Audio',
      sourceName: 'Cinema',
    );
    _duration = duration;
    _position = startPosition;
    _isPlaying = true;
    MediaFreshnessTracker.instance.markOpened(filePath);

    if (!debugSkipAudioPlayerPlayback) {
      try {
        await player.setVolume(1.0);
        await player.setAudioSource(AudioSource.file(filePath));
        if (startPosition > Duration.zero) {
          await player.seek(startPosition);
        }
        unawaited(player.play());
      } catch (_) {
        _isPlaying = false;
        notifyListeners();
        return false;
      }
    }

    unawaited(
      MediaNotificationService.instance.show(
        title: cleanTitle,
        artist: 'Video Audio',
        album: 'Play as Audio',
        filePath: filePath,
        isPlaying: true,
        position: startPosition,
        duration: duration,
      ),
    );
    notifyNowPlaying();
    return true;
  }

  void _ensureQueued() {
    if (_queue.isEmpty && _allSongs.isNotEmpty) {
      _savedQueue = List.from(_allSongs);
      _queue = _isShuffled ? _smartOrder(_allSongs) : List.from(_allSongs);
      _currentIndex = 0;
    }
  }

  void notifyNowPlaying() {
    onNowPlaying?.call();
    notifyListeners();
    MediaNotificationService.instance.syncPlaybackState(isPlaying: _isPlaying, position: _position);
    _startPositionTimer();
  }

  void togglePlayPause() {
    if (player.playing) {
      pause();
    } else {
      play();
    }
  }

  /// Platform play with [_isPlaying] committed before notifying, so the
  /// media notification/session always receives the post-action state.
  /// (Reading _isPlaying synchronously after calling player.play() races
  /// the playerStateStream update and inverted the notification icon.)
  Future<void> play() async {
    if (_queue.isEmpty || _currentIndex < 0) return;
    // After a restart (or a failed sentinel resolution) the platform
    // player holds no source: reload through _playSource so ephemeral
    // `yt-resolve:` tracks re-resolve instead of silently doing nothing
    // (Home widget Play appeared dead in this state).
    if (!debugSkipAudioPlayerPlayback && player.audioSource == null) {
      _playSource(_queue[_currentIndex]);
      return;
    }
    if (!debugSkipAudioPlayerPlayback) {
      await player.play();
    }
    _isPlaying = true;
    notifyNowPlaying();
  }

  /// Platform pause with [_isPlaying] committed before notifying; see [play].
  Future<void> pause() async {
    if (!debugSkipAudioPlayerPlayback) {
      await player.pause();
    }
    _isPlaying = false;
    notifyNowPlaying();
  }

  void _nextSong() {
    _ensureQueued();
    if (_queue.isEmpty) return;
    int next = _currentIndex + 1;
    if (next >= _queue.length) {
      if (_loopMode == LoopMode.all) { next = 0; } else { player.stop(); return; }
    }
    _currentIndex = next;
    _playSource(_queue[_currentIndex]);
  }

  void nextSong() => _nextSong();

  void previousSong() {
    _ensureQueued();
    if (_queue.isEmpty) return;
    int prev = _currentIndex - 1;
    if (prev < 0) { prev = _loopMode == LoopMode.all ? _queue.length - 1 : 0; }
    _currentIndex = prev;
    _playSource(_queue[_currentIndex]);
  }

  void seek(Duration d) => player.seek(d);

  void toggleShuffle() {
    _ensureQueued();
    if (_queue.isEmpty) return;
    final cur = currentSong;
    if (_isShuffled) {
      if (_savedQueue != null) {
        _queue = List.from(_savedQueue!);
        _savedQueue = null;
      }
      if (cur != null) _currentIndex = _queue.indexWhere((s) => s.id == cur.id);
      _isShuffled = false;
    } else {
      _savedQueue = List.from(_queue);
      _queue = _smartOrder(_queue, keepFirst: cur);
      _currentIndex = 0;
      _isShuffled = true;
    }
    _saveSettingsPref();
    notifyListeners();
  }

  void cycleLoopMode() {
    switch (_loopMode) {
      case LoopMode.off: _loopMode = LoopMode.all; break;
      case LoopMode.all: _loopMode = LoopMode.one; break;
      case LoopMode.one: _loopMode = LoopMode.off; break;
    }
    notifyListeners();
  }

  void setSortMode(String mode) {
    _sortMode = mode;
    _applySort();
    _saveSettingsPref();
    notifyListeners();
  }

  void _applySort() {
    switch (_sortMode) {
      case 'name':
        _allSongs.sort((a, b) {
          final titleCmp = naturalCompare(a.displayTitle, b.displayTitle);
          if (titleCmp != 0) return titleCmp;
          final artistCmp = naturalCompare(a.displayArtist, b.displayArtist);
          if (artistCmp != 0) return artistCmp;
          return a.formatBadge.compareTo(b.formatBadge);
        });
        break;
      case 'name_desc':
        _allSongs.sort((a, b) {
          final titleCmp = naturalCompare(b.displayTitle, a.displayTitle);
          if (titleCmp != 0) return titleCmp;
          return naturalCompare(b.displayArtist, a.displayArtist);
        });
        break;
      case 'date': _allSongs.sort((a, b) => b.id.compareTo(a.id)); break;
      case 'duration': _allSongs.sort((a, b) => b.duration.compareTo(a.duration)); break;
      case 'size': _allSongs.sort((a, b) => b.size.compareTo(a.size)); break;
    }
  }

  void setSelectedTab(String tab) { _selectedTab = tab; notifyListeners(); }

  void setShowNowPlaying(bool show) { _showNowPlaying = show; notifyListeners(); }

  void toggleFavorite(int songId) {
    if (_favoriteIds.contains(songId)) { _favoriteIds.remove(songId); }
    else { _favoriteIds.add(songId); }
    _saveFavorites();
    notifyListeners();
  }

  bool isFavorite(int songId) => _favoriteIds.contains(songId);
  List<SongInfo> get favorites => _allSongs.where((s) => _favoriteIds.contains(s.id)).toList();

  void setTimer(int minutes) {
    if (minutes <= 0) {
      cancelTimer();
    } else {
      setTimerDuration(Duration(minutes: minutes));
    }
  }

  /// Cancels any active sleep countdown or fade-out and restores volume.
  void cancelTimer({Future<void> Function(double volume)? onVolumeStep}) {
    final wasFading = _sleepFadeTimer != null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;
    _timerMinutes = 0;
    _sleepRemainingSeconds = 0;
    if (wasFading) {
      unawaited(onVolumeStep != null ? onVolumeStep(1.0) : player.setVolume(1.0));
    }
    notifyListeners();
  }

  /// Schedules a cancellable sleep timer that gently fades out playback over
  /// [fadeDuration] before pausing (rather than abruptly killing audio).
  void setTimerDuration(
    Duration duration, {
    Duration fadeDuration = const Duration(seconds: 10),
    Future<void> Function(double volume)? onVolumeStep,
    Future<void> Function()? onFinishPause,
  }) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;

    if (duration <= Duration.zero) {
      _timerMinutes = 0;
      _sleepRemainingSeconds = 0;
      notifyListeners();
      return;
    }

    _timerMinutes = (duration.inSeconds / 60).ceil().clamp(1, 999);
    _sleepRemainingSeconds = duration.inSeconds.clamp(1, 999 * 60);
    notifyListeners();

    Future<void> applyVol(double vol) async {
      try {
        if (onVolumeStep != null) {
          await onVolumeStep(vol);
        } else {
          await player.setVolume(vol);
        }
      } catch (_) {}
    }

    Future<void> completeSleep() async {
      _sleepFadeTimer?.cancel();
      _sleepFadeTimer = null;
      _sleepTimer?.cancel();
      _sleepTimer = null;
      try {
        if (onFinishPause != null) {
          await onFinishPause();
        } else {
          await player.pause();
        }
      } catch (_) {}
      await applyVol(1.0);
      _timerMinutes = 0;
      _sleepRemainingSeconds = 0;
      notifyListeners();
    }

    void beginFade(Duration actualFade) {
      const steps = 10;
      final stepMs = (actualFade.inMilliseconds / steps).round().clamp(5, 1000);
      var currentStep = 0;
      _sleepFadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (t) {
        currentStep++;
        if (currentStep >= steps) {
          t.cancel();
          unawaited(completeSleep());
          return;
        }
        final vol = (1.0 - (currentStep / steps) * 0.95).clamp(0.05, 1.0);
        unawaited(applyVol(vol));
      });
    }

    if (duration <= fadeDuration) {
      beginFade(duration);
      return;
    }

    final preFadeDelay = duration - fadeDuration;
    _sleepTimer = Timer(preFadeDelay, () {
      _sleepTimer = null;
      beginFade(fadeDuration);
    });
  }

  /// Creates (or merges into) a named playlist with [songIds]; used by
  /// Echo Discover downloads to register freshly saved tracks.
  void createPlaylistWithSongs(String name, List<int> songIds) {
    final existing = _playlists.where((p) => p.name == name).firstOrNull;
    if (existing != null) {
      for (final id in songIds) {
        if (!existing.songIds.contains(id)) existing.songIds.add(id);
      }
    } else {
      _playlists.add(Playlist(name: name, songIds: List<int>.from(songIds)));
    }
    _savePlaylists();
    notifyListeners();
  }

  void addToPlaylist(String name, int songId) {
    final existing = _playlists.where((p) => p.name == name).firstOrNull;
    if (existing != null) { if (!existing.songIds.contains(songId)) existing.songIds.add(songId); }
    else { _playlists.add(Playlist(name: name, songIds: [songId])); }
    _savePlaylists(); notifyListeners();
  }

  void deletePlaylist(String name) { _playlists.removeWhere((p) => p.name == name); _savePlaylists(); notifyListeners(); }

  bool renamePlaylist(String oldName, String newName) {
    if (oldName == newName || newName.trim().isEmpty) return false;
    if (_playlists.any((p) => p.name == newName)) return false;
    final pl = _playlists.where((p) => p.name == oldName).firstOrNull;
    if (pl == null) return false;
    pl.name = newName;
    _savePlaylists(); notifyListeners();
    return true;
  }

  void removeSongsFromPlaylist(String name, List<int> songIds) {
    if (name.toLowerCase() == 'favourites' || name.toLowerCase() == 'favorites') {
      final removed = songIds.where(_favoriteIds.contains).toSet();
      if (removed.isEmpty) return;
      for (final id in removed) {
        if (_favoriteIds.contains(id)) toggleFavorite(id);
      }
      _applyRemovalForPlaylistContext(name, removed);
      return;
    }
    final pl = _playlists.where((p) => p.name == name).firstOrNull;
    if (pl == null) return;
    final removed = songIds.where(pl.songIds.contains).toSet();
    if (removed.isEmpty) return;
    pl.songIds.removeWhere(removed.contains);
    _savePlaylists();
    _applyRemovalForPlaylistContext(name, removed);
    notifyListeners();
  }

  /// When songs are removed from the playlist that currently owns playback,
  /// drop them from the queue too and immediately advance to the next track
  /// if the current song was one of them.
  void _applyRemovalForPlaylistContext(String name, Set<int> removedIds) {
    if (removedIds.isEmpty) return;
    final ctx = _playContext;
    if (ctx == null) return;
    final matches = ctx.playlistId == 'user-playlist:$name' ||
        ctx.playlistId == 'playlist:$name' ||
        (!ctx.isDiscover &&
            ctx.title == name &&
            (ctx.playlistId == 'library' ||
                ctx.playlistId.startsWith('user-playlist:')));
    if (!matches) return;
    _applyRemovedTracks(
      removedPaths: const <String>{},
      removedIds: removedIds,
      removeFromAllPlaylists: false,
      persist: false,
    );
  }

  void addSongsToPlaylist(String name, List<int> songIds) {
    if (name.toLowerCase() == 'favourites' || name.toLowerCase() == 'favorites') {
      for (final id in songIds) {
        if (!_favoriteIds.contains(id)) toggleFavorite(id);
      }
      return;
    }
    final pl = _playlists.where((p) => p.name == name).firstOrNull;
    if (pl == null) return;
    for (final id in songIds) {
      if (!pl.songIds.contains(id)) pl.songIds.add(id);
    }
    _savePlaylists(); notifyListeners();
  }

  List<SongInfo> getPlaylistSongs(String name) {
    if (name.toLowerCase() == 'favourites' || name.toLowerCase() == 'favorites') {
      return favorites;
    }
    final pl = _playlists.where((p) => p.name == name).firstOrNull;
    if (pl == null) return [];
    return pl.songIds.map((id) => _allSongs.where((s) => s.id == id).firstOrNull).whereType<SongInfo>().toList();
  }

  List<int> getPlaylistSongIds(String name) {
    if (name.toLowerCase() == 'favourites' || name.toLowerCase() == 'favorites') {
      return _favoriteIds.toList();
    }
    final pl = _playlists.where((p) => p.name == name).firstOrNull;
    return pl?.songIds.toList() ?? [];
  }

  Map<String, List<SongInfo>> get albums {
    final map = <String, List<SongInfo>>{};
    for (final s in _allSongs) { map.putIfAbsent(s.displayAlbum, () => []).add(s); }
    return map;
  }

  Map<String, List<SongInfo>> get artists {
    final map = <String, List<SongInfo>>{};
    for (final s in _allSongs) { map.putIfAbsent(s.displayArtist, () => []).add(s); }
    return map;
  }

  Map<String, List<SongInfo>> get folders {
    final map = <String, List<SongInfo>>{};
    for (final s in _allSongs) {
      final sepIdx = max(s.filePath.lastIndexOf('/'), s.filePath.lastIndexOf('\\'));
      final folder = sepIdx > 0 ? s.filePath.substring(0, sepIdx) : s.filePath;
      map.putIfAbsent(folder, () => []).add(s);
    }
    return map;
  }

  void addToQueue(SongInfo song) { _queue.add(song); notifyListeners(); }

  void playNext(SongInfo song) {
    if (_currentIndex >= 0 && _currentIndex < _queue.length) { _queue.insert(_currentIndex + 1, song); }
    else { _queue.add(song); }
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index >= 0 && index < _queue.length && index != _currentIndex) { _queue.removeAt(index); notifyListeners(); }
  }

  void clearQueue() {
    _queue.clear();
    _currentIndex = -1;
    _playContext = null;
    _playGeneration++;
    player.stop();
    notifyListeners();
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex--;
    final item = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, item);
    if (oldIndex == _currentIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    notifyListeners();
  }

  void playFromQueue(int index) {
    if (index >= 0 && index < _queue.length) {
      _currentIndex = index;
      _playSource(_queue[index]);
    }
  }

  /// Maps ids from the persisted song cache (`songList`: id -> filePath).
  /// Pre-stable-id caches hold positional ids; post-upgrade caches hold
  /// stable ids, for which remapping is the identity.
  Future<Map<int, String>> _cachedIdToPath() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('songList');
      if (cached == null) return const {};
      final decoded = jsonDecode(cached) as List<dynamic>;
      return {
        for (final e in decoded)
          if (e is Map && e['id'] is num && e['filePath'] is String)
            (e['id'] as num).toInt(): e['filePath'] as String,
      };
    } catch (_) {
      return const {};
    }
  }

  int? _stableIdForLegacy(int legacyId, Map<int, String> cache) {
    final path = cache[legacyId];
    return path == null ? null : stableIdForPath(path);
  }

  Future<void> loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('music_playlists');
    if (data != null) {
      _playlists = (jsonDecode(data) as List).map((e) => Playlist.fromJson(e)).toList();
      final cache = await _cachedIdToPath();
      if (cache.isNotEmpty) {
        var changed = false;
        for (final pl in _playlists) {
          final migrated = <int>[];
          for (final id in pl.songIds) {
            final stable = _stableIdForLegacy(id, cache);
            if (stable != null && !migrated.contains(stable)) migrated.add(stable);
          }
          if (!listEquals(migrated, pl.songIds)) changed = true;
          pl.songIds
            ..clear()
            ..addAll(migrated);
        }
        if (changed) await _savePlaylists();
      }
    }
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_playlists', jsonEncode(_playlists.map((p) => p.toJson()).toList()));
  }

  Future<void> loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getString('music_favorites');
    if (data != null) {
      final stored = (jsonDecode(data) as List).cast<int>();
      final cache = await _cachedIdToPath();
      if (cache.isNotEmpty) {
        final migrated = <int>[];
        for (final id in stored) {
          final stable = _stableIdForLegacy(id, cache);
          if (stable != null && !migrated.contains(stable)) migrated.add(stable);
        }
        _favoriteIds = migrated;
        if (!listEquals(migrated, stored)) await _saveFavorites();
      } else {
        _favoriteIds = stored
            .where((id) => _allSongs.any((s) => s.id == id))
            .toList();
      }
    }
    await loadLyricsOffsets();
    await loadTagOverrides();
  }

  Future<void> loadTagOverrides() async {
    _tagOverrides = await AudioTagEditorService.loadOverrides();
    if (_tagOverrides.isEmpty) return;
    bool changed = false;
    for (int i = 0; i < _allSongs.length; i++) {
      final updated = _applyTagOverride(_allSongs[i]);
      if (updated.title != _allSongs[i].title ||
          updated.artist != _allSongs[i].artist ||
          updated.album != _allSongs[i].album) {
        _allSongs[i] = updated;
        changed = true;
      }
    }
    for (int i = 0; i < _queue.length; i++) {
      final updated = _applyTagOverride(_queue[i]);
      if (updated.title != _queue[i].title ||
          updated.artist != _queue[i].artist ||
          updated.album != _queue[i].album) {
        _queue[i] = updated;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Updates ID3v2.3 metadata (for existing local `.mp3` files) and persists
  /// universal `AudioTagMetadata` overrides (`MP3`), blocking Private/excluded paths.
  Future<SongInfo?> updateSongTags(
    SongInfo song, {
    required String title,
    required String artist,
    required String album,
    String? year,
    String? genre,
    String? trackNumber,
    String? coverPath,
  }) async {
    if (AudioTagEditorService.isBlockedPath(song.filePath)) return null;
    final cleanTitle = title.trim().isNotEmpty ? title.trim() : song.title;
    final cleanArtist = artist.trim().isNotEmpty ? artist.trim() : song.artist;
    final cleanAlbum = album.trim().isNotEmpty ? album.trim() : song.album;
    final meta = AudioTagMetadata(
      title: cleanTitle,
      artist: cleanArtist,
      album: cleanAlbum,
      year: year?.trim().isEmpty == true ? null : year?.trim(),
      genre: genre?.trim().isEmpty == true ? null : genre?.trim(),
      trackNumber: trackNumber?.trim().isEmpty == true ? null : trackNumber?.trim(),
      coverPath: coverPath?.trim().isEmpty == true ? null : coverPath?.trim(),
    );

    final f = File(song.filePath);
    if (song.filePath.toLowerCase().endsWith('.mp3') && f.existsSync()) {
      await AudioTagEditorService.writeMp3Id3Tags(f, meta);
    }
    await AudioTagEditorService.saveOverride(song.filePath, meta);
    _tagOverrides[song.filePath] = meta;

    final updated = song.copyWith(
      title: meta.title,
      artist: meta.artist,
      album: meta.album,
    );
    for (int i = 0; i < _allSongs.length; i++) {
      if (_allSongs[i].filePath == song.filePath) {
        _allSongs[i] = updated;
      }
    }
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].filePath == song.filePath) {
        _queue[i] = updated;
      }
    }
    unawaited(_saveSongsToCache());
    notifyListeners();
    return updated;
  }

  /// Safely renames a non-private audio file without double extensions or silent
  /// overwrites, migrating tag overrides, lyric offsets, and play history.
  Future<SongInfo?> renameSongFile(SongInfo song, String newBaseName) async {
    final oldPath = song.filePath;
    if (AudioTagEditorService.isBlockedPath(oldPath)) return null;
    final file = File(oldPath);
    if (!file.existsSync()) return null;

    var trimmed = newBaseName.trim();
    if (trimmed.isEmpty || RegExp(r'[\\/:*?"<>|]').hasMatch(trimmed)) {
      return null;
    }

    final dotIdx = oldPath.lastIndexOf('.');
    final extWithDot = dotIdx > oldPath.lastIndexOf(Platform.pathSeparator)
        ? oldPath.substring(dotIdx)
        : '';
    if (extWithDot.isNotEmpty &&
        trimmed.toLowerCase().endsWith(extWithDot.toLowerCase())) {
      trimmed = trimmed.substring(0, trimmed.length - extWithDot.length).trim();
    }
    if (trimmed.isEmpty) return null;

    final dir = File(oldPath).parent.path;
    final newPath = '$dir${Platform.pathSeparator}$trimmed$extWithDot';
    if (newPath == oldPath) return song;
    if (AudioTagEditorService.isBlockedPath(newPath) ||
        File(newPath).existsSync()) {
      return null;
    }

    try {
      await file.rename(newPath);
    } catch (_) {
      return null;
    }

    final updated = song.copyWith(filePath: newPath);
    final ov = _tagOverrides[oldPath];
    remapSongPath(oldPath, newPath);
    final finalSong = updated.copyWith(id: stableIdForPath(newPath));

    if (ov != null) {
      await AudioTagEditorService.clearOverride(oldPath);
      await AudioTagEditorService.saveOverride(newPath, ov);
    }

    return finalSong;
  }

  /// Returns saved per-track lyric timing offset in milliseconds (`MP5`).
  /// Always returns `0` for Private or excluded file paths.
  int lyricsOffsetForSong(String filePath) {
    final clean = filePath.trim();
    if (clean.isEmpty ||
        FileExclusionFilter.isPrivateManagedPath(clean) ||
        FileExclusionFilter.shouldExclude(clean)) {
      return 0;
    }
    return _lyricsOffsets[clean] ?? 0;
  }

  Future<void> setLyricsOffsetForSong(String filePath, int offsetMs) async {
    final clean = filePath.trim();
    if (clean.isEmpty ||
        FileExclusionFilter.isPrivateManagedPath(clean) ||
        FileExclusionFilter.shouldExclude(clean)) {
      return;
    }
    final clamped = offsetMs.clamp(-30000, 30000).toInt();
    if (clamped == 0) {
      _lyricsOffsets.remove(clean);
    } else {
      _lyricsOffsets[clean] = clamped;
    }
    await _saveLyricsOffsets();
  }

  Future<void> loadLyricsOffsets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(lyricsOffsetsPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final key = entry.key.toString();
          if (FileExclusionFilter.isPrivateManagedPath(key) ||
              FileExclusionFilter.shouldExclude(key)) {
            continue;
          }
          final v = entry.value;
          if (v is num) {
            final clamped = v.toInt().clamp(-30000, 30000);
            if (clamped != 0) _lyricsOffsets[key] = clamped;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLyricsOffsets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(lyricsOffsetsPrefKey, jsonEncode(_lyricsOffsets));
    } catch (_) {}
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('music_favorites', jsonEncode(_favoriteIds));
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _playerSubs) {
      unawaited(sub.cancel());
    }
    _playerSubs.clear();
    _positionTimer?.cancel();
    _sleepTimer?.cancel();
    _sleepFadeTimer?.cancel();
    player.dispose();
    MediaNotificationService.instance.hide();
    super.dispose();
  }
}
