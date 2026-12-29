import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/storage/lrc_storage_service.dart';

/// Visual themes for the lyrics surface, persisted per device.
enum LyricsThemeKind { classic, aurora, neon, paper, karaoke }

extension LyricsThemeKindX on LyricsThemeKind {
  String get label => switch (this) {
        LyricsThemeKind.classic => 'Classic Glass',
        LyricsThemeKind.aurora => 'Aurora',
        LyricsThemeKind.neon => 'Neon Glow',
        LyricsThemeKind.paper => 'Warm Paper',
        LyricsThemeKind.karaoke => 'Karaoke XL',
      };
  String get tag => switch (this) {
        LyricsThemeKind.classic => 'classic',
        LyricsThemeKind.aurora => 'aurora',
        LyricsThemeKind.neon => 'neon',
        LyricsThemeKind.paper => 'paper',
        LyricsThemeKind.karaoke => 'karaoke',
      };
  static LyricsThemeKind fromTag(String? tag) {
    for (final t in LyricsThemeKind.values) {
      if (t.tag == tag) return t;
    }
    return LyricsThemeKind.classic;
  }
}

/// Professional karaoke-grade synced lyrics view with smooth auto-scroll,
/// multi-line wrapping, tap-to-seek, timing offset tuner, and Creator Studio launch.
class SyncedLyricsView extends StatefulWidget {
  final List<LrcLine> syncedLines;
  final String plainText;
  final String sourceLabel;
  final Duration position;
  final Color accentColor;
  final bool isLoading;
  final int offsetMs;
  final ValueChanged<int>? onOffsetChanged;
  final ValueChanged<Duration>? onSeekToLine;
  final VoidCallback onOpenCreator;
  final VoidCallback onSearchOnline;
  final VoidCallback onImportFile;
  final VoidCallback onPasteClipboard;
  final VoidCallback onOpenLyricsFolder;
  final VoidCallback? onExpandFullscreen;

  const SyncedLyricsView({
    super.key,
    required this.syncedLines,
    required this.plainText,
    required this.sourceLabel,
    required this.position,
    required this.accentColor,
    this.isLoading = false,
    this.offsetMs = 0,
    this.onOffsetChanged,
    this.onSeekToLine,
    required this.onOpenCreator,
    required this.onSearchOnline,
    required this.onImportFile,
    required this.onPasteClipboard,
    required this.onOpenLyricsFolder,
    this.onExpandFullscreen,
  });

  @override
  State<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends State<SyncedLyricsView> {
  final ScrollController _scrollCtrl = ScrollController();
  final Map<int, GlobalKey> _itemKeys = {};
  int _lastActiveIdx = -1;
  DateTime _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);

