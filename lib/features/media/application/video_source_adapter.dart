import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import 'video_watchlist_service.dart';

/// Item returned by a pluggable authorized `VideoSourceAdapter` (`VD1`/`VD2`).
class VideoCatalogItem {
  final String id;
  final String title;
  final WatchlistItemKind kind;
  final String synopsis;
  final String url;
  final String sourceName;
  final int? year;
  final int? durationMinutes;
  final String licenseLabel;

  const VideoCatalogItem({
    required this.id,
    required this.title,
    required this.kind,
    required this.synopsis,
    required this.url,
    required this.sourceName,
    this.year,
    this.durationMinutes,
    this.licenseLabel = 'Public Domain / CC',
  });
}

/// Pluggable legal/authorized video catalog contract (`VD2`).
abstract class VideoSourceAdapter {
  String get id;
  String get displayName;
  Future<List<VideoCatalogItem>> fetchCatalog();
}

/// Curated offline-ready Public Domain & Creative Commons open cinema catalog.
class OpenCinemaCatalogAdapter implements VideoSourceAdapter {
  @override
  String get id => 'open_cinema';

  @override
  String get displayName => 'Open & Creative Commons Cinema';

  static const List<VideoCatalogItem> _curated = [
    VideoCatalogItem(
      id: 'blender_sintel',
      title: 'Sintel',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Blender Foundation open animated fantasy short about a girl searching for her dragon.',
      url: 'https://durian.blender.org/',
      sourceName: 'Blender Studio',
      year: 2010,
      durationMinutes: 15,
      licenseLabel: 'CC-BY 3.0',
    ),
    VideoCatalogItem(
      id: 'blender_tears_of_steel',
      title: 'Tears of Steel',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Open sci-fi short directed by Ian Huberta showcasing open VFX tools in Amsterdam.',
      url: 'https://mango.blender.org/',
      sourceName: 'Blender Studio',
      year: 2012,
      durationMinutes: 12,
      licenseLabel: 'CC-BY 3.0',
    ),
    VideoCatalogItem(
      id: 'blender_big_buck_bunny',
      title: 'Big Buck Bunny',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Open animated comedy short featuring a giant rabbit standing up to forest bullies.',
      url: 'https://peach.blender.org/',
      sourceName: 'Blender Studio',
      year: 2008,
      durationMinutes: 10,
      licenseLabel: 'CC-BY 3.0',
    ),
    VideoCatalogItem(
      id: 'blender_spring',
      title: 'Spring',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Poetic fantasy short about a shepherdess and her dog confronting ancient spirits.',
      url: 'https://studio.blender.org/films/spring/',
      sourceName: 'Blender Studio',
      year: 2019,
      durationMinutes: 8,
      licenseLabel: 'CC-BY 4.0',
    ),
    VideoCatalogItem(
      id: 'ia_charade_1963',
      title: 'Charade',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Classic 1963 mystery thriller restored in the Public Domain archive.',
      url: 'https://archive.org/details/Charade1963',
      sourceName: 'Internet Archive',
      year: 1963,
      durationMinutes: 113,
      licenseLabel: 'Public Domain',
    ),
    VideoCatalogItem(
      id: 'ia_night_of_the_living_dead',
      title: 'Night of the Living Dead',
      kind: WatchlistItemKind.movie,
      synopsis:
          'Landmark 1968 horror classic preserved in the Public Domain collection.',
      url: 'https://archive.org/details/night_of_the_living_dead',
      sourceName: 'Internet Archive',
      year: 1968,
      durationMinutes: 96,
      licenseLabel: 'Public Domain',
    ),
    VideoCatalogItem(
      id: 'nasa_earth_4k',
      title: 'NASA Earth & Space 4K Series',
      kind: WatchlistItemKind.series,
      synopsis:
          'Ultra-HD orbital photography & mission documentaries in the public domain.',
      url: 'https://plus.nasa.gov/',
      sourceName: 'NASA Public Media',
      year: 2024,
      licenseLabel: 'Public Domain (U.S. Gov)',
    ),
  ];

  @override
  Future<List<VideoCatalogItem>> fetchCatalog() async => _curated;
}

/// Safe RSS 2.0 / Atom video podcast feed parser (`VD2`).
class RssVideoFeedParser {
  RssVideoFeedParser._();

  static final RegExp _htmlTags = RegExp(r'<[^>]*>');
  static final RegExp _videoExt = RegExp(
    r'\.(mp4|m4v|mkv|webm|mov)(\?|$)',
    caseSensitive: false,
  );

