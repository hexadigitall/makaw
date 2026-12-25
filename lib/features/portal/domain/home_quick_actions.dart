import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stable command IDs for Makaw Home Quick Actions (`HM2`).
enum HomeQuickActionId {
  newTab('new_tab'),
  search('search'),
  music('music'),
  video('video'),
  files('files'),
  media('media'),
  iris('iris'),
  documents('documents'),
  ai('ai'),
  downloads('downloads'),
  studio('studio'),
  terminal('terminal'),
  incognito('incognito');

  final String storageKey;
  const HomeQuickActionId(this.storageKey);

  static HomeQuickActionId? fromStorageKey(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    for (final id in values) {
      if (id.storageKey == raw) return id;
    }
    return null;
  }
}

/// Visual & descriptive metadata for each Quick Action in the Home catalog.
class HomeQuickActionSpec {
  final HomeQuickActionId id;
  final String label;
  final IconData icon;
  final Color darkColor;
  final Color lightColor;
  final String description;

  const HomeQuickActionSpec({
    required this.id,
    required this.label,
    required this.icon,
    required this.darkColor,
    required this.lightColor,
    required this.description,
  });

  Color colorFor(bool isDark) => isDark ? darkColor : lightColor;
}

/// Persists pinned Quick Actions (`2..4` items) with sane defaults (`New Tab / Search / Music / Video`).
class HomeQuickActionsStore {
  static const String prefsKey = 'home_quick_action_ids';
  static const int minPinned = 2;
  static const int maxPinned = 4;

  static const List<HomeQuickActionId> defaultIds = [
    HomeQuickActionId.newTab,
    HomeQuickActionId.search,
    HomeQuickActionId.music,
    HomeQuickActionId.video,
  ];

  static const Map<HomeQuickActionId, HomeQuickActionSpec> catalog = {
    HomeQuickActionId.newTab: HomeQuickActionSpec(
      id: HomeQuickActionId.newTab,
      label: 'New Tab',
      icon: Icons.add_rounded,
      darkColor: Color(0xFF38BDF8),
      lightColor: Color(0xFF0284C7),
      description: 'Open regular Compass (Browser) tab',
    ),
    HomeQuickActionId.search: HomeQuickActionSpec(
      id: HomeQuickActionId.search,
      label: 'Search',
      icon: Icons.travel_explore,
      darkColor: Color(0xFFA78BFA),
      lightColor: Color(0xFF7C3AED),
      description: 'Universal local & web search',
    ),
    HomeQuickActionId.music: HomeQuickActionSpec(
      id: HomeQuickActionId.music,
      label: 'Echo',
      icon: Icons.music_note_rounded,
      darkColor: Color(0xFFF472B6),
      lightColor: Color(0xFFDB2777),
      description: 'Open Echo (Music) player',
    ),
    HomeQuickActionId.video: HomeQuickActionSpec(
      id: HomeQuickActionId.video,
      label: 'Cinema',
      icon: Icons.smart_display_rounded,
      darkColor: Color(0xFFF87171),
      lightColor: Color(0xFFDC2626),
      description: 'Open Cinema (Video) library',
    ),
    HomeQuickActionId.files: HomeQuickActionSpec(
      id: HomeQuickActionId.files,
      label: 'Files',
      icon: Icons.folder_outlined,
      darkColor: Color(0xFF34D399),
      lightColor: Color(0xFF059669),
      description: 'Browse device folders',
    ),
    HomeQuickActionId.media: HomeQuickActionSpec(
      id: HomeQuickActionId.media,
      label: 'Lounge',
      icon: Icons.video_collection_outlined,
      darkColor: Color(0xFFFB7185),
      lightColor: Color(0xFFE11D48),
      description: 'Unified Echo (Music), Cinema (Video) & Iris (Photos)',
    ),
    HomeQuickActionId.iris: HomeQuickActionSpec(
      id: HomeQuickActionId.iris,
      label: 'Iris',
      icon: Icons.auto_fix_high_rounded,
      darkColor: Color(0xFF818CF8),
      lightColor: Color(0xFF4F46E5),
      description: 'Open Iris (Gallery) photo editor',
    ),
    HomeQuickActionId.documents: HomeQuickActionSpec(
      id: HomeQuickActionId.documents,
      label: 'Folio',
      icon: Icons.edit_document,
      darkColor: Color(0xFFFBBF24),
      lightColor: Color(0xFFD97706),
      description: 'Open Folio (Documents) reader library',
    ),
    HomeQuickActionId.ai: HomeQuickActionSpec(
      id: HomeQuickActionId.ai,
      label: 'AI Chat',
      icon: Icons.auto_awesome,
      darkColor: Color(0xFF60A5FA),
      lightColor: Color(0xFF2563EB),
      description: 'Ask Makaw AI Assistant',
    ),
    HomeQuickActionId.downloads: HomeQuickActionSpec(
      id: HomeQuickActionId.downloads,
      label: 'Downloads',
      icon: Icons.download_rounded,
      darkColor: Color(0xFF38BDF8),
      lightColor: Color(0xFF0284C7),
      description: 'View downloads & private vault',
    ),
    HomeQuickActionId.studio: HomeQuickActionSpec(
      id: HomeQuickActionId.studio,
      label: 'Anvil',
      icon: Icons.code_rounded,
      darkColor: Color(0xFF818CF8),
      lightColor: Color(0xFF4F46E5),
      description: 'Open Anvil (Studio) IDE',
    ),
    HomeQuickActionId.terminal: HomeQuickActionSpec(
      id: HomeQuickActionId.terminal,
      label: 'Shell',
      icon: Icons.terminal_rounded,
      darkColor: Color(0xFF22D3EE),
      lightColor: Color(0xFF0891B2),
      description: 'Open Shell (Terminal) & SSH sessions',
    ),
    HomeQuickActionId.incognito: HomeQuickActionSpec(
      id: HomeQuickActionId.incognito,
      label: 'Incognito',
      icon: Icons.visibility_off_outlined,
      darkColor: Color(0xFFC084FC),
      lightColor: Color(0xFF9333EA),
      description: 'Open an Incognito (private browsing) tab',
    ),
  };

  static List<HomeQuickActionId> sanitize(Iterable<String>? raw) {
    if (raw == null) return List<HomeQuickActionId>.from(defaultIds);
    final result = <HomeQuickActionId>[];
    final seen = <HomeQuickActionId>{};
    for (final entry in raw) {
      final parsed = HomeQuickActionId.fromStorageKey(entry);
      if (parsed != null && seen.add(parsed)) {
        result.add(parsed);
        if (result.length >= maxPinned) break;
      }
    }
    if (result.length < minPinned) {
      return List<HomeQuickActionId>.from(defaultIds);
    }
    return result;
  }

  static Future<List<HomeQuickActionId>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return sanitize(prefs.getStringList(prefsKey));
  }

  static Future<void> save(List<HomeQuickActionId> ids) async {
    final sanitized = sanitize(ids.map((e) => e.storageKey));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      prefsKey,
      sanitized.map((e) => e.storageKey).toList(),
    );
  }

  static Future<List<HomeQuickActionId>> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
    return List<HomeQuickActionId>.from(defaultIds);
  }
}
