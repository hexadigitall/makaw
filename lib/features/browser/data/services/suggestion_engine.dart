import 'dart:math' as math;

import '../models/suggestion_item.dart';

/// Browser omnibox ranking: local history/bookmarks/shortcuts and open tabs
/// outrank remote Google search suggestions, and partial addresses complete to
/// the full stored URL instead of falling back to a search-only row.
class SuggestionEngine {
  static const int _maxResults = 15;

  /// Built-in common destinations. They remain matchable even if the user
  /// replaced their visible shortcut grid so "common" sites still complete.
  static const List<(String, String)> defaultShortcuts = [
    ('jw.org', 'https://jw.org'),
    ('YouTube', 'https://youtube.com'),
    ('Facebook', 'https://facebook.com'),
    ('Instagram', 'https://instagram.com'),
    ('X', 'https://x.com'),
    ('Amazon', 'https://amazon.com'),
    ('ChatGPT', 'https://chatgpt.com'),
    ('Wikipedia', 'https://wikipedia.org'),
    ('WhatsApp', 'https://whatsapp.com'),
    ('Gmail', 'https://mail.google.com'),
    ('Google', 'https://google.com'),
    ('Booking', 'https://booking.com'),
    ('Weather', 'https://accuweather.com'),
    ('o2tvseries', 'https://o2tvseries.com'),
    ('Nkiri', 'https://thenkiri.com'),
    ('Hexadigitall', 'https://hexadigitall.com'),
  ];

  static List<SuggestionItem> rank({
    required String query,
    required List<Map<String, dynamic>> history,
    required List<(String, String)> shortcuts,
    required List<String> searchSuggestions,
    List<Map<String, dynamic>> openTabs = const [],
    bool isIncognito = false,
  }) {
    final rawQuery = query.trim();
    final lower = rawQuery.toLowerCase();
    final queryNorm = _normalizeForMatch(lower);
    final results = <SuggestionItem>[];
    final seenUrls = <String>{};
    final now = DateTime.now().millisecondsSinceEpoch;

    final shortcutEntries = _mergedShortcuts(shortcuts);

    if (lower.isEmpty) {
      var shortcutRank = 0;
      for (final s in shortcutEntries) {
        final url = s.$2;
        if (!seenUrls.add(_normalizeUrlKey(url))) continue;
        results.add(SuggestionItem(
          url: url,
          title: s.$1,
          source: SuggestionSource.bookmark,
          score: 100.0 - shortcutRank,
        ));
        shortcutRank++;
        if (shortcutRank >= 8) break;
      }
      if (!isIncognito) {
        var historyRank = 0;
        for (final h in history) {
          final url = (h['url'] as String? ?? '').trim();
          if (url.isEmpty) continue;
          if (!seenUrls.add(_normalizeUrlKey(url))) continue;
          results.add(SuggestionItem(
            url: url,
            title: (h['title'] as String? ?? '').trim(),
            source: SuggestionSource.history,
            score: 80.0 - historyRank,
            visitCount: _asInt(h['visit_count'], 1),
            lastVisitTimestamp: _parseTime(h['time']),
            faviconUrl: h['favicon_url'] as String?,
          ));
          historyRank++;
          if (historyRank >= 6) break;
        }
      }
      return results;
    }

    if (!isIncognito) {
      for (final h in history) {
        final url = (h['url'] as String? ?? '').trim();
        final title = (h['title'] as String? ?? '').trim();
        if (url.isEmpty) continue;
        final visitCount = _asInt(h['visit_count'], 1);
        final score = _scoreItem(
          lower,
          queryNorm,
          url,
          title,
          isBookmark: false,
          visitCount: visitCount,
        );
        if (score <= 0) continue;
        if (!seenUrls.add(_normalizeUrlKey(url))) continue;

        results.add(SuggestionItem(
          url: url,
          title: title,
          faviconUrl: h['favicon_url'] as String?,
          source: SuggestionSource.history,
          score: score,
          visitCount: visitCount,
          lastVisitTimestamp: _parseTime(h['time']),
        ));
      }
    }

    for (final s in shortcutEntries) {
      final label = s.$1;
      final url = s.$2;
      final score = _scoreItem(
        lower,
        queryNorm,
        url,
        label,
        isBookmark: true,
      );
      if (score <= 0) continue;
      if (!seenUrls.add(_normalizeUrlKey(url))) continue;

      results.add(SuggestionItem(
        url: url,
        title: label,
        source: SuggestionSource.bookmark,
        score: score,
      ));
    }

    for (final t in openTabs) {
      final url = (t['url'] as String? ?? '').trim();
      final title = (t['title'] as String? ?? '').trim();
      if (url.isEmpty) continue;
      final score = _scoreItem(
        lower,
        queryNorm,
        url,
        title,
        isBookmark: false,
      ) * 0.95;
      if (score <= 0) continue;
      if (!seenUrls.add(_normalizeUrlKey(url))) continue;

      results.add(SuggestionItem(
        url: url,
        title: title,
        source: SuggestionSource.openTab,
        score: score,
      ));
    }

    if (looksLikeUrl(rawQuery)) {
      final directUrl = resolveInputToUrl(rawQuery);
      if (seenUrls.add(_normalizeUrlKey(directUrl))) {
        results.add(SuggestionItem(
          url: directUrl,
          title: directUrl,
          source: SuggestionSource.navigate,
          score: 680,
        ));
      }
    }

    for (final suggestion in searchSuggestions) {
      final searchUrl =
          'https://www.google.com/search?q=${Uri.encodeComponent(suggestion)}';
      if (!seenUrls.add(_normalizeUrlKey(searchUrl))) continue;

      final lowerSuggestion = suggestion.toLowerCase();
      final score = lowerSuggestion == lower
          ? 92.0
          : lowerSuggestion.startsWith(lower)
              ? 82.0
              : 62.0;

      results.add(SuggestionItem(
        url: searchUrl,
        title: suggestion,
        source: SuggestionSource.search,
        score: score,
      ));
    }

    if (!looksLikeUrl(rawQuery)) {
      final directSearchUrl =
          'https://www.google.com/search?q=${Uri.encodeComponent(rawQuery)}';
      if (seenUrls.add(_normalizeUrlKey(directSearchUrl))) {
        results.add(SuggestionItem(
          url: directSearchUrl,
          title: rawQuery,
          source: SuggestionSource.search,
          score: 50,
        ));
      }
    }

    results.sort((a, b) {
      final scoreA = a.score + _recencyBonus(a.lastVisitTimestamp, now);
      final scoreB = b.score + _recencyBonus(b.lastVisitTimestamp, now);
      return scoreB.compareTo(scoreA);
    });

    return results.take(_maxResults).toList();
  }

