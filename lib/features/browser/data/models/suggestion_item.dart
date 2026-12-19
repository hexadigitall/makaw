enum SuggestionSource { history, bookmark, search, openTab, navigate, credential }

class SuggestionItem {
  final String url;
  final String title;
  final String? faviconUrl;
  final SuggestionSource source;
  final double score;
  final int visitCount;
  final int lastVisitTimestamp;

  /// Non-null when a saved login exists for this URL (the username may be
  /// empty if the entry was imported without one).
  final String? savedUsername;

  SuggestionItem({
    required this.url,
    required this.title,
    this.faviconUrl,
    required this.source,
    required this.score,
    this.visitCount = 1,
    this.lastVisitTimestamp = 0,
    this.savedUsername,
  });

  bool get hasSavedLogin => savedUsername != null;

  String get domain {
    try {
      return Uri.parse(url).host.replaceFirst('www.', '');
    } catch (_) {
      return url;
    }
  }

  /// URL shown in the omnibox and suggestion rows without the scheme/`www.`.
  String get displayUrl {
    var u = url.trim();
    final lower = u.toLowerCase();
    if (lower.startsWith('https://')) {
      u = u.substring(8);
    } else if (lower.startsWith('http://')) {
      u = u.substring(7);
    }
    if (u.toLowerCase().startsWith('www.')) u = u.substring(4);
    if (u.endsWith('/') && u.length > 1) u = u.substring(0, u.length - 1);
    return u;
  }

  String get displayTitle {
    if (source == SuggestionSource.navigate && url.isNotEmpty) {
      return url;
    }
    if (source == SuggestionSource.credential) {
      final d = domain;
      if (d.isNotEmpty) return d;
      return title.isNotEmpty ? title : url;
    }
    if (title.isEmpty || title == 'about:blank' || title == url) {
      return domain;
    }
    return title;
  }

  String get displaySubtitle {
    if (source == SuggestionSource.search) return 'Google Search';
    if (source == SuggestionSource.credential) {
      final user = savedUsername ?? '';
      return user.isNotEmpty ? 'Saved login · $user' : 'Saved login';
    }
    if (hasSavedLogin) {
      final user = savedUsername ?? '';
      return user.isNotEmpty ? '$url · Saved login: $user' : '$url · Saved login';
    }
    return url;
  }

  bool get isNavigation => source != SuggestionSource.search;

  String get googleFaviconUrl {
    final d = domain;
    return d.isNotEmpty ? 'https://www.google.com/s2/favicons?domain=$d&sz=64' : '';
  }
}
