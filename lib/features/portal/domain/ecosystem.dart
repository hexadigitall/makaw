import 'package:flutter/material.dart';

/// Root workspaces reachable from shell navigation.
///
/// Makaw has exactly five systems — Home, Browser, Media, Documents and
/// Studio. Sub-tools (History, Downloads, Music, Terminal, Explorer, ...) are
/// owned by their system and open directly; there are no intermediate
/// ecosystem hub launcher screens.
enum MakawSystem {
  browser('browser', 'Browser', Icons.language_rounded, Color(0xFF00A7C2)),
  media('media', 'Media', Icons.video_collection_outlined, Color(0xFFF87171)),
  documents('documents', 'Documents', Icons.description_rounded, Color(0xFFFBBF24)),
  files('files', 'Files', Icons.folder_open_rounded, Color(0xFF34D399)),
  codeStudio('code_studio', 'Code Studio', Icons.code_rounded, Color(0xFF818CF8)),
  terminal('terminal', 'Terminal', Icons.terminal_rounded, Color(0xFF22D3EE)),
  settings('settings', 'Settings', Icons.settings_rounded, Color(0xFF94A3B8)),
  cloud('cloud', 'Cloud', Icons.cloud_rounded, Color(0xFF60A5FA));

  const MakawSystem(this.id, this.name, this.icon, this.accent);

  final String id;
  final String name;
  final IconData icon;
  final Color accent;
}
