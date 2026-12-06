import '../../../../core/platform/file_exclusion_filter.dart';
import '../domain/entities/song_info.dart';

enum SmartMixKind {
  mostPlayed,
  recentlyAdded,
  neverPlayed,
  forgottenFavorites,
}

/// Auto-generated offline smart playlist computed strictly from local library
/// signals (`MP5`). Excludes OS metadata, private vaults, and sensitive paths.
class MusicSmartMix {
  final SmartMixKind kind;
  final String title;
  final String subtitle;
  final List<SongInfo> tracks;

  const MusicSmartMix({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.tracks,
  });
}

/// Deterministic builder for local Music smart mixes (`MP5`).
class MusicSmartMixes {
  MusicSmartMixes._();

  static const int _fourteenDaysMs = 14 * 24 * 60 * 60 * 1000;

  static List<MusicSmartMix> buildAll(
    List<SongInfo> songs, {
    required Map<String, int> playCounts,
    required Map<String, int> lastPlayedMs,
    required Set<String> favoritePaths,
    Map<String, int>? addedAtMs,
    int? nowMs,
    int limit = 30,
  }) {
    final safeSongs = [
      for (final s in songs)
        if (!FileExclusionFilter.shouldExclude(s.filePath) &&
            !FileExclusionFilter.isPrivateManagedPath(s.filePath))
          s,
    ];
    if (safeSongs.isEmpty) return const [];

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final staleThreshold = now - _fourteenDaysMs;

    final mostPlayedTracks = [
      for (final s in safeSongs)
        if ((playCounts[s.filePath] ?? 0) > 0) s,
    ]..sort((a, b) {
        final byCount =
            (playCounts[b.filePath] ?? 0).compareTo(playCounts[a.filePath] ?? 0);
        if (byCount != 0) return byCount;
        return a.displayTitle.compareTo(b.displayTitle);
      });

    final recentTracks = List<SongInfo>.from(safeSongs)
      ..sort((a, b) {
        final aTs = addedAtMs?[a.filePath] ?? a.id;
        final bTs = addedAtMs?[b.filePath] ?? b.id;
        final byAdded = bTs.compareTo(aTs);
        if (byAdded != 0) return byAdded;
        return a.displayTitle.compareTo(b.displayTitle);
      });

    final neverPlayedTracks = [
      for (final s in safeSongs)
        if ((playCounts[s.filePath] ?? 0) == 0) s,
    ]..sort((a, b) {
        final aTs = addedAtMs?[a.filePath] ?? a.id;
        final bTs = addedAtMs?[b.filePath] ?? b.id;
        return bTs.compareTo(aTs);
      });

    final forgottenTracks = [
      for (final s in safeSongs)
        if (favoritePaths.contains(s.filePath) &&
            (lastPlayedMs[s.filePath] ?? 0) <= staleThreshold)
          s,
    ]..sort((a, b) {
        final byOldest =
            (lastPlayedMs[a.filePath] ?? 0).compareTo(lastPlayedMs[b.filePath] ?? 0);
        if (byOldest != 0) return byOldest;
        return a.displayTitle.compareTo(b.displayTitle);
      });

    final mixes = <MusicSmartMix>[];
    if (mostPlayedTracks.isNotEmpty) {
      mixes.add(MusicSmartMix(
        kind: SmartMixKind.mostPlayed,
        title: 'Most Played',
        subtitle: '${mostPlayedTracks.take(limit).length} heavy rotation tracks',
        tracks: mostPlayedTracks.take(limit).toList(),
      ));
    }
    if (recentTracks.isNotEmpty) {
      mixes.add(MusicSmartMix(
        kind: SmartMixKind.recentlyAdded,
        title: 'Recently Added',
        subtitle: '${recentTracks.take(limit).length} newest tracks',
        tracks: recentTracks.take(limit).toList(),
      ));
    }
    if (neverPlayedTracks.isNotEmpty) {
      mixes.add(MusicSmartMix(
        kind: SmartMixKind.neverPlayed,
        title: 'Unplayed Discovery',
        subtitle: '${neverPlayedTracks.take(limit).length} unheard tracks',
        tracks: neverPlayedTracks.take(limit).toList(),
      ));
    }
    if (forgottenTracks.isNotEmpty) {
      mixes.add(MusicSmartMix(
        kind: SmartMixKind.forgottenFavorites,
        title: 'Forgotten Favorites',
        subtitle: '${forgottenTracks.take(limit).length} favorites untouched 14+ days',
        tracks: forgottenTracks.take(limit).toList(),
      ));
    }
    return List.unmodifiable(mixes);
  }
}
