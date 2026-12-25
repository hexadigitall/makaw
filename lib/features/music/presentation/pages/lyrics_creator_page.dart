import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';
import '../../../../core/storage/lrc_storage_service.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../ai/data/services/ai_provider_registry.dart';
import '../../../ai/presentation/pages/ai_chat_page.dart';
import '../../../media/data/services/media_thumbnail_service.dart';
import '../../application/ai_lyrics_sanitizer.dart';
import '../../data/services/gemini_audio_lyrics_provider.dart';
import '../../data/services/music_player_service.dart';
import '../../domain/lyrics_transcription_provider.dart';

/// Interactive Lyrics Creator, AI Draft & Live Tap-to-Sync Studio (`ML3-AI`).
///
/// Allows listeners to draft lyrics and timestamps using audio-grounded AI
/// (either fresh vocal transcription or timestamp alignment against existing
/// text), write/paste lyrics, stamp lines live while listening, adjust timing
/// globally or per line, undo AI drafts in 1 tap, and save universal `.lrc`.
class LyricsCreatorPage extends StatefulWidget {
  final MusicPlayerService service;
  final SongInfo song;
  final List<LrcLine> initialLines;
  final String initialPlainText;
  final LyricsTranscriptionProvider? aiProvider;
  final bool skipCloudConsentPrompt;

  const LyricsCreatorPage({
    super.key,
    required this.service,
    required this.song,
    this.initialLines = const [],
    this.initialPlainText = '',
    this.aiProvider,
    this.skipCloudConsentPrompt = false,
  });

  @override
  State<LyricsCreatorPage> createState() => _LyricsCreatorPageState();
}

class _LyricsCreatorPageState extends State<LyricsCreatorPage> with SingleTickerProviderStateMixin {
  static const String _consentPrefKey = 'ml3_ai_cloud_audio_consent';

  late TabController _tabCtrl;
  final TextEditingController _editorCtrl = TextEditingController();
  final TextEditingController _liveLineCtrl = TextEditingController();
  final ScrollController _syncScrollCtrl = ScrollController();
  final Map<int, GlobalKey> _rowKeys = {};

  List<LrcLine?> _syncTimestamps = [];
  List<String> _lineTexts = [];
  int _cursorIdx = 0;
  bool _saving = false;

  // ML3-AI state
  bool _aiRunning = false;
  String _aiStatus = '';
  int _aiRequestSeq = 0;
  String? _preAiEditorText;
  List<String>? _preAiLineTexts;
  List<LrcLine?>? _preAiSyncTimestamps;
  String? _lastAiModel;