  static bool _isSafeHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    return (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static String _stripHtml(String input) =>
      input.replaceAll(_htmlTags, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static List<VideoCatalogItem> parseXml(
    String xmlBody, {
    required String sourceName,
  }) {
    final items = <VideoCatalogItem>[];
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xmlBody);
    } catch (_) {
      return items;
    }

    // RSS 2.0 <item>
    for (final node in doc.findAllElements('item')) {
      final title = node.getElement('title')?.innerText.trim() ?? '';
      if (title.isEmpty) continue;
      final desc = _stripHtml(
        node.getElement('description')?.innerText ?? '',
      );
      String? videoUrl;
      for (final enc in node.findElements('enclosure')) {
        final u = enc.getAttribute('url') ?? '';
        final type = (enc.getAttribute('type') ?? '').toLowerCase();
        if (_isSafeHttpUrl(u) &&
            (type.startsWith('video/') || _videoExt.hasMatch(u))) {
          videoUrl = u.trim();
          break;
        }
      }
      if (videoUrl == null) {
        for (final media in node.findAllElements('*')) {
          if (media.localName == 'content') {
            final u = media.getAttribute('url') ?? '';
            final type = (media.getAttribute('type') ?? '').toLowerCase();
            if (_isSafeHttpUrl(u) &&
                (type.startsWith('video/') || _videoExt.hasMatch(u))) {
              videoUrl = u.trim();
              break;
            }
          }
        }
      }
      if (videoUrl == null) continue;
      items.add(VideoCatalogItem(
        id: 'rss_${videoUrl.hashCode.abs()}',
        title: title,
        kind: WatchlistItemKind.series,
        synopsis: desc,
        url: videoUrl,
        sourceName: sourceName,
        licenseLabel: 'RSS Feed',
      ));
    }

    // Atom <entry>
    for (final entry in doc.findAllElements('entry')) {
      final title = entry.getElement('title')?.innerText.trim() ?? '';
      if (title.isEmpty) continue;
      final desc = _stripHtml(entry.getElement('summary')?.innerText ?? '');
      String? videoUrl;
      for (final link in entry.findElements('link')) {
        final rel = (link.getAttribute('rel') ?? '').toLowerCase();
        final type = (link.getAttribute('type') ?? '').toLowerCase();
        final href = link.getAttribute('href') ?? '';
        if (rel == 'enclosure' &&
            _isSafeHttpUrl(href) &&
            (type.startsWith('video/') || _videoExt.hasMatch(href))) {
          videoUrl = href.trim();
          break;
        }
      }
      if (videoUrl == null) continue;
      items.add(VideoCatalogItem(
        id: 'atom_${videoUrl.hashCode.abs()}',
        title: title,
        kind: WatchlistItemKind.series,
        synopsis: desc,
        url: videoUrl,
        sourceName: sourceName,
        licenseLabel: 'Atom Feed',
      ));
    }

    return items;
  }
}

/// Persisted list of user-configured legal RSS/Atom video feed URLs (`VD2`).
class VideoFeedRegistryService extends ChangeNotifier {
  static final VideoFeedRegistryService instance = VideoFeedRegistryService();
  static const String _storageKey = 'video_rss_feeds_v1';

  final List<String> _feedUrls = [];
  List<String> get feedUrls => List.unmodifiable(_feedUrls);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      _feedUrls.clear();
      if (raw != null && raw.isNotEmpty) {
        for (final entry in (jsonDecode(raw) as List<dynamic>)) {
          if (entry is String && RssVideoFeedParser._isSafeHttpUrl(entry)) {
            _feedUrls.add(entry.trim());
          }
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(_feedUrls));
    } catch (_) {}
  }

  Future<bool> addFeedUrl(String rawUrl) async {
    final clean = rawUrl.trim();
    if (!RssVideoFeedParser._isSafeHttpUrl(clean)) return false;
    if (_feedUrls.any((u) => u.toLowerCase() == clean.toLowerCase())) {
      return true;
    }
    _feedUrls.add(clean);
    await _save();
    notifyListeners();
    return true;
  }

  Future<void> removeFeedUrl(String url) async {
    final before = _feedUrls.length;
    _feedUrls.removeWhere((u) => u == url);
    if (_feedUrls.length != before) {
      await _save();
      notifyListeners();
    }
  }
}
