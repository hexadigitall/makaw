import 'dart:math';

import '../domain/entities/song_info.dart';

/// Smart-shuffle ordering for the music queue.
///
/// Pure random shuffle clusters the same artist back-to-back and resurfaces
/// whatever was just played; serial order is alphabetical/album-bound.
/// This orderer instead builds the queue incrementally with weighted
/// sampling:
///
/// * **Hard spacing** — no repeat of an artist within the last two picks
///   while any alternative remains (unknown-artist tracks never block each
///   other). No more than two consecutive songs of the same duration class
///   (short <2m / long >6m) while alternatives remain.
/// * **Soft weights** — favorites boosted, recently played penalized
///   (15m / 2h / 24h tiers), heavily played songs gently demoted, same
///   album as the previous pick and same artist within the last three
///   penalized, duration variety rewarded.
///
/// Deterministic for a given [Random] seed (host-testable). Queues over
/// 3000 songs fall back to one-shot Efraimidis–Spirakis weighted keys
/// (favorites/recency/plays only) to stay O(n log n).
class SmartShuffle {
  SmartShuffle._();

  static const int _largeQueueThreshold = 3000;

  static List<SongInfo> order(
    List<SongInfo> songs, {
    required Random random,
    Set<int> favoriteIds = const {},
    Map<String, int> playCounts = const {},
    Map<String, int> lastPlayedMs = const {},
    int? nowMs,
  }) {
    if (songs.length <= 1) return List<SongInfo>.from(songs);
    if (songs.length == 2) {
      final copy = List<SongInfo>.from(songs);
      if (random.nextBool()) {
        final tmp = copy[0];
        copy[0] = copy[1];
        copy[1] = tmp;
      }
      return copy;
    }
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (songs.length > _largeQueueThreshold) {
      return _orderLarge(
        songs,
        random: random,
        favoriteIds: favoriteIds,
        playCounts: playCounts,
        lastPlayedMs: lastPlayedMs,
        now: now,
      );
    }
    return _orderIterative(
      songs,
      random: random,
      favoriteIds: favoriteIds,
      playCounts: playCounts,
      lastPlayedMs: lastPlayedMs,
      now: now,
    );
  }

  static String _artistKey(SongInfo s) {
    final a = s.artist.trim().toLowerCase();
    if (a.isEmpty || a == '<unknown>') return '__unknown_${s.id}';
    return a;
  }

  static String _albumKey(SongInfo s) {
    final a = s.album.trim().toLowerCase();
    if (a.isEmpty || a == '<unknown>') return '__ualbum_${s.id}';
    return '${_artistKey(s)}|$a';
  }

  static int _durationClass(SongInfo s) {
    final sec = s.duration ~/ 1000;
    if (sec < 120) return 0;
    if (sec > 360) return 2;
    return 1;
  }

  static double _staticWeight(
    SongInfo s,
    Set<int> favoriteIds,
    Map<String, int> playCounts,
    Map<String, int> lastPlayedMs,
    int now,
  ) {
    var w = 1.0;
    if (favoriteIds.contains(s.id)) w *= 1.7;
    final plays = playCounts[s.filePath] ?? 0;
    if (plays > 0) w *= 1.0 / (1.0 + 0.18 * log(1.0 + plays));
    final last = lastPlayedMs[s.filePath];
    if (last != null) {
      final ageMs = now - last;
      if (ageMs >= 0 && ageMs < 15 * 60 * 1000) {
        w *= 0.3;
      } else if (ageMs < 2 * 3600 * 1000) {
        w *= 0.6;
      } else if (ageMs < 24 * 3600 * 1000) {
        w *= 0.85;
      }
    }
    return w;
  }

  static List<SongInfo> _orderLarge(
    List<SongInfo> songs, {
    required Random random,
    required Set<int> favoriteIds,
    required Map<String, int> playCounts,
    required Map<String, int> lastPlayedMs,
    required int now,
  }) {
    final keyed = <(double, SongInfo)>[];
    for (final s in songs) {
      final w = _staticWeight(s, favoriteIds, playCounts, lastPlayedMs, now);
      final u = random.nextDouble().clamp(1e-12, 1.0);
      keyed.add((pow(u, 1.0 / w).toDouble(), s));
    }
    keyed.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final e in keyed) e.$2];
  }

  static List<SongInfo> _orderIterative(
    List<SongInfo> songs, {
    required Random random,
    required Set<int> favoriteIds,
    required Map<String, int> playCounts,
    required Map<String, int> lastPlayedMs,
    required int now,
  }) {
    final remaining = List<SongInfo>.from(songs);
    final picked = <SongInfo>[];
    final recentArtists = <String>[];

    double weightFor(SongInfo s) {
      var w = _staticWeight(s, favoriteIds, playCounts, lastPlayedMs, now);
      if (picked.isNotEmpty && _albumKey(s) == _albumKey(picked.last)) {
        w *= 0.55;
      }
      final start = recentArtists.length > 3 ? recentArtists.length - 3 : 0;
      if (recentArtists.sublist(start).contains(_artistKey(s))) {
        w *= 0.55;
      }
      if (picked.length >= 2) {
        final dc = _durationClass(s);
        if (_durationClass(picked.last) == dc &&
            _durationClass(picked[picked.length - 2]) == dc) {
          w *= 0.65;
        }
      }
      return w;
    }

    while (remaining.isNotEmpty) {
      final windowStart = recentArtists.length > 2 ? recentArtists.length - 2 : 0;
      final lastTwo = recentArtists.sublist(windowStart).toSet();
      var pool = remaining
          .where((s) => !lastTwo.contains(_artistKey(s)))
          .toList();
      if (pool.isEmpty) pool = remaining;
      if (picked.length >= 2) {
        final dc = _durationClass(picked.last);
        if (_durationClass(picked[picked.length - 2]) == dc) {
          final filtered =
              pool.where((s) => _durationClass(s) != dc).toList();
          if (filtered.isNotEmpty) pool = filtered;
        }
      }
      var total = 0.0;
      final weights = <double>[];
      for (final s in pool) {
        final w = weightFor(s);
        weights.add(w);
        total += w;
      }
      var r = random.nextDouble() * total;
      var chosen = pool.last;
      for (var i = 0; i < pool.length; i++) {
        r -= weights[i];
        if (r <= 0) {
          chosen = pool[i];
          break;
        }
      }
      picked.add(chosen);
      remaining.remove(chosen);
      recentArtists.add(_artistKey(chosen));
      if (recentArtists.length > 6) recentArtists.removeAt(0);
    }
    return picked;
  }
}
