import 'package:flutter/material.dart';

import '../../../core/brand/makaw_brand.dart';

/// Root workspaces reachable from shell navigation.
///
/// Makaw has exactly five systems — Home (Perch), Browser (Compass), Media
/// (Lounge), Documents (Folio) and Studio (Anvil), plus Iris for photos and
/// standalone utility surfaces. Sub-tools (History, Downloads, Music, Shell,
/// Explorer, ...) are owned by their system and open directly; there are no
/// intermediate ecosystem hub launcher screens.
enum MakawSystem {
  browser('browser', MakawBrand.browser, MakawBrand.browserAlias,
      Icons.language_rounded, Color(0xFF00A7C2)),
  media('media', MakawBrand.media, MakawBrand.mediaAlias,
      Icons.video_collection_outlined, Color(0xFFF87171)),
  documents('documents', MakawBrand.documents, MakawBrand.documentsAlias,
      Icons.description_rounded, Color(0xFFFBBF24)),
  files('files', MakawBrand.files, MakawBrand.filesAlias,
      Icons.folder_open_rounded, Color(0xFF34D399)),
  codeStudio('code_studio', MakawBrand.studio, MakawBrand.studioAlias,
      Icons.code_rounded, Color(0xFF818CF8)),
  terminal('terminal', MakawBrand.shell, MakawBrand.shellAlias,
      Icons.terminal_rounded, Color(0xFF22D3EE)),
  settings('settings', 'Settings', 'Settings', Icons.settings_rounded,
      Color(0xFF94A3B8)),
  cloud('cloud', 'Cloud', 'Cloud Sync', Icons.cloud_rounded,
      Color(0xFF60A5FA));

  const MakawSystem(this.id, this.name, this.alias, this.icon, this.accent);

  final String id;
  final String name;
  final String alias;
  final IconData icon;
  final Color accent;

  String get dualLabel => MakawBrand.dual(name, alias);
}