  /// True when typed input should be treated as a URL rather than a search.
  static bool looksLikeUrl(String raw) {
    final t = raw.trim();
    if (t.isEmpty || t.contains(' ')) return false;
    final lower = t.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('file://') ||
        lower.startsWith('localhost')) {
      return true;
    }
    final hostPart = t.split('/').first;
    if (hostPart.contains('.')) {
      final dot = hostPart.lastIndexOf('.');
      if (dot > 0 &&
          dot < hostPart.length - 1 &&
          !hostPart.endsWith('.') &&
          !hostPart.startsWith('.')) {
        return true;
      }
    }
    return false;
  }

  static String resolveInputToUrl(String raw) {
    final t = raw.trim();
    if (t.startsWith('http://') || t.startsWith('https://')) return t;
    if (t.startsWith('file://')) return t;
    return 'https://$t';
  }

  static SuggestionItem? topNavigationSuggestion(List<SuggestionItem> items) {
    for (final item in items) {
      if (item.source == SuggestionSource.search) break;
      if (item.source == SuggestionSource.navigate) return item;
      if (item.score >= 250) return item;
    }
    return null;
  }

  static List<(String, String)> _mergedShortcuts(
    List<(String, String)> shortcuts,
  ) {
    final merged = <(String, String)>[];
    final seen = <String>{};
    for (final s in [...shortcuts, ...defaultShortcuts]) {
      final url = s.$2.trim();
      if (url.isEmpty) continue;
      if (!seen.add(_normalizeUrlKey(url))) continue;
      merged.add((s.$1.trim().isEmpty ? url : s.$1, url));
    }
    return merged;
  }

  static double _scoreItem(
    String query,
    String queryNorm,
    String url,
    String title, {
    required bool isBookmark,
    int visitCount = 1,
  }) {
    final lowerUrl = url.toLowerCase();
    final urlKey = _normalizeForMatch(lowerUrl);
    final lowerTitle = title.toLowerCase();
    double score = 0;

    if (urlKey == queryNorm || lowerUrl == query) {
      score += 700;
    } else if (urlKey.startsWith(queryNorm)) {
      score += 340;
    } else if (lowerUrl.startsWith(query)) {
      score += 330;
    } else if (urlKey.contains(queryNorm)) {
      score += 160;
    } else if (lowerUrl.contains(query)) {
      score += 140;
    }

    if (lowerTitle == query) {
      score += 380;
    } else if (lowerTitle.startsWith(query)) {
      score += 300;
    } else if (_hasTokenPrefix(lowerTitle, query)) {
      score += 220;
    } else if (lowerTitle.contains(query)) {
      score += 130;
    }

    if (score <= 0) return 0;
    if (isBookmark) score += 45;
    if (visitCount > 1) {
      score += math.min(math.log(visitCount) * 16.0, 64.0);
    }
    return score;
  }

  static bool _hasTokenPrefix(String lowerTitle, String query) {
    if (query.isEmpty) return false;
    final tokens = lowerTitle.split(RegExp(r'[^a-z0-9]+'));
    for (final token in tokens) {
      if (token.isNotEmpty && token.startsWith(query)) return true;
    }
    return false;
  }

  static String _normalizeForMatch(String value) {
    var s = value.trim().toLowerCase();
    s = s.replaceFirst(RegExp(r'^https?://'), '');
    if (s.startsWith('www.')) s = s.substring(4);
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String _normalizeUrlKey(String url) {
    var s = url.trim().toLowerCase();
    s = s.replaceFirst(RegExp(r'^https?://'), '');
    if (s.startsWith('www.')) s = s.substring(4);
    if (s.endsWith('/')) s = s.substring(0, s.length - 1);
    return s;
  }

  static int _asInt(Object? value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  static int _parseTime(Object? raw) {
    if (raw is String) {
      try {
        return DateTime.parse(raw).millisecondsSinceEpoch;
      } catch (_) {}
    }
    return 0;
  }

  static double _recencyBonus(int timestamp, int now) {
    if (timestamp <= 0) return 0;
    final ageMs = now - timestamp;
    final ageHours = ageMs / (1000 * 60 * 60);
    if (ageHours < 1) return 40;
    if (ageHours < 24) return 30;
    if (ageHours < 168) return 20;
    if (ageHours < 720) return 10;
    return 0;
  }
}