  MakawColors get _c => MakawColors.of(context);
  bool get _isPrivateTrack => FileExclusionFilter.isPrivateManagedPath(widget.song.filePath);

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialLines.isNotEmpty || widget.initialPlainText.trim().isNotEmpty ? 1 : 0,
    );
    widget.service.addListener(_onServiceTick);

    if (widget.initialLines.isNotEmpty) {
      _lineTexts = widget.initialLines.map((l) => l.text).toList();
      _syncTimestamps = List<LrcLine?>.from(widget.initialLines);
      _editorCtrl.text = LrcStorageService.formatLrc(
        title: widget.song.displayTitle,
        artist: widget.song.displayArtist,
        album: widget.song.displayAlbum,
        lines: widget.initialLines,
      );
    } else if (widget.initialPlainText.trim().isNotEmpty) {
      _editorCtrl.text = widget.initialPlainText.trim();
      _rebuildLinesFromEditor(notify: false);
    }
  }

  @override
  void dispose() {
    _aiRequestSeq++;
    widget.service.removeListener(_onServiceTick);
    _tabCtrl.dispose();
    _editorCtrl.dispose();
    _liveLineCtrl.dispose();
    _syncScrollCtrl.dispose();
    super.dispose();
  }

  void _onServiceTick() {
    if (mounted) setState(() {});
  }

  void _rebuildLinesFromEditor({bool notify = true}) {
    final raw = _editorCtrl.text.trim();
    if (raw.isEmpty) {
      void reset() {
        _lineTexts = [];
        _syncTimestamps = [];
        _cursorIdx = 0;
      }

      if (notify) {
        setState(reset);
      } else {
        reset();
      }
      return;
    }

    final lines = <String>[];
    final stamps = <LrcLine?>[];
    final tagRegex = RegExp(r'^\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\](.*)$');
    final metaRegex = RegExp(r'^\[(ti|ar|al|by|length|offset|re|ve):.*\]$', caseSensitive: false);

    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      final t = rawLine.trim();
      if (t.isEmpty || metaRegex.hasMatch(t)) continue;
      final m = tagRegex.firstMatch(t);
      if (m != null) {
        final min = int.tryParse(m.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(m.group(2) ?? '0') ?? 0;
        final msRaw = m.group(3) ?? '0';
        final ms = int.tryParse(msRaw.padRight(3, '0').substring(0, 3)) ?? 0;
        final body = (m.group(4) ?? '').trim();
        if (body.isNotEmpty) {
          lines.add(body);
          stamps.add(LrcLine(Duration(milliseconds: min * 60000 + sec * 1000 + ms), body));
        }
      } else {
        lines.add(t);
        stamps.add(null);
      }
    }

    void apply() {
      _lineTexts = lines;
      _syncTimestamps = stamps;
      _cursorIdx = _cursorIdx.clamp(0, lines.isEmpty ? 0 : lines.length - 1);
    }

    if (notify) {
      setState(apply);
    } else {
      apply();
    }
  }

  void _syncLinesBackToEditor() {
    final buf = StringBuffer();
    for (int i = 0; i < _lineTexts.length; i++) {
      final stamp = i < _syncTimestamps.length ? _syncTimestamps[i] : null;
      if (stamp != null) {
        final totalMs = stamp.time.inMilliseconds.clamp(0, 99999999);
        final mm = (totalMs ~/ 60000).toString().padLeft(2, '0');
        final ss = ((totalMs % 60000) ~/ 1000).toString().padLeft(2, '0');
        final xx = ((totalMs % 1000) ~/ 10).toString().padLeft(2, '0');
        buf.writeln('[$mm:$ss.$xx]${_lineTexts[i]}');
      } else {
        buf.writeln(_lineTexts[i]);
      }
    }
    _editorCtrl.text = buf.toString().trim();
  }

  Future<void> _triggerAiLyricsFlow({AiLyricsMode? forcedMode}) async {
    if (_aiRunning) return;
    if (_isPrivateTrack) {
      await _showPrivateBlockedDialog();
      return;
    }

    if (_tabCtrl.index == 0) {
      _rebuildLinesFromEditor();
    }

    final hasExistingLines = _lineTexts.isNotEmpty || _editorCtrl.text.trim().isNotEmpty;
    AiLyricsMode mode;
    if (forcedMode != null) {
      mode = forcedMode;
    } else if (hasExistingLines) {
      final chosen = await _showAiModeSheet();
      if (chosen == null || !mounted) return;
      mode = chosen;
    } else {
      mode = AiLyricsMode.transcribeAndSync;
    }

    if (!widget.skipCloudConsentPrompt) {
      final prefs = await SharedPreferences.getInstance();
      final consented = prefs.getBool(_consentPrefKey) ?? false;
      if (!consented) {
        if (!mounted) return;
        final accepted = await _showCloudConsentDialog();
        if (!accepted || !mounted) return;
        await prefs.setBool(_consentPrefKey, true);
      }
    }

    await _runAiLyrics(mode);
  }

  Future<void> _runAiLyrics(AiLyricsMode mode) async {
    if (!mounted) return;
    final seq = ++_aiRequestSeq;

    final existingText = mode == AiLyricsMode.alignExistingText
        ? (_lineTexts.isNotEmpty ? _lineTexts.join('\n') : _editorCtrl.text.trim())
        : null;

    setState(() {
      _preAiEditorText = _editorCtrl.text;
      _preAiLineTexts = List<String>.from(_lineTexts);
      _preAiSyncTimestamps = List<LrcLine?>.from(_syncTimestamps);
      _aiRunning = true;
      _aiStatus = 'Preparing audio track…';
    });

    final provider = widget.aiProvider ?? const GeminiAudioLyricsProvider();
    final trackDur = widget.service.duration > Duration.zero ? widget.service.duration : null;

    try {
      final result = await provider.generateLyrics(
        AiLyricsRequest(
          songPath: widget.song.filePath,
          title: widget.song.displayTitle,
          artist: widget.song.displayArtist,
          duration: trackDur,
          mode: mode,
          existingLyricsText: existingText,
        ),
        onStatus: (status) {
          if (!mounted || seq != _aiRequestSeq) return;
          setState(() => _aiStatus = status);
        },
      );

      if (!mounted || seq != _aiRequestSeq) return;
      setState(() {
        _aiRunning = false;
        _aiStatus = '';
        _lastAiModel = result.modelUsed;
        _lineTexts = result.lines.map((l) => l.text).toList();
        _syncTimestamps = List<LrcLine?>.from(result.lines);
        _cursorIdx = 0;
        _rowKeys.clear();
      });
      _syncLinesBackToEditor();
      _tabCtrl.animateTo(1);

      final note = result.warnings.isNotEmpty ? ' (${result.warnings.first})' : '';
      _toast('AI generated ${result.lines.length} synced lines via ${result.modelUsed}$note');
    } on AiLyricsException catch (e) {
      if (!mounted || seq != _aiRequestSeq) return;
      setState(() {
        _aiRunning = false;
        _aiStatus = '';
      });
      if (e.isPrivateBlocked) {
        await _showPrivateBlockedDialog();
      } else if (e.isAuthError) {
        await _showMissingKeyDialog(e.message, retryMode: mode);
      } else {
        _toast(e.message);
      }
    } catch (e) {
      if (!mounted || seq != _aiRequestSeq) return;
      setState(() {
        _aiRunning = false;
        _aiStatus = '';
      });
      _toast('AI lyrics draft failed: $e');
    }
  }

  void _cancelAiRequest() {
    _aiRequestSeq++;
    setState(() {
      _aiRunning = false;
      _aiStatus = '';
    });
    _toast('Cancelled AI lyrics draft');
  }

  void _undoAiDraft() {
    if (_preAiLineTexts == null || _preAiSyncTimestamps == null) return;
    setState(() {
      _lineTexts = List<String>.from(_preAiLineTexts!);
      _syncTimestamps = List<LrcLine?>.from(_preAiSyncTimestamps!);
      _editorCtrl.text = _preAiEditorText ?? '';
      _cursorIdx = _lineTexts.isEmpty ? 0 : _cursorIdx.clamp(0, _lineTexts.length - 1);
      _preAiEditorText = null;
      _preAiLineTexts = null;
      _preAiSyncTimestamps = null;
      _lastAiModel = null;
      _rowKeys.clear();
    });
    _toast('Restored pre-AI draft');
  }

  void _applyGlobalOffset(Duration delta) {
    final stampedIndices = <int>[];
    final stampedLines = <LrcLine>[];
    for (int i = 0; i < _syncTimestamps.length; i++) {
      final t = _syncTimestamps[i];
      if (t != null) {
        stampedIndices.add(i);
        stampedLines.add(t);
      }
    }
    if (stampedLines.isEmpty) {
      _toast('Stamp or generate timestamps first before shifting');
      return;
    }

    final maxDur = widget.service.duration > Duration.zero ? widget.service.duration : null;
    final shifted = AiLyricsSanitizer.shiftTimestamps(stampedLines, delta, maxDuration: maxDur);
    setState(() {
      for (int j = 0; j < stampedIndices.length; j++) {
        _syncTimestamps[stampedIndices[j]] = shifted[j];
      }
    });
    _syncLinesBackToEditor();

    final secs = (delta.inMilliseconds / 1000.0).toStringAsFixed(1);
    final sign = delta.isNegative ? '' : '+';
    _toast('Shifted ${stampedLines.length} lines by $sign${secs}s');
  }

  Future<void> _editSyncLineDialog(int index) async {
    if (index < 0 || index >= _lineTexts.length) return;
    final res = await showDialog<({String action, String text})>(
      context: context,
      builder: (_) => _SingleFieldDialog(
        colors: _c,
        title: 'Edit Line #${index + 1}',
        initialText: _lineTexts[index],
        hintText: 'Lyric text...',
        confirmLabel: 'Update',
        destructiveLabel: 'Delete line',
        maxLines: 3,
      ),
    );
    if (!mounted || res == null) return;
    if (res.action == 'delete') {
      setState(() {
        _lineTexts.removeAt(index);
        _syncTimestamps.removeAt(index);
        _cursorIdx = _lineTexts.isEmpty ? 0 : _cursorIdx.clamp(0, _lineTexts.length - 1);
        _rowKeys.clear();
      });
      _syncLinesBackToEditor();
      return;
    }
    final updatedText = res.text.trim();
    if (res.action == 'confirm' && updatedText.isNotEmpty) {
      setState(() {
        _lineTexts[index] = updatedText;
        final existing = _syncTimestamps[index];
        if (existing != null) {
          _syncTimestamps[index] = LrcLine(existing.time, updatedText);
        }
      });
      _syncLinesBackToEditor();
    }
  }

  Future<AiLyricsMode?> _showAiModeSheet() {
    return showModalBottomSheet<AiLyricsMode>(
      context: context,
      backgroundColor: _c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: _c.accentIndigo, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Choose AI Sync Mode',
                      style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: _c.surfaceHigh,
                leading: Icon(Icons.sync_rounded, color: _c.accentIndigo),
                title: Text('Align Timestamps to My Text', style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text(
                  'Keep your current wording and detect when each line starts in the audio.',
                  style: TextStyle(color: _c.textMuted, fontSize: 12),
                ),
                onTap: () => Navigator.of(ctx).pop(AiLyricsMode.alignExistingText),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                tileColor: _c.surfaceHigh,
                leading: Icon(Icons.graphic_eq_rounded, color: _c.accentTeal),
                title: Text('Transcribe Fresh from Audio', style: TextStyle(color: _c.textPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text(
                  'Listen to the track from scratch and draft lyrics + [mm:ss.xx] timestamps.',
                  style: TextStyle(color: _c.textMuted, fontSize: 12),
                ),
                onTap: () => Navigator.of(ctx).pop(AiLyricsMode.transcribeAndSync),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _showCloudConsentDialog() async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Row(
          children: [
            Icon(Icons.auto_awesome_rounded, color: _c.accentIndigo, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'AI Audio Processing',
                style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Makaw will send "${widget.song.displayTitle}" to your configured Gemini API model to draft synced lyrics, and delete any temporary cloud file immediately after.',
          style: TextStyle(color: _c.textSecondary, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: _c.textMuted)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: _c.accentIndigo, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
            label: const Text('Generate Lyrics'),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _showPrivateBlockedDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Row(
          children: [
            const Icon(Icons.lock_outline_rounded, color: Colors.amber, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Vault Track Protected',
                style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(
          'Tracks inside private or Incognito storage stay strictly on this device and are blocked from cloud AI upload. You can still write lyrics or stamp timestamps manually.',
          style: TextStyle(color: _c.textSecondary, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _c.accentIndigo, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _showMissingKeyDialog(String message, {required AiLyricsMode retryMode}) async {
    final openConfig = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.surface,
        title: Row(
          children: [
            Icon(Icons.key_rounded, color: _c.accentIndigo, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Gemini API Key Needed',
                style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(message, style: TextStyle(color: _c.textSecondary, fontSize: 13.5, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Close', style: TextStyle(color: _c.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _c.accentIndigo, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Set API Key'),
          ),
        ],
      ),
    );
    if (openConfig != true || !mounted) return;

    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final res = await showDialog<({String action, String text})>(
      context: context,
      builder: (_) => _SingleFieldDialog(
        colors: _c,
        title: 'Configure Gemini API Key',
        initialText: prefs.getString('gemini_api_key') ?? '',
        hintText: 'AIza...',
        confirmLabel: 'Save & Retry',
        obscureText: true,
      ),
    );
    final cleaned = AiChatPage.cleanApiKey(res?.text ?? '');
    if (res?.action == 'confirm' && cleaned.isNotEmpty && mounted) {
      await prefs.setString('gemini_api_key', cleaned);
      // Mirror into the secure-storage provider registry (shared with chat/transforms).
      try {
        await AiProviderRegistry(FlutterSecureAiProviderStore())
            .updateGeminiKey(cleaned, null);
      } catch (_) {}
      await _runAiLyrics(retryMode);
    }
  }

  void _stampCurrentLine() {
    if (_lineTexts.isEmpty) {
      _toast('Write or paste lyrics in Write tab first, or use AI Sync!');
      return;
    }
    final pos = widget.service.position;
    setState(() {
      _syncTimestamps[_cursorIdx] = LrcLine(pos, _lineTexts[_cursorIdx]);
      if (_cursorIdx + 1 < _lineTexts.length) {
        _cursorIdx++;
      }
    });
    _syncLinesBackToEditor();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCursor());
  }

  void _addAndStampLiveLine() {
    final txt = _liveLineCtrl.text.trim();
    if (txt.isEmpty) return;
    final pos = widget.service.position;
    setState(() {
      _lineTexts.add(txt);
      _syncTimestamps.add(LrcLine(pos, txt));
      _cursorIdx = _lineTexts.length - 1;
      _liveLineCtrl.clear();
    });
    _syncLinesBackToEditor();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCursor());
  }

  void _scrollToCursor() {
    final ctx = _rowKeys[_cursorIdx]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.35,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final txt = data?.text?.trim() ?? '';
    if (txt.isEmpty) {
      _toast('Clipboard is empty');
      return;
    }
    setState(() => _editorCtrl.text = txt);
    _rebuildLinesFromEditor();
    _toast('Lyrics pasted from clipboard');
  }

  Future<void> _importFromFile() async {
    try {
      final lyricsDir = await LrcStorageService.lyricsFolderPath();
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['lrc', 'txt'],
        initialDirectory: lyricsDir,
      );
      final path = res?.files.single.path;
      if (path == null) return;
      final raw = await File(path).readAsString();
      setState(() => _editorCtrl.text = raw);
      _rebuildLinesFromEditor();
      _toast('Loaded ${p.basename(path)}');
    } catch (e) {
      _toast('Import failed: $e');
    }
  }

  Future<void> _saveAndReturn() async {
    if (_tabCtrl.index == 0 || _lineTexts.isEmpty) _rebuildLinesFromEditor();
    if (_lineTexts.isEmpty) {
      _toast('Add at least one lyric line before saving');
      return;
    }
    setState(() => _saving = true);

    final stamped = <LrcLine>[];
    for (int i = 0; i < _lineTexts.length; i++) {
      final t = i < _syncTimestamps.length ? _syncTimestamps[i] : null;
      if (t != null) stamped.add(LrcLine(t.time, _lineTexts[i]));
    }
    final plain = _lineTexts.join('\n');

    final path = await LrcStorageService.saveLyricsForSong(
      songPath: widget.song.filePath,
      title: widget.song.displayTitle,
      artist: widget.song.displayArtist,
      album: widget.song.displayAlbum,
      syncedLines: stamped,
      plainText: stamped.isEmpty ? plain : '',
      writeSidecar: true,
    );

    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(
      ResolvedLyrics(
        syncedLines: stamped,
        plainText: stamped.isEmpty ? plain : '',
        sourceLabel: stamped.isNotEmpty
            ? (_lastAiModel != null ? 'Makaw AI Studio (.lrc)' : 'Makaw Studio (.lrc)')
            : 'Makaw Studio (Plain)',
        lrcFilePath: path,
      ),
    );
  }

  String _fmtMs(Duration d) {
    final total = d.inMilliseconds.clamp(0, 99999999);
    final mm = (total ~/ 60000).toString().padLeft(2, '0');
    final ss = ((total % 60000) ~/ 1000).toString().padLeft(2, '0');
    final cs = ((total % 1000) ~/ 10).toString().padLeft(2, '0');
    return '$mm:$ss.$cs';
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _c.bg,
      appBar: AppBar(
        backgroundColor: _c.surface,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.close_rounded, color: _c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Lyrics Creator Studio',
          style: TextStyle(color: _c.textPrimary, fontSize: 16, fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _saveAndReturn,
            icon: _saving
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: _c.accentIndigo))
                : const Icon(Icons.save_rounded, color: Color(0xFF10B981), size: 19),
            label: const Text('Save .lrc', style: TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold)),
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          indicatorColor: _c.accentIndigo,
          labelColor: _c.accentIndigo,
          unselectedLabelColor: _c.textMuted,
          onTap: (idx) {
            if (idx == 1) {
              _rebuildLinesFromEditor();
            } else {
              _syncLinesBackToEditor();
            }
          },
          tabs: const [
            Tab(icon: Icon(Icons.edit_document, size: 18), text: '1. Write / Paste Lyrics'),
            Tab(icon: Icon(Icons.timer_rounded, size: 18), text: '2. Live Tap-to-Sync'),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildAudioDeck(),
          if (_aiRunning) _buildAiProgressBanner(),
          Expanded(
            child: TabBarView(
              controller: _tabCtrl,
              children: [
                _buildWriteTab(),
                _buildSyncTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiProgressBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _c.accentIndigo.withValues(alpha: 0.14),
        border: Border(bottom: BorderSide(color: _c.accentIndigo.withValues(alpha: 0.35))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: _c.accentIndigo),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _aiStatus.isEmpty ? 'AI is syncing lyrics…' : _aiStatus,
              style: TextStyle(color: _c.textPrimary, fontSize: 12.5, fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: _cancelAiRequest,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              foregroundColor: Colors.redAccent,
            ),
            child: const Text('Cancel', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioDeck() {
    final s = widget.service;
    final durMs = s.duration.inMilliseconds.clamp(1, 1 << 30);
    final posMs = s.position.inMilliseconds.clamp(0, durMs);
    final speed = s.player.speed;
    final size = MediaQuery.of(context).size;
    final compactLandscape = size.width > size.height && size.height < 500;
    final speedLabel =
        '${speed.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '')}x';

    void cycleSpeed() {
      final next = speed == 1.0 ? 0.75 : (speed == 0.75 ? 0.85 : 1.0);
      s.player.setSpeed(next);
      setState(() {});
    }

    if (compactLandscape) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: _c.surfaceAlt,
          border: Border(bottom: BorderSide(color: _c.border)),
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: () => s.togglePlayPause(),
              child: Container(
                width: 34,
                height: 34,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
                ),
                child: Icon(
                  s.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
            IconButton(
              icon: Icon(Icons.replay_5_rounded, color: _c.textSecondary, size: 18),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Back 3s',
              onPressed: () => s.seek(Duration(milliseconds: (posMs - 3000).clamp(0, durMs))),
            ),
            IconButton(
              icon: Icon(Icons.forward_5_rounded, color: _c.textSecondary, size: 18),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Forward 3s',
              onPressed: () => s.seek(Duration(milliseconds: (posMs + 3000).clamp(0, durMs))),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                  activeTrackColor: _c.accentIndigo,
                  inactiveTrackColor: _c.border,
                  thumbColor: _c.accentIndigo,
                ),
                child: Slider(
                  value: posMs / durMs,
                  onChanged: (v) => s.seek(Duration(milliseconds: (v * durMs).round())),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: _c.accentIndigo.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: _c.accentIndigo.withValues(alpha: 0.4)),
              ),
              child: Text(
                _fmtMs(s.position),
                style: TextStyle(
                  color: _c.accentIndigo,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(width: 6),
            ActionChip(
              backgroundColor: _c.surface,
              side: BorderSide(color: _c.border),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              label: Text(speedLabel, style: TextStyle(color: _c.accentIndigo, fontSize: 11, fontWeight: FontWeight.bold)),
              onPressed: cycleSpeed,
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: _c.surfaceAlt,
        border: Border(bottom: BorderSide(color: _c.border)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              MediaArtworkWidget(
                filePath: widget.song.filePath,
                isVideo: false,
                width: 40,
                height: 40,
                borderRadius: BorderRadius.circular(8),
                fallbackColor: _c.surfaceHigh,
                iconColor: _c.accentIndigo,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.song.displayTitle,
                      style: TextStyle(color: _c.textPrimary, fontSize: 13.5, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      widget.song.displayArtist,
                      style: TextStyle(color: _c.textMuted, fontSize: 11.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _c.accentIndigo.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _c.accentIndigo.withValues(alpha: 0.4)),
                ),
                child: Text(
                  _fmtMs(s.position),
                  style: TextStyle(
                    color: _c.accentIndigo,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              activeTrackColor: _c.accentIndigo,
              inactiveTrackColor: _c.border,
              thumbColor: _c.accentIndigo,
            ),
            child: Slider(
              value: posMs / durMs,
              onChanged: (v) => s.seek(Duration(milliseconds: (v * durMs).round())),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                icon: Icon(Icons.replay_5_rounded, color: _c.textSecondary, size: 22),
                tooltip: 'Back 3s',
                onPressed: () => s.seek(Duration(milliseconds: (posMs - 3000).clamp(0, durMs))),
              ),
              GestureDetector(
                onTap: () => s.togglePlayPause(),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
                  ),
                  child: Icon(s.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 26),
                ),
              ),
              IconButton(
                icon: Icon(Icons.forward_5_rounded, color: _c.textSecondary, size: 22),
                tooltip: 'Forward 3s',
                onPressed: () => s.seek(Duration(milliseconds: (posMs + 3000).clamp(0, durMs))),
              ),
              ActionChip(
                backgroundColor: _c.surface,
                side: BorderSide(color: _c.border),
                label: Text(
                  speedLabel,
                  style: TextStyle(color: _c.accentIndigo, fontSize: 11, fontWeight: FontWeight.bold),
                ),
                onPressed: cycleSpeed,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWriteTab() {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _chipAction(
                  Icons.auto_awesome_rounded,
                  'AI Sync',
                  _aiRunning ? null : () => _triggerAiLyricsFlow(),
                  accented: true,
                ),
                const SizedBox(width: 8),
                if (_preAiLineTexts != null) ...[
                  _chipAction(Icons.undo_rounded, 'Undo AI Draft', _undoAiDraft),
                  const SizedBox(width: 8),
                ],
                _chipAction(Icons.content_paste_rounded, 'Paste', _pasteFromClipboard),
                const SizedBox(width: 8),
                _chipAction(Icons.copy_rounded, 'Copy', () {
                  Clipboard.setData(ClipboardData(text: _editorCtrl.text));
                  _toast('Copied lyrics text');
                }),
                const SizedBox(width: 8),
                _chipAction(Icons.folder_open_rounded, 'Import File', _importFromFile),
                const SizedBox(width: 8),
                _chipAction(Icons.timer_off_outlined, 'Strip Timers', () {
                  final cleaned = _editorCtrl.text
                      .replaceAll(RegExp(r'\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]'), '')
                      .replaceAll(
                        RegExp(r'^\[(ti|ar|al|by|length|offset|re|ve):.*\]\r?\n?', multiLine: true, caseSensitive: false),
                        '',
                      )
                      .trim();
                  setState(() => _editorCtrl.text = cleaned);
                  _rebuildLinesFromEditor();
                }),
                const SizedBox(width: 8),
                _chipAction(Icons.arrow_forward_rounded, 'Go to Sync ->', () {
                  _rebuildLinesFromEditor();
                  _tabCtrl.animateTo(1);
                }),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _editorCtrl,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(color: _c.textPrimary, fontSize: 14, height: 1.55),
              decoration: InputDecoration(
                hintText:
                    'Tap "AI Sync" to generate lyrics + timestamps from the audio, or type/paste lyrics here...\n\nExample:\nFirst verse line\nSecond verse line\n\nThen switch to "2. Live Tap-to-Sync" to stamp or fine-tune timestamps!',
                hintStyle: TextStyle(color: _c.textSubtle, fontSize: 13),
                filled: true,
                fillColor: _c.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: _c.border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: _c.border)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipAction(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    bool accented = false,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 15, color: accented ? Colors.white : _c.accentIndigo),
      label: Text(
        label,
        style: TextStyle(
          color: accented ? Colors.white : _c.textPrimary,
          fontSize: 12,
          fontWeight: accented ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: accented ? _c.accentIndigo : _c.surface,
        side: BorderSide(color: accented ? _c.accentIndigo : _c.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _offsetChip(String label, Duration delta) {
    return ActionChip(
      backgroundColor: _c.surface,
      side: BorderSide(color: _c.border),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      label: Text(label, style: TextStyle(color: _c.textPrimary, fontSize: 11, fontWeight: FontWeight.w600)),
      onPressed: () => _applyGlobalOffset(delta),
    );
  }

  Widget _buildSyncToolbar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: _c.surfaceAlt,
        border: Border(bottom: BorderSide(color: _c.border)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _chipAction(
            Icons.auto_awesome_rounded,
            'AI Draft',
            _aiRunning ? null : () => _triggerAiLyricsFlow(),
            accented: true,
          ),
          _offsetChip('-0.5s', const Duration(milliseconds: -500)),
          _offsetChip('-0.2s', const Duration(milliseconds: -200)),
          _offsetChip('+0.2s', const Duration(milliseconds: 200)),
          _offsetChip('+0.5s', const Duration(milliseconds: 500)),
          if (_preAiLineTexts != null) _chipAction(Icons.undo_rounded, 'Undo AI Draft', _undoAiDraft),
        ],
      ),
    );
  }

  Widget _buildSyncTab() {
    final curStamp = _fmtMs(widget.service.position);
    return Column(
      children: [
        if (_lineTexts.isNotEmpty) _buildSyncToolbar(),
        Expanded(
          child: _lineTexts.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lyrics_outlined, color: _c.textSubtle, size: 48),
                        const SizedBox(height: 12),
                        Text(
                          'Let AI draft lyrics & timestamps from the song, type lines live below, or paste lyrics in Tab 1.',
                          style: TextStyle(color: _c.textMuted, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _c.accentIndigo,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _aiRunning
                              ? null
                              : () => _triggerAiLyricsFlow(forcedMode: AiLyricsMode.transcribeAndSync),
                          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                          label: const Text(
                            'AI Draft Lyrics & Timestamps',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _syncScrollCtrl,
                  padding: const EdgeInsets.all(12),
                  itemCount: _lineTexts.length,
                  itemBuilder: (_, i) {
                    final key = _rowKeys.putIfAbsent(i, () => GlobalKey());
                    final stamp = i < _syncTimestamps.length ? _syncTimestamps[i] : null;
                    final isCursor = i == _cursorIdx;
                    final nextStamp = (i + 1 < _syncTimestamps.length) ? _syncTimestamps[i + 1] : null;
                    final isCurrentPlaying = stamp != null &&
                        stamp.time <= widget.service.position &&
                        (nextStamp == null || nextStamp.time > widget.service.position);

                    return GestureDetector(
                      key: key,
                      onTap: () => setState(() => _cursorIdx = i),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: isCursor ? _c.surfaceHigh : _c.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCursor
                                ? _c.accentIndigo
                                : (isCurrentPlaying ? const Color(0xFF10B981) : _c.border),
                            width: isCursor ? 1.5 : 0.8,
                          ),
                        ),
                        child: Row(
                          children: [
                            InkWell(
                              onTap: stamp != null ? () => widget.service.seek(stamp.time) : null,
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                width: 66,
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                                decoration: BoxDecoration(
                                  color: stamp != null
                                      ? _c.accentIndigo.withValues(alpha: 0.16)
                                      : _c.surfaceHigh,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  stamp != null ? _fmtMs(stamp.time) : '--:--.--',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: stamp != null ? _c.accentIndigo : _c.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _lineTexts[i],
                                style: TextStyle(
                                  color: isCursor ? _c.textPrimary : _c.textSecondary,
                                  fontSize: 13.5,
                                  fontWeight: isCursor ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                            if (stamp != null) ...[
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                icon: Icon(Icons.remove, color: _c.textMuted, size: 15),
                                tooltip: '-0.2s',
                                onPressed: () {
                                  setState(() {
                                    final nextMs = (stamp.time.inMilliseconds - 200).clamp(0, 99999999);
                                    _syncTimestamps[i] = LrcLine(Duration(milliseconds: nextMs), _lineTexts[i]);
                                  });
                                  _syncLinesBackToEditor();
                                },
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                icon: Icon(Icons.add, color: _c.textMuted, size: 15),
                                tooltip: '+0.2s',
                                onPressed: () {
                                  setState(() {
                                    final nextMs = stamp.time.inMilliseconds + 200;
                                    _syncTimestamps[i] = LrcLine(Duration(milliseconds: nextMs), _lineTexts[i]);
                                  });
                                  _syncLinesBackToEditor();
                                },
                              ),
                            ],
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                              icon: Icon(Icons.edit_outlined, color: _c.textMuted, size: 15),
                              tooltip: 'Edit line',
                              onPressed: () => _editSyncLineDialog(i),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        // Live Type & Stamp input row + Master Stamp Button
        Container(
          padding: EdgeInsets.fromLTRB(12, 8, 12, MediaQuery.of(context).padding.bottom + 10),
          decoration: BoxDecoration(
            color: _c.surface,
            border: Border(top: BorderSide(color: _c.border)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _liveLineCtrl,
                      style: TextStyle(color: _c.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Type next line live while playing...',
                        hintStyle: TextStyle(color: _c.textSubtle, fontSize: 12),
                        filled: true,
                        fillColor: _c.bg,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _c.border)),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: _c.border)),
                      ),
                      onSubmitted: (_) => _addAndStampLiveLine(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _c.accentTeal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _addAndStampLiveLine,
                    child: const Text('Add & Stamp', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_lineTexts.isNotEmpty)
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)]),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: _stampCurrentLine,
                      icon: const Icon(Icons.timer_rounded, color: Colors.white, size: 20),
                      label: Text(
                        'STAMP LINE #${_cursorIdx + 1} & NEXT  ($curStamp)',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Dialog owning its own [TextEditingController] so disposal happens strictly
/// after the pop transition finishes.
class _SingleFieldDialog extends StatefulWidget {
  final MakawColors colors;
  final String title;
  final String initialText;
  final String hintText;
  final String confirmLabel;
  final String? destructiveLabel;
  final int maxLines;
  final bool obscureText;

  const _SingleFieldDialog({
    required this.colors,
    required this.title,
    required this.initialText,
    required this.hintText,
    required this.confirmLabel,
    this.destructiveLabel,
    this.maxLines = 1,
    this.obscureText = false,
  });

  @override
  State<_SingleFieldDialog> createState() => _SingleFieldDialogState();
}

class _SingleFieldDialogState extends State<_SingleFieldDialog> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text(widget.title, style: TextStyle(color: c.textPrimary, fontSize: 16)),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        obscureText: widget.obscureText,
        maxLines: widget.maxLines,
        minLines: 1,
        style: TextStyle(color: c.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: widget.hintText,
          hintStyle: TextStyle(color: c.textSubtle),
          filled: true,
          fillColor: c.surfaceHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: c.border)),
        ),
      ),
      actions: [
        if (widget.destructiveLabel != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop((action: 'delete', text: '')),
            child: Text(widget.destructiveLabel!, style: const TextStyle(color: Colors.redAccent)),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text('Cancel', style: TextStyle(color: c.textMuted)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: c.accentIndigo, foregroundColor: Colors.white),
          onPressed: () => Navigator.of(context).pop((action: 'confirm', text: _ctrl.text)),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