  LyricsThemeKind _theme = LyricsThemeKind.classic;
  double _fontScale = 1.0;
  bool _alignCenter = true;
  final ValueNotifier<String> _floatLine = ValueNotifier<String>('');
  OverlayEntry? _floatEntry;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _theme = LyricsThemeKindX.fromTag(prefs.getString('makaw_lyrics_theme'));
        _fontScale = (prefs.getDouble('makaw_lyrics_font_scale') ?? 1.0)
            .clamp(0.85, 1.5);
        _alignCenter = prefs.getBool('makaw_lyrics_align_center') ?? true;
      });
    });
  }

  @override
  void dispose() {
    _hideFloating();
    _floatLine.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _persistLyricsPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('makaw_lyrics_theme', _theme.tag);
    await prefs.setDouble('makaw_lyrics_font_scale', _fontScale);
    await prefs.setBool('makaw_lyrics_align_center', _alignCenter);
  }

  bool get _isPaper => _theme == LyricsThemeKind.paper;

  Color get _activeTextColor {
    if (_isPaper) return const Color(0xFF111827);
    if (_theme == LyricsThemeKind.neon) return widget.accentColor;
    return Colors.white;
  }

  Color get _futureTextColor {
    if (_isPaper) return const Color(0xFF5B5346);
    return Colors.white.withValues(alpha: 0.68);
  }

  Color get _pastTextColor {
    if (_isPaper) return const Color(0xFF9A8F7D);
    return Colors.white.withValues(alpha: 0.45);
  }

  Decoration _containerDecoration() {
    switch (_theme) {
      case LyricsThemeKind.aurora:
        return BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1B1035), Color(0xFF0B2B33)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        );
      case LyricsThemeKind.neon:
        return BoxDecoration(
          color: Colors.black.withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: widget.accentColor.withValues(alpha: 0.5)),
        );
      case LyricsThemeKind.paper:
        return BoxDecoration(
          color: const Color(0xFFF6EFE3),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFE3D5BE)),
        );
      case LyricsThemeKind.karaoke:
        return BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: widget.accentColor.withValues(alpha: 0.35)),
        );
      case LyricsThemeKind.classic:
        return BoxDecoration(
          color: Colors.black.withValues(alpha: 0.42),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        );
    }
  }

  void _showThemePicker() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF141826),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Lyrics theme',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                for (final t in LyricsThemeKind.values)
                  ListTile(
                    leading: Icon(
                      _theme == t
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: _theme == t
                          ? widget.accentColor
                          : Colors.white54,
                    ),
                    title: Text(t.label,
                        style: const TextStyle(color: Colors.white)),
                    subtitle: Text(
                      switch (t) {
                        LyricsThemeKind.classic => 'Dark glass — the default look',
                        LyricsThemeKind.aurora => 'Deep violet-to-teal gradient',
                        LyricsThemeKind.neon => 'Black with glowing accent line',
                        LyricsThemeKind.paper => 'Warm light paper, easy in daylight',
                        LyricsThemeKind.karaoke => 'Extra-large high-contrast type',
                      },
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12),
                    ),
                    onTap: () {
                      setSheetState(() => _theme = t);
                      setState(() => _theme = t);
                      _persistLyricsPrefs();
                    },
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('Text size',
                        style: TextStyle(color: Colors.white70)),
                    const Spacer(),
                    Text('${(_fontScale * 100).round()}%',
                        style: const TextStyle(color: Colors.white54)),
                  ],
                ),
                Slider(
                  value: _fontScale,
                  min: 0.85,
                  max: 1.5,
                  divisions: 13,
                  onChanged: (v) {
                    setSheetState(() => _fontScale = v);
                    setState(() => _fontScale = v);
                    _persistLyricsPrefs();
                  },
                ),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                        value: true,
                        label: Text('Center'),
                        icon: Icon(Icons.format_align_center_rounded,
                            size: 16)),
                    ButtonSegment(
                        value: false,
                        label: Text('Left'),
                        icon: Icon(Icons.format_align_left_rounded,
                            size: 16)),
                  ],
                  selected: {_alignCenter},
                  onSelectionChanged: (s) {
                    setSheetState(() => _alignCenter = s.first);
                    setState(() => _alignCenter = s.first);
                    _persistLyricsPrefs();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _toggleFloating() {
    if (_floatEntry != null) {
      _hideFloating();
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _FloatingLyricsPill(
        lineListenable: _floatLine,
        onClose: () {
          if (_floatEntry == entry) _floatEntry = null;
          entry.remove();
        },
        onExpand: () {
          if (_floatEntry == entry) _floatEntry = null;
          entry.remove();
          widget.onExpandFullscreen?.call();
        },
      ),
    );
    _floatEntry = entry;
    overlay.insert(entry);
    setState(() {});
  }

  void _hideFloating() {
    _floatEntry?.remove();
    _floatEntry = null;
  }

  int _computeActiveIndex() {
    if (widget.syncedLines.isEmpty) return -1;
    final adjustedPos = widget.position + Duration(milliseconds: widget.offsetMs);
    int idx = -1;
    for (int i = 0; i < widget.syncedLines.length; i++) {
      if (widget.syncedLines[i].time <= adjustedPos) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  @override
  void didUpdateWidget(SyncedLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final activeIdx = _computeActiveIndex();
    if (activeIdx >= 0 && activeIdx != _lastActiveIdx) {
      _lastActiveIdx = activeIdx;
      _floatLine.value = widget.syncedLines[activeIdx].text;
      final now = DateTime.now();
      // Give the user 3 seconds grace if they manually scrolled to read ahead/back
      if (now.difference(_userScrolledAt).inSeconds >= 3) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLine(activeIdx));
      }
    }
  }

  void _scrollToLine(int idx) {
    final key = _itemKeys[idx];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.42,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: _containerDecoration(),
      child: Column(
        children: [
          _buildTopToolbar(),
          Expanded(child: _buildBody()),
          if (widget.syncedLines.isNotEmpty && widget.onOffsetChanged != null)
            _buildOffsetBar(),
        ],
      ),
    );
  }

  Widget _buildTopToolbar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: Row(
        children: [
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: widget.accentColor.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                widget.syncedLines.isNotEmpty
                    ? (widget.sourceLabel.isNotEmpty ? widget.sourceLabel : 'Synced LRC')
                    : (widget.plainText.isNotEmpty ? 'Plain Lyrics' : 'Lyrics'),
                style: TextStyle(color: widget.accentColor, fontSize: 10, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(width: 4),
          _miniToolBtn(Icons.palette_outlined, 'Lyrics theme & text', _showThemePicker),
          _miniToolBtn(
            _floatEntry != null
                ? Icons.picture_in_picture_alt_rounded
                : Icons.picture_in_picture_alt_outlined,
            _floatEntry != null ? 'Hide floating lyrics' : 'Float lyrics over Makaw',
            _toggleFloating,
          ),
          _miniToolBtn(Icons.edit_note_rounded, 'Creator Studio', widget.onOpenCreator),
          _miniToolBtn(Icons.copy_rounded, 'Copy LRC', () {
            final text = widget.syncedLines.isNotEmpty
                ? LrcStorageService.formatLrc(title: '', lines: widget.syncedLines)
                : widget.plainText;
            if (text.trim().isNotEmpty) {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Lyrics copied to clipboard'), duration: Duration(seconds: 2)),
              );
            }
          }),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded, color: Colors.white, size: 18),
            color: const Color(0xFF1A2238),
            tooltip: 'Lyrics actions',
            onSelected: (v) {
              if (v == 'create') widget.onOpenCreator();
              else if (v == 'search') widget.onSearchOnline();
              else if (v == 'paste') widget.onPasteClipboard();
              else if (v == 'import') widget.onImportFile();
              else if (v == 'folder') widget.onOpenLyricsFolder();
              else if (v == 'expand') widget.onExpandFullscreen?.call();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'create', child: Text('Create / Sync Lyrics Studio', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'search', child: Text('Search Online & Offline', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'paste', child: Text('Paste from Clipboard', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'import', child: Text('Import .lrc / .txt File', style: TextStyle(color: Colors.white))),
              const PopupMenuItem(value: 'folder', child: Text('Open MakawLyrics Folder', style: TextStyle(color: Colors.white))),
              if (widget.onExpandFullscreen != null)
                const PopupMenuItem(value: 'expand', child: Text('Full-Screen Karaoke View', style: TextStyle(color: Color(0xFF38BDF8)))),
            ],
          ),
          if (widget.onExpandFullscreen != null)
            _miniToolBtn(Icons.open_in_full_rounded, 'Expand', widget.onExpandFullscreen!),
        ],
      ),
    );
  }

  Widget _miniToolBtn(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: Icon(icon, color: Colors.white70, size: 18),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (widget.isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: widget.accentColor),
            const SizedBox(height: 10),
            const Text('Searching offline & online lyrics...', style: TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      );
    }

    if (widget.syncedLines.isNotEmpty) {
      final activeIdx = _computeActiveIndex();
      return NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          _userScrolledAt = DateTime.now();
          return false;
        },
        child: SingleChildScrollView(
          controller: _scrollCtrl,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: Column(
            children: [
              const SizedBox(height: 24),
              for (int i = 0; i < widget.syncedLines.length; i++) _buildSyncedRow(i, activeIdx),
              const SizedBox(height: 48),
            ],
          ),
        ),
      );
    }

    if (widget.plainText.trim().isNotEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            SelectableText(
              widget.plainText,
              textAlign: _alignCenter ? TextAlign.center : TextAlign.left,
              style: TextStyle(
                color: _isPaper
                    ? const Color(0xFF2B2620)
                    : Colors.white.withValues(alpha: 0.87),
                fontSize: 15 * _fontScale,
                height: 1.7,
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: widget.onOpenCreator,
              icon: Icon(Icons.timer_rounded, size: 16, color: widget.accentColor),
              label: Text('Add Timers in Lyrics Studio', style: TextStyle(color: widget.accentColor, fontSize: 12)),
              style: OutlinedButton.styleFrom(side: BorderSide(color: widget.accentColor.withValues(alpha: 0.5))),
            ),
          ],
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lyrics_outlined, color: Colors.white54, size: 42),
            const SizedBox(height: 10),
            const Text('No lyrics found for this track yet',
                style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: widget.accentColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: widget.onOpenCreator,
                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                  label: const Text('Create / Sync Lyrics', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: widget.onSearchOnline,
                  icon: const Icon(Icons.search_rounded, size: 15),
                  label: const Text('Retry Search', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncedRow(int i, int activeIdx) {
    final key = _itemKeys.putIfAbsent(i, () => GlobalKey());
    final line = widget.syncedLines[i];
    final isActive = i == activeIdx;
    final isPast = i < activeIdx;

    return GestureDetector(
      key: key,
      onTap: () => widget.onSeekToLine?.call(line.time),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: isActive ? 10 : 6),
        decoration: isActive
            ? BoxDecoration(
                color: widget.accentColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: widget.accentColor.withValues(alpha: 0.45)),
              )
            : null,
        child: Text(
          line.text,
          textAlign: _alignCenter ? TextAlign.center : TextAlign.left,
          softWrap: true,
          style: TextStyle(
            color: isActive
                ? _activeTextColor
                : (isPast ? _pastTextColor : _futureTextColor),
            fontSize: (isActive ? 17.5 : 14) *
                _fontScale *
                (_theme == LyricsThemeKind.karaoke ? 1.25 : 1.0),
            height: 1.45,
            fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
            shadows: isActive
                ? [
                    Shadow(
                      color: widget.accentColor
                          .withValues(alpha: _theme == LyricsThemeKind.neon ? 0.85 : 0.6),
                      blurRadius: _theme == LyricsThemeKind.neon ? 18 : 12,
                    ),
                  ]
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildOffsetBar() {
    final sec = (widget.offsetMs / 1000).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
    final sign = widget.offsetMs > 0 ? '+' : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
      ),
      child: Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Sync:', style: TextStyle(color: Colors.white54, fontSize: 10.5)),
              const SizedBox(width: 6),
              _offsetStep('-0.5s', () => widget.onOffsetChanged!(widget.offsetMs - 500)),
              const SizedBox(width: 4),
              _offsetStep('-0.25s', () => widget.onOffsetChanged!(widget.offsetMs - 250)),
              const SizedBox(width: 6),
              InkWell(
                onTap: widget.offsetMs == 0 ? null : () => widget.onOffsetChanged!(0),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    widget.offsetMs == 0 ? '0.0s' : '$sign${sec}s (Reset)',
                    style: TextStyle(
                      color: widget.accentColor,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _offsetStep('+0.25s', () => widget.onOffsetChanged!(widget.offsetMs + 250)),
              const SizedBox(width: 4),
              _offsetStep('+0.5s', () => widget.onOffsetChanged!(widget.offsetMs + 500)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _offsetStep(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10.5, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Draggable floating lyrics pill shown over Makaw surfaces while music
/// keeps playing. It follows the synced line via [lineListenable], fades
/// when idle, expands to the full lyrics view on tap, and closes via its
/// X. (Home-screen overlay outside Makaw needs the system overlay
/// permission + a native service — scoped as a follow-up; see report.)
class _FloatingLyricsPill extends StatefulWidget {
  final ValueNotifier<String> lineListenable;
  final VoidCallback onClose;
  final VoidCallback onExpand;

  const _FloatingLyricsPill({
    required this.lineListenable,
    required this.onClose,
    required this.onExpand,
  });

  @override
  State<_FloatingLyricsPill> createState() => _FloatingLyricsPillState();
}

class _FloatingLyricsPillState extends State<_FloatingLyricsPill> {
  Offset _drag = Offset.zero;
  bool _dimmed = false;
  Timer? _idleTimer;

  void _poke() {
    if (!mounted) return;
    setState(() => _dimmed = false);
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _dimmed = true);
    });
  }

  @override
  void initState() {
    super.initState();
    _idleTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _dimmed = true);
    });
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Positioned(
      right: 14,
      bottom: mq.padding.bottom + 90,
      child: Transform.translate(
        offset: _drag,
        child: Listener(
          onPointerDown: (_) => _poke(),
          child: GestureDetector(
            onTap: widget.onExpand,
            onPanUpdate: (d) {
              _poke();
              setState(() {
                _drag = Offset(
                  (_drag.dx - d.delta.dx).clamp(-260.0, 40.0),
                  (_drag.dy - d.delta.dy).clamp(-420.0, 60.0),
                );
              });
            },
            child: AnimatedOpacity(
              opacity: _dimmed ? 0.45 : 1.0,
              duration: const Duration(milliseconds: 250),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 270, minWidth: 180),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xE6141928),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                      color: const Color(0xFFA78BFA).withValues(alpha: 0.5)),
                  boxShadow: const [
                    BoxShadow(
                        color: Colors.black54,
                        blurRadius: 16,
                        offset: Offset(0, 6)),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lyrics_rounded,
                        color: Color(0xFFA78BFA), size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: ValueListenableBuilder<String>(
                        valueListenable: widget.lineListenable,
                        builder: (_, line, __) => Text(
                          line.isNotEmpty ? line : 'Listening…',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded,
                          color: Colors.white54, size: 16),
                      tooltip: 'Hide floating lyrics',
                      onPressed: widget.onClose,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
