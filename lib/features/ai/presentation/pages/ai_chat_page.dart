import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/session_paths.dart';
import '../../../../core/ui/makaw_sheet.dart';
import '../../../../core/ui/makaw_folder_picker.dart';
import '../../../documents/data/services/document_creation_service.dart';
import '../../../documents/data/services/office_document_writers.dart';
import '../../../documents/domain/document_creation_policy.dart';
import '../../../documents/presentation/pages/docs_pro_editor_page.dart';
import '../../../documents/presentation/pages/jot_note_editor_page.dart';
import '../../../documents/presentation/pages/slides_editor_page.dart';
import '../../../viewer/presentation/pages/sheet_editor_page.dart';
import '../../data/services/ai_chat_service.dart';
import '../../data/services/ai_content_relevance.dart';
import '../../data/services/ai_pdf_exporter.dart';
import '../../data/services/ai_provider_registry.dart';
import '../widgets/ai_markdown_view.dart';

// ── Models ───────────────────────────────────────────────────────────────────

enum AiAttachmentType { file, repo, link, image }

class AiAttachment {
  final String id;
  final String name;
  final AiAttachmentType type;
  final String? path;
  final String? textContent;
  final Uint8List? bytes;
  final String? mimeType;
  final int sizeInBytes;

  const AiAttachment({
    required this.id,
    required this.name,
    required this.type,
    this.path,
    this.textContent,
    this.bytes,
    this.mimeType,
    required this.sizeInBytes,
  });

  String get formattedSize {
    if (sizeInBytes <= 0) return '';
    if (sizeInBytes < 1024) return '$sizeInBytes B';
    if (sizeInBytes < 1024 * 1024) return '${(sizeInBytes / 1024).toStringAsFixed(1)} KB';
    return '${(sizeInBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type.name,
    'path': path,
    'textContent': textContent,
    'mimeType': mimeType,
    'sizeInBytes': sizeInBytes,
  };

  factory AiAttachment.fromJson(Map<String, dynamic> json) => AiAttachment(
    id: json['id'] as String? ?? UniqueKey().toString(),
    name: json['name'] as String? ?? 'attachment',
    type: AiAttachmentType.values.firstWhere(
      (e) => e.name == json['type'],
      orElse: () => AiAttachmentType.file,
    ),
    path: json['path'] as String?,
    textContent: json['textContent'] as String?,
    mimeType: json['mimeType'] as String?,
    sizeInBytes: (json['sizeInBytes'] as num?)?.toInt() ?? 0,
  );
}

class AiChatMessage {
  final String id;
  final String role; // 'user' or 'model'
  String text;
  final DateTime timestamp;
  final List<AiAttachment> attachments;
  bool isError;

  AiChatMessage({
    required this.id,
    required this.role,
    required this.text,
    DateTime? timestamp,
    this.attachments = const [],
    this.isError = false,
  }) : timestamp = timestamp ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role,
    'text': text,
    'timestamp': timestamp.toIso8601String(),
    'attachments': attachments.map((a) => a.toJson()).toList(),
    'isError': isError,
  };

  factory AiChatMessage.fromJson(Map<String, dynamic> json) => AiChatMessage(
    id: json['id'] as String? ?? UniqueKey().toString(),
    role: json['role'] as String? ?? 'user',
    text: json['text'] as String? ?? '',
    timestamp: json['timestamp'] != null
        ? DateTime.tryParse(json['timestamp'] as String) ?? DateTime.now()
        : DateTime.now(),
    attachments: (json['attachments'] as List?)
            ?.map((a) => AiAttachment.fromJson(Map<String, dynamic>.from(a as Map)))
            .toList() ??
        const [],
    isError: json['isError'] as bool? ?? false,
  );
}

class AiChatSession {
  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  final List<AiChatMessage> messages;

  AiChatSession({
    required this.id,
    required this.title,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<AiChatMessage>? messages,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        messages = messages ?? [];

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'messages': messages.map((m) => m.toJson()).toList(),
  };

  factory AiChatSession.fromJson(Map<String, dynamic> json) => AiChatSession(
    id: json['id'] as String? ?? UniqueKey().toString(),
    title: json['title'] as String? ?? 'New Chat',
    createdAt: json['createdAt'] != null
        ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
        : DateTime.now(),
    updatedAt: json['updatedAt'] != null
        ? DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now()
        : DateTime.now(),
    messages: (json['messages'] as List?)
            ?.map((m) => AiChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
            .toList() ??
        [],
  );
}

// ── Screen Widget ────────────────────────────────────────────────────────────

class AiChatPage extends StatefulWidget {
  final String apiKey;
  final String? initialModel;
  final Future<String?> Function()? onOpenSettings;
  final void Function(String filePath)? onOpenFile;

  /// Optional page context (opened from Browser AI mode).
  final String? pageTitle;
  final String? pageUrl;

  /// Page text extracted from the live tab. When present, it is sent to the
  /// model instead of re-fetching the URL over the network (which fails for
  /// authenticated and JavaScript-rendered pages).
  final String? pageContext;

  /// Start every entry with a clean conversation while keeping previous chats
  /// in history. Set to `false` to reopen the most recent session instead.
  final bool startFreshChat;

  const AiChatPage({
    super.key,
    required this.apiKey,
    this.initialModel,
    this.onOpenSettings,
    this.onOpenFile,
    this.pageTitle,
    this.pageUrl,
    this.pageContext,
    this.startFreshChat = true,
  });

  static String cleanApiKey(String raw) {
    var key = raw.trim();
    if (key.startsWith('export ')) {
      key = key.substring(7).trim();
    }
    if (key.contains('=')) {
      key = key.split('=').last.trim();
    }
    if ((key.startsWith('"') && key.endsWith('"')) ||
        (key.startsWith("'") && key.endsWith("'"))) {
      key = key.substring(1, key.length - 1).trim();
    }
    return key;
  }

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  static const _accent = Color(0xFF14B8A6);
  static const _kStorageKey = 'makaw_ai_chat_sessions_v2';

  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  String _key = '';
  GenerativeModel? _model;
  ChatSession? _chat;
  http.Client? _httpClient;
  bool _loading = false;
  int _genToken = 0;
  bool _lastFailed = false;
  String _lastQuestion = '';
  bool _stickToBottom = true;
  bool _showJumpToLatest = false;
  bool _scrollScheduled = false;
  bool _autoScrolling = false;

  String _activeModel = 'gemini-3.8-flash';
  String _servedBy = '';
  String _drawerQuery = '';
  AiAssistantMode _aiMode = AiAssistantMode.auto;
  static const List<String> _candidateModels = [
    'gemini-3.8-flash',
    'gemini-3.5-flash',
    'gemini-3.5-flash-lite',
    'gemini-3.0-flash',
    'gemini-2.5-flash',
  ];

  // Sessions and History
  List<AiChatSession> _sessions = [];
  String _currentSessionId = '';

  // Pending attachments for the next query
  final List<AiAttachment> _pendingAttachments = [];

  // TTS Read aloud
  FlutterTts? _tts;
  String? _currentlySpeakingMessageId;

  AiChatSession get _currentSession {
    final idx = _sessions.indexWhere((s) => s.id == _currentSessionId);
    if (idx != -1) return _sessions[idx];
    if (_sessions.isNotEmpty) return _sessions.first;
    final fresh = AiChatSession(id: DateTime.now().millisecondsSinceEpoch.toString(), title: 'New Chat');
    _sessions.add(fresh);
    _currentSessionId = fresh.id;
    return fresh;
  }

  @override
  void initState() {
    super.initState();
    _key = AiChatPage.cleanApiKey(widget.apiKey);
    if (widget.initialModel != null && widget.initialModel!.trim().isNotEmpty) {
      _activeModel = widget.initialModel!.trim();
    }
    _scrollCtrl.addListener(_onScrollChanged);
    _initTts();
    SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getString('makaw_ai_mode');
      if (saved != null && mounted) {
        setState(() => _aiMode = AiAssistantModeX.fromTag(saved));
      }
    });
    _loadSessions().then((_) {
      _ensureSession();
      _scrollToEnd(force: true);
    });
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients || _autoScrolling) return;
    final pos = _scrollCtrl.position;
    final nearBottom = pos.maxScrollExtent - pos.pixels <= 72;
    if (nearBottom == _stickToBottom) return;
    _stickToBottom = nearBottom;
    if (!nearBottom) {
      if (!_showJumpToLatest && _currentSession.messages.isNotEmpty) {
        setState(() => _showJumpToLatest = true);
      }
    } else if (_showJumpToLatest) {
      setState(() => _showJumpToLatest = false);
    }
  }

  Future<void> _initTts() async {
    try {
      _tts = FlutterTts();
      await _tts?.setLanguage('en-US');
      await _tts?.setSpeechRate(0.5);
      await _tts?.setVolume(1.0);
      await _tts?.setPitch(1.0);
      _tts?.setCompletionHandler(() {
        if (mounted) setState(() => _currentlySpeakingMessageId = null);
      });
      _tts?.setErrorHandler((_) {
        if (mounted) setState(() => _currentlySpeakingMessageId = null);
      });
    } catch (_) {}
  }

  @override
  void didUpdateWidget(AiChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final cleaned = AiChatPage.cleanApiKey(widget.apiKey);
    final newModel = widget.initialModel?.trim();
    bool shouldReset = false;
    if (cleaned != _key) {
      _key = cleaned;
      shouldReset = true;
    }
    if (newModel != null && newModel.isNotEmpty && newModel != _activeModel) {
      _activeModel = newModel;
      shouldReset = true;
    }
    if (shouldReset) {
      _model = null;
      _chat = null;
      _ensureSession();
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScrollChanged);
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _httpClient?.close();
    _tts?.stop();
    super.dispose();
  }

  // ── Session persistence ────────────────────────────────────────────────────

  Future<void> _loadSessions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List;
        _sessions = decoded
            .map((s) => AiChatSession.fromJson(Map<String, dynamic>.from(s as Map)))
            .toList();
      }
    } catch (_) {}

    _sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (widget.startFreshChat) {
      // Each entry starts a clean conversation; empty drafts from earlier
      // entries are discarded so history does not fill with blank chats.
      _sessions.removeWhere(
        (s) => s.messages.isEmpty && s.title == 'New Chat',
      );
      final fresh = AiChatSession(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: 'New Chat',
      );
      _sessions.insert(0, fresh);
      _currentSessionId = fresh.id;
    } else if (_sessions.isEmpty) {
      final initial = AiChatSession(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: 'New Chat',
      );
      _sessions.add(initial);
      _currentSessionId = initial.id;
    } else {
      _currentSessionId = _sessions.first.id;
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveSessions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonEncode(_sessions.map((s) => s.toJson()).toList());
      await prefs.setString(_kStorageKey, raw);
    } catch (_) {}
  }

  void _createNewChat() {
    final fresh = AiChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'New Chat',
    );
    setState(() {
      _sessions.insert(0, fresh);
      _currentSessionId = fresh.id;
      _pendingAttachments.clear();
      _chat = null;
    });
    _saveSessions();
    _ensureSession();
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop(); // close drawer
    }
    _scrollToEnd(force: true);
  }

  void _switchChat(String sessionId) {
    if (_currentSessionId == sessionId) {
      if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {
      _currentSessionId = sessionId;
      _pendingAttachments.clear();
      _chat = null;
    });
    _ensureSession();
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
    _scrollToEnd(force: true);
  }

  Future<void> _deleteChat(String sessionId) async {
    setState(() {
      _sessions.removeWhere((s) => s.id == sessionId);
      if (_sessions.isEmpty) {
        final fresh = AiChatSession(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          title: 'New Chat',
        );
        _sessions.add(fresh);
        _currentSessionId = fresh.id;
      } else if (_currentSessionId == sessionId) {
        _currentSessionId = _sessions.first.id;
      }
      _chat = null;
    });
    await _saveSessions();
    _ensureSession();
  }

  Future<void> _renameChat(AiChatSession session) async {
    final ctrl = TextEditingController(text: session.title);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        title: const Text('Rename Chat'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Enter chat title',
            filled: true,
            fillColor: Theme.of(ctx).cardColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _accent),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newTitle != null && newTitle.isNotEmpty) {
      setState(() {
        session.title = newTitle;
        session.updatedAt = DateTime.now();
      });
      await _saveSessions();
    }
  }

  // ── Gemini session ─────────────────────────────────────────────────────────

  bool _ensureSession({String? model, bool resetHttpClient = false}) {
    if (_key.isEmpty) return false;
    final m = model ?? _activeModel;
    _activeModel = m;
    try {
      if (resetHttpClient || _httpClient == null) {
        _httpClient?.close();
        _httpClient = http.Client();
      }
      _model = GenerativeModel(
        model: m,
        apiKey: _key,
        httpClient: _httpClient,
      );
      // Window recent conversation turns to keep prompt payload fast and compact
      final validMsgs = _currentSession.messages
          .where((msg) => msg.text.isNotEmpty && !msg.isError)
          .toList();
      final windowed = validMsgs.length > 16
          ? validMsgs.sublist(validMsgs.length - 16)
          : validMsgs;
      final history = <Content>[];
      for (final msg in windowed) {
        if (msg.role == 'user') {
          history.add(Content.text(msg.text));
        } else {
          history.add(Content.model([TextPart(msg.text)]));
        }
      }
      _chat = _model!.startChat(history: history.isNotEmpty ? history : null);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _scrollToEnd({bool force = false}) {
    if (force) {
      _stickToBottom = true;
      _showJumpToLatest = false;
    }
    if (!_stickToBottom) {
      if (!_showJumpToLatest && mounted) {
        setState(() => _showJumpToLatest = true);
      }
      return;
    }
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scrollCtrl.hasClients) return;
      if (!_stickToBottom) return;
      final target = _scrollCtrl.position.maxScrollExtent;
      if ((target - _scrollCtrl.position.pixels).abs() < 16) return;
      _scrollCtrl.jumpTo(target);
    });
  }

  void _jumpToLatest() {
    _stickToBottom = true;
    if (_showJumpToLatest) {
      setState(() => _showJumpToLatest = false);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final target = _scrollCtrl.position.maxScrollExtent;
      _autoScrolling = true;
      try {
        await _scrollCtrl.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      } finally {
        _autoScrolling = false;
      }
    });
  }

  String _formatErrorMessage(Object error) {
    final s = error.toString().toLowerCase();
    if (s.contains('handshake') ||
        s.contains('connection terminated') ||
        s.contains('socketexception')) {
      return 'Network connection error (TLS handshake terminated).\n\n'
          'The mobile network interrupted the secure connection to Gemini. '
          'Please check your data/Wi-Fi and tap Retry.';
    }
    if (s.contains('api_key_invalid') ||
        (s.contains('400') && s.contains('key')) ||
        s.contains('api key not valid')) {
      return 'Invalid Gemini API key.\n\n'
          'Please tap the Settings icon (⚙) at the top right to verify and update your key.';
    }
    if (s.contains('resource_exhausted') || s.contains('429')) {
      return 'Gemini API quota or rate limit exceeded.\n\n'
          'Please wait a moment before trying again, or check your Google AI Studio plan.';
    }
    if (s.contains('not found') || s.contains('404')) {
      return 'Gemini model "$_activeModel" was not found or is deprecated.\n\n'
          'Please tap the Settings icon (⚙) to switch to gemini-3.8-flash.';
    }
    return 'Error: $error\n\nPlease check your network connection and API key.';
  }

  // ── Attachments Handling ───────────────────────────────────────────────────

  Future<void> _showAttachmentMenu() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 8, bottom: 12),
                child: Text(
                  'Add Context to AI Query',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: _accent.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: const Icon(Icons.description_outlined, color: _accent, size: 22),
                ),
                title: const Text('Attach File / Document'),
                subtitle: const Text('Code, text, markdown, json, pdf, etc.'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickFile();
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.blueAccent.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: const Icon(Icons.folder_open_outlined, color: Colors.blueAccent, size: 22),
                ),
                title: const Text('Attach Code Repo / Workspace Folder'),
                subtitle: const Text('Summarize directory structure and files'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickDirectory();
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.purpleAccent.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: const Icon(Icons.image_outlined, color: Colors.purpleAccent, size: 22),
                ),
                title: const Text('Attach Image'),
                subtitle: const Text('Ask Gemini to analyze screenshots or diagrams'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pickImage();
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.amberAccent.withValues(alpha: 0.15), shape: BoxShape.circle),
                  child: const Icon(Icons.link_rounded, color: Colors.amberAccent, size: 22),
                ),
                title: const Text('Attach Web Link / URL'),
                subtitle: const Text('Reference a web page or article'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _showAddLinkDialog();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: true,
      );
      if (res != null && res.files.isNotEmpty) {
        final f = res.files.first;
        Uint8List? bytes = f.bytes;
        if (bytes == null && f.path != null) {
          final file = File(f.path!);
          if (await file.exists()) {
            bytes = await file.readAsBytes();
          }
        }
        final ext = p.extension(f.name).toLowerCase();
        String? content;
        String? mime;
        Uint8List? binaryPayload;

        if (ext == '.pdf') {
          mime = 'application/pdf';
          binaryPayload = bytes;
        } else if (['.png', '.jpg', '.jpeg', '.webp'].contains(ext)) {
          mime = ext == '.png' ? 'image/png' : (ext == '.webp' ? 'image/webp' : 'image/jpeg');
          binaryPayload = bytes;
        } else if (bytes != null) {
          try {
            final decoded = utf8.decode(bytes);
            content = decoded.length > 60000
                ? '${decoded.substring(0, 60000)}\n... [truncated after 60KB]'
                : decoded;
          } catch (_) {
            content = 'Binary file (${f.name}, ${bytes.length} bytes)';
          }
        }
        setState(() {
          _pendingAttachments.add(AiAttachment(
            id: UniqueKey().toString(),
            name: f.name,
            type: (ext != '.pdf' && mime != null && mime.startsWith('image/'))
                ? AiAttachmentType.image
                : AiAttachmentType.file,
            path: f.path,
            textContent: content,
            bytes: binaryPayload,
            mimeType: mime,
            sizeInBytes: f.size,
          ));
        });
      }
    } catch (e) {
      _showToast('Failed to attach file: $e');
    }
  }

  Future<void> _pickDirectory() async {
    try {
      final dirPath = await MakawFolderPicker.pickDirectory(
        context,
        title: 'Attach Folder to AI Chat',
      );
      if (dirPath != null && dirPath.isNotEmpty) {
        final dir = Directory(dirPath);
        if (await dir.exists()) {
          final buffer = StringBuffer();
          buffer.writeln('Repository/Directory: ${p.basename(dirPath)}');
          buffer.writeln('Path: $dirPath\n');
          buffer.writeln('Contents summary:');
          final sampleFiles = <File>[];
          int count = 0;
          await for (final entity in dir.list(recursive: true, followLinks: false)) {
            final ep = entity.path;
            if (ep.contains('.git') ||
                ep.contains('.dart_tool') ||
                ep.contains('${Platform.pathSeparator}build') ||
                ep.contains('node_modules')) {
              continue;
            }
            final rel = p.relative(ep, from: dirPath);
            if (count < 120) {
              buffer.writeln('- $rel');
            }
            count++;
            if (entity is File && sampleFiles.length < 10) {
              final lower = rel.toLowerCase();
              if (lower.endsWith('readme.md') ||
                  lower.endsWith('pubspec.yaml') ||
                  lower.endsWith('package.json') ||
                  lower.endsWith('.dart') ||
                  lower.endsWith('.py') ||
                  lower.endsWith('.ts') ||
                  lower.endsWith('.js')) {
                sampleFiles.add(entity);
              }
            }
          }
          if (count > 120) {
            buffer.writeln('... (+${count - 120} more items)');
          }

          int inlinedBytes = 0;
          for (final sf in sampleFiles) {
            if (inlinedBytes >= 24000) break;
            try {
              final len = await sf.length();
              if (len > 12000) continue;
              final txt = await sf.readAsString();
              final rel = p.relative(sf.path, from: dirPath);
              buffer.writeln('\n--- $rel ---\n$txt');
              inlinedBytes += txt.length;
            } catch (_) {}
          }

          setState(() {
            _pendingAttachments.add(AiAttachment(
              id: UniqueKey().toString(),
              name: p.basename(dirPath),
              type: AiAttachmentType.repo,
              path: dirPath,
              textContent: buffer.toString(),
              sizeInBytes: buffer.length,
            ));
          });
        }
      }
    } catch (e) {
      _showToast('Failed to attach directory: $e');
    }
  }

  Future<void> _pickImage() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (res != null && res.files.isNotEmpty) {
        final f = res.files.first;
        Uint8List? bytes = f.bytes;
        if (bytes == null && f.path != null) {
          bytes = await File(f.path!).readAsBytes();
        }
        final ext = p.extension(f.name).toLowerCase();
        final mime = ext == '.png' ? 'image/png' : 'image/jpeg';
        setState(() {
          _pendingAttachments.add(AiAttachment(
            id: UniqueKey().toString(),
            name: f.name,
            type: AiAttachmentType.image,
            path: f.path,
            bytes: bytes,
            mimeType: mime,
            sizeInBytes: f.size,
          ));
        });
      }
    } catch (e) {
      _showToast('Failed to attach image: $e');
    }
  }

  Future<void> _showAddLinkDialog() async {
    final ctrl = TextEditingController();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final clip = data?.text?.trim() ?? '';
    if (clip.startsWith('http://') || clip.startsWith('https://')) {
      ctrl.text = clip;
    }
    if (!mounted) return;
    final link = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(ctx).colorScheme.surface,
        title: const Text('Attach Web Link'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'https://example.com',
            filled: true,
            fillColor: Theme.of(ctx).cardColor,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _accent),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Attach'),
          ),
        ],
      ),
    );
    if (link != null && link.isNotEmpty) {
      setState(() {
        _pendingAttachments.add(AiAttachment(
          id: UniqueKey().toString(),
          name: Uri.tryParse(link)?.host ?? link,
          type: AiAttachmentType.link,
          textContent: link,
          sizeInBytes: link.length,
        ));
      });
    }
  }

  // ── Send and Processing ───────────────────────────────────────────────────

  Future<String> _fetchUrlContext(String url) async {
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme) return url;
      final client = _httpClient ?? http.Client();
      final res = await client.get(
        uri,
        headers: {'User-Agent': 'Makaw/1.0 (AI Reader)'},
      ).timeout(const Duration(seconds: 7));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return 'URL: $url (HTTP ${res.statusCode})';
      }
      var body = res.body;
      body = body
          .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (body.length > 9000) body = '${body.substring(0, 9000)}...';
      return 'URL: $url\nExtracted page text:\n$body';
    } catch (_) {
      return url;
    }
  }

  Future<void> _send(String text) async {
    final queryText = text.trim();
    if (queryText.isEmpty && _pendingAttachments.isEmpty) return;
    if (_loading) return;
    final myToken = ++_genToken;

    // Resolve the unified provider registry: any keyed cloud provider or
    // a local endpoint can serve the chat (auto-failover order mirrors
    // Windows). Only when nothing is configured do we open Settings.
    AiProviderConfig? providerConfig;
    AiProviderEntry? primaryEntry;
    try {
      providerConfig = await AiProviderRegistry(FlutterSecureAiProviderStore())
          .load(
        legacyGeminiLoader: () async =>
            (apiKey: _key, model: _activeModel),
      );
      final active = providerConfig.active;
      if (active != null &&
          (active.apiKey.trim().isNotEmpty ||
              AiProviderRegistry.isLocalEndpoint(active.baseUrl))) {
        primaryEntry = active;
      } else if (_key.isNotEmpty) {
        primaryEntry = AiProviderEntry(
          id: 'gemini',
          name: 'Google Gemini',
          kind: AiProviderKinds.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          apiKey: _key,
          model: _activeModel,
        );
      }
    } catch (_) {}
    if (primaryEntry == null) {
      _showToast('Set an AI provider key first');
      await _openSettings();
      return;
    }
    if (primaryEntry.kind == AiProviderKinds.gemini &&
        primaryEntry.apiKey.trim().isNotEmpty) {
      _key = AiChatPage.cleanApiKey(primaryEntry.apiKey);
    }

    _msgCtrl.clear();
    final attached = List<AiAttachment>.from(_pendingAttachments);
    _pendingAttachments.clear();

    final userMsg = AiChatMessage(
      id: UniqueKey().toString(),
      role: 'user',
      text: queryText.isNotEmpty ? queryText : 'Analyze attached input',
      attachments: attached,
    );
    final modelMsg = AiChatMessage(
      id: UniqueKey().toString(),
      role: 'model',
      text: '',
    );

    final session = _currentSession;
    if (session.messages.isEmpty && session.title == 'New Chat' && queryText.isNotEmpty) {
      session.title = queryText.length > 28 ? '${queryText.substring(0, 28)}...' : queryText;
    }
    session.updatedAt = DateTime.now();

    setState(() {
      session.messages.add(userMsg);
      session.messages.add(modelMsg);
      _loading = true;
      _lastFailed = false;
      _lastQuestion = userMsg.text;
    });
    _scrollToEnd(force: true);
    await _saveSessions();

    // Prepare prompt bundle with context and attachments. Prefer the real
    // text extracted from the open browser tab; only fall back to an HTTP
    // fetch when no live snapshot was supplied.
    final promptBuffer = StringBuffer();
    final liveContext = (widget.pageContext ?? '').trim();
    if (liveContext.isNotEmpty) {
      promptBuffer.writeln('Browser Context Title: ${widget.pageTitle ?? ""}');
      if ((widget.pageUrl ?? '').isNotEmpty) {
        promptBuffer.writeln('Page URL: ${widget.pageUrl}');
      }
      promptBuffer.writeln('Page content (extracted from the open tab):');
      promptBuffer.writeln(liveContext);
      promptBuffer.writeln();
    } else if ((widget.pageUrl ?? '').isNotEmpty) {
      promptBuffer.writeln('Browser Context Title: ${widget.pageTitle ?? ""}');
      promptBuffer.writeln(await _fetchUrlContext(widget.pageUrl!));
      promptBuffer.writeln();
    }
    final binaryParts = <DataPart>[];
    for (final att in attached) {
      if (att.bytes != null && att.mimeType != null) {
        binaryParts.add(DataPart(att.mimeType!, att.bytes!));
      }
      if (att.type == AiAttachmentType.file || att.type == AiAttachmentType.repo) {
        promptBuffer.writeln('### Attached ${att.name}:');
        if (att.textContent != null && att.textContent!.isNotEmpty) {
          promptBuffer.writeln(att.textContent);
        } else if (att.path != null) {
          promptBuffer.writeln('File path: ${att.path}');
        }
        promptBuffer.writeln();
      } else if (att.type == AiAttachmentType.link && att.textContent != null) {
        promptBuffer.writeln('### Referenced Web Link:');
        promptBuffer.writeln(await _fetchUrlContext(att.textContent!));
        promptBuffer.writeln();
      }
    }
    promptBuffer.write(userMsg.text);
    final finalPrompt =
        '${promptBuffer.toString()}${AiContentRelevanceService.buildModeInstruction(_aiMode)}';

    // Auto-failover across the registry (Windows parity): primary →
    // keyed cloud primaries → fallback models → custom proxies → local.
    // Gemini candidates stream through the native SDK (with the page's
    // extra model ladder appended); everything else completes through
    // AiChatService. Binary attachments ride the Gemini path.
    final candidates = AiProviderRegistry.buildFailoverCandidates(
      providerConfig!,
      primaryEntry,
    );
    final geminiExtra = _candidateModels
        .where((m) => !candidates.any((c) =>
            c.$1.kind == AiProviderKinds.gemini && c.$2 == m))
        .toList();
    final geminiPrimaryForExtras = candidates.firstWhere(
      (c) => c.$1.kind == AiProviderKinds.gemini,
      orElse: () => (
        AiProviderEntry(
          id: 'gemini',
          name: 'Google Gemini',
          kind: AiProviderKinds.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          apiKey: _key,
          model: _activeModel,
        ),
        _activeModel,
      ),
    ).$1;

    // History for non-Gemini transports: prior turns (windowed like the
    // Gemini session) + the current prompt bundle as the final user turn.
    final priorTurns = session.messages
        .where((m) => m.text.isNotEmpty && !m.isError && !identical(m, userMsg))
        .skip(session.messages.length > 16 ? session.messages.length - 16 : 0)
        .map((m) => AiTransportMessage(
              m.role == 'model' ? 'assistant' : 'user',
              m.text,
            ))
        .toList();
    final chatService = AiChatService();

    final buffer = StringBuffer();
    Object? lastError;
    var served = false;
    var stopped = false;

    Future<void> tryGemini(String model) async {
      final errStr = (lastError ?? '').toString().toLowerCase();
      final isSocketDrop = errStr.contains('handshake') ||
          errStr.contains('socket') ||
          errStr.contains('connection terminated');
      if (!_ensureSession(model: model, resetHttpClient: isSocketDrop)) {
        throw StateError('Gemini session unavailable');
      }
      if (binaryParts.isNotEmpty) {
        final content = Content.multi([
          TextPart(finalPrompt),
          ...binaryParts,
        ]);
        final resp = await _model!
            .generateContent([content])
            .timeout(const Duration(seconds: 40));
        if (myToken != _genToken) {
          stopped = true;
          return;
        }
        if (resp.text != null && resp.text!.isNotEmpty) {
          buffer.write(resp.text);
          modelMsg.text = buffer.toString();
          if (mounted) setState(() {});
          served = true;
        }
        return;
      }
      final stream = _chat!
          .sendMessageStream(Content.text(finalPrompt))
          .timeout(const Duration(seconds: 40));
      buffer.clear();
      await for (final chunk in stream) {
        if (myToken != _genToken) {
          stopped = true;
          break;
        }
        final piece = chunk.text;
        if (piece == null || piece.isEmpty) continue;
        buffer.write(piece);
        modelMsg.text = buffer.toString();
        if (mounted) {
          setState(() {});
          _scrollToEnd();
        }
      }
      if (buffer.isNotEmpty) {
        lastError = null;
        served = true;
      }
    }

    for (var attempt = 0; attempt < candidates.length && !served; attempt++) {
      if (myToken != _genToken) {
        stopped = true;
        break;
      }
      final (entry, model) = candidates[attempt];
      try {
        if (attempt > 0) {
          await Future.delayed(const Duration(milliseconds: 220));
        }
        if (entry.kind == AiProviderKinds.gemini) {
          if (entry.apiKey.trim().isNotEmpty) {
            _key = AiChatPage.cleanApiKey(entry.apiKey);
          }
          await tryGemini(model);
          if (served) _servedBy = '${entry.name} · $model';
        } else {
          final text = await chatService.complete(
            entry: entry,
            model: model,
            messages: [
              ...priorTurns,
              AiTransportMessage('user', finalPrompt),
            ],
          );
          if (myToken != _genToken) {
            stopped = true;
            break;
          }
          buffer.write(text);
          modelMsg.text = buffer.toString();
          _servedBy = '${entry.name} · $model';
          served = true;
          if (mounted) setState(() {});
        }
      } catch (e) {
        lastError = e;
        buffer.clear();
        if (mounted) {
          modelMsg.text = '';
          setState(() {});
        }
        continue;
      }
    }

    // Extra Gemini model ladder (page-tuned order) if registry candidates
    // were all non-Gemini or exhausted.
    for (final model in geminiExtra) {
      if (served) break;
      if (myToken != _genToken) {
        stopped = true;
        break;
      }
      try {
        await tryGemini(model);
        if (served) _servedBy = '${geminiPrimaryForExtras.name} · $model';
      } catch (e) {
        lastError = e;
        buffer.clear();
        if (mounted) modelMsg.text = '';
      }
    }

    if (!mounted) return;

    if (stopped) {
      modelMsg.isError = false;
      modelMsg.text = buffer.isEmpty
          ? '⏹ Stopped.'
          : '${buffer.toString()}\n\n⏹ Stopped';
      _lastFailed = false;
    } else if (buffer.isEmpty) {
      final msg = _formatErrorMessage(lastError ?? 'No response received.');
      modelMsg.text = msg;
      modelMsg.isError = true;
      _lastFailed = true;
    } else {
      modelMsg.text = buffer.toString();
      modelMsg.isError = false;
    }

    setState(() => _loading = false);
    _scrollToEnd();
    await _saveSessions();
  }

  /// Stops the in-flight generation: invalidates the send token so stream
  /// loops and failover unwind immediately, keeping any partial reply.
  void _stopGenerating() {
    _genToken++;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _retry() async {
    if (_lastQuestion.isEmpty || _loading) return;
    final session = _currentSession;
    if (session.messages.isNotEmpty && session.messages.last.role == 'model') {
      session.messages.removeLast();
    }
    if (session.messages.isNotEmpty && session.messages.last.role == 'user') {
      session.messages.removeLast();
    }
    _chat = null;
    _ensureSession();
    await _send(_lastQuestion);
  }

  // ── Actions & Exports ──────────────────────────────────────────────────────

  void _copyToClipboard(String text, String confirmation) {
    Clipboard.setData(ClipboardData(text: text));
    _showToast(confirmation);
  }

  Future<void> _speak(AiChatMessage msg) async {
    if (_tts == null) return;
    if (_currentlySpeakingMessageId == msg.id) {
      await _tts?.stop();
      setState(() => _currentlySpeakingMessageId = null);
      return;
    }
    await _tts?.stop();
    setState(() => _currentlySpeakingMessageId = msg.id);
    await _tts?.speak(msg.text);
  }

  Future<void> _exportResponseModal(AiChatMessage msg) async {
    showMakawBottomSheet<void>(
      context,
      title: 'Export & Send Response',
      builder: (ctx, scrollController) => ListView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
        children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 4, 8, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('DOCUMENT',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.6)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent),
                title: const Text('Export as PDF Document (.pdf)'),
                subtitle: const Text('Portable multi-page PDF ready for Makaw PDF Reader & sharing'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'pdf');
                },
              ),
              ListTile(
                leading: const Icon(Icons.description_rounded, color: Colors.indigoAccent),
                title: const Text('Export as Word Document (.docx)'),
                subtitle: const Text('Real DOCX package — open in Docs Pro, Word or LibreOffice'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'docx');
                },
              ),
              ListTile(
                leading: const Icon(Icons.html_rounded, color: Colors.orangeAccent),
                title: const Text('Export as HTML Document (.html)'),
                subtitle: const Text('Interactive responsive web page with styled typography'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'html');
                },
              ),
              ListTile(
                leading: const Icon(Icons.code_rounded, color: _accent),
                title: const Text('Export as Markdown (.md)'),
                subtitle: const Text('Preserves markdown tables, lists, and formatting'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'md');
                },
              ),
              ListTile(
                leading: const Icon(Icons.text_snippet_outlined, color: Colors.blueAccent),
                title: const Text('Export as Plain Text (.txt)'),
                subtitle: const Text('Clean plain text document without markdown symbols'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'txt');
                },
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 10, 8, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('DATA, SLIDES & CODE',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.6)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.table_chart_outlined, color: Colors.greenAccent),
                title: const Text('Export table as Spreadsheet (.xlsx)'),
                subtitle: const Text('Pipe tables become a real workbook — open in Sheets'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'xlsx');
                },
              ),
              ListTile(
                leading: const Icon(Icons.slideshow_outlined, color: Colors.pinkAccent),
                title: const Text('Export as Slides (.pptx)'),
                subtitle: const Text('Slide headings become a real deck — open in Slides'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'pptx');
                },
              ),
              ListTile(
                leading: const Icon(Icons.functions_rounded, color: Colors.tealAccent),
                title: const Text('Export as LaTeX (.tex)'),
                subtitle: const Text('Compilable document — open in the TeX editor'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'tex');
                },
              ),
              ListTile(
                leading: const Icon(Icons.code_rounded, color: Colors.amberAccent),
                title: const Text('Export primary code block'),
                subtitle: const Text('First fenced block saved with its language extension'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'code');
                },
              ),
              ListTile(
                leading: const Icon(Icons.folder_zip_outlined, color: Colors.deepPurpleAccent),
                title: const Text('Export bundle (all formats)'),
                subtitle: const Text('PDF · DOCX · HTML · MD · XLSX · PPTX · TeX in one folder'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'bundle');
                },
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 10, 8, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('SEND THIS RESPONSE TO',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.6)),
                ),
              ),
              for (final t in AiWorkspaceTarget.values)
                ListTile(
                  leading: Icon(_targetIcon(t), color: _accent),
                  title: Text(_targetLabel(t)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _handoffTo(t, replyOverride: msg.text);
                  },
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(8, 10, 8, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('OTHER',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.6)),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.data_object_rounded, color: Colors.greenAccent),
                title: const Text('Export as JSON (.json)'),
                subtitle: const Text('Structured prompt, model and response object'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _exportToFile(msg, 'json');
                },
              ),
        ],
      ),
    );
  }

  void _openSavedFile(String path) {
    if (widget.onOpenFile != null) {
      widget.onOpenFile!(path);
    } else {
      OpenFilex.open(path);
    }
  }

  Future<void> _exportToFile(AiChatMessage msg, String format) async {
    try {
      final downloadDir = await SessionPaths.downloadsDir();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      if (format == 'bundle') {
        final bundleDir =
            Directory(p.join(downloadDir, 'bundle-$stamp'))
              ..createSync(recursive: true);
        for (final f in const [
          'pdf', 'docx', 'html', 'md', 'xlsx', 'pptx', 'tex',
        ]) {
          await _writeExportFile(bundleDir, msg, f, stamp);
        }
        if (!mounted) return;
        _showToast('Exported bundle to ${p.basename(bundleDir.path)}');
        return;
      }
      final file =
          await _writeExportFile(Directory(downloadDir), msg, format, stamp);
      if (file == null) {
        if (mounted) _showToast('No code block found in this response');
        return;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${p.basename(file.path)}'),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: 'Open in Makaw',
            textColor: _accent,
            onPressed: () => _openSavedFile(file.path),
          ),
        ),
      );
    } catch (e) {
      _showToast('Failed to export response: $e');
    }
  }

  Future<File?> _writeExportFile(
    Directory dir,
    AiChatMessage msg,
    String format,
    int stamp,
  ) async {
    var ext = format;
    ({String ext, String code})? codeBlock;
    if (format == 'code') {
      codeBlock = _firstCodeBlock(msg.text);
      if (codeBlock == null) return null;
      ext = codeBlock.ext;
    }
    final file = File(p.join(dir.path, 'Makaw_AI_Response_$stamp.$ext'));
    const title = 'Makaw AI Response';
    switch (format) {
      case 'pdf':
        await file.writeAsBytes(AiPdfExporter.buildPdfBytes(
          title: title,
          model: _activeModel,
          markdownText: msg.text,
        ));
      case 'docx':
        await file.writeAsBytes(OfficeDocumentWriters.buildDocxBytes(
          title: title,
          body: msg.text,
        ));
      case 'xlsx':
        final rows = _pipeRowsOf(msg.text);
        await file.writeAsBytes(OfficeDocumentWriters.buildXlsxBytes(
          rows: rows.isEmpty
              ? [
                  ['Response'],
                  [msg.text]
                ]
              : rows,
          sheetName: 'Makaw AI',
        ));
      case 'pptx':
        await file.writeAsBytes(OfficeDocumentWriters.buildPptxBytes(
          slides: _slidesOf(title, msg.text),
        ));
      case 'tex':
        final tex = msg.text.contains(r'\documentclass')
            ? msg.text
            : '\\documentclass{article}\n'
                '\\usepackage[margin=1in]{geometry}\n'
                '\\title{$title}\n\\begin{document}\n\\maketitle\n'
                '${msg.text}\n\\end{document}\n';
        await file.writeAsString(tex);
      case 'code':
        await file.writeAsString(codeBlock!.code);
      case 'md':
        await file.writeAsString('''# $title
Model: $_activeModel
Date: ${DateTime.now().toLocal()}

---

${msg.text}
''');
      case 'txt':
        await file.writeAsString(AiMarkdownView.stripMarkdown(msg.text));
      case 'html':
        await file.writeAsString(AiMarkdownView.markdownToHtml(
          msg.text,
          title: title,
          model: _activeModel,
        ));
      case 'doc':
        await file.writeAsString(AiMarkdownView.markdownToDoc(
          msg.text,
          title: title,
          model: _activeModel,
        ));
      case 'json':
        await file.writeAsString(const JsonEncoder.withIndent('  ').convert({
          'generator': 'Makaw AI',
          'model': _activeModel,
          'timestamp': DateTime.now().toIso8601String(),
          'response': msg.text,
          'plainText': AiMarkdownView.stripMarkdown(msg.text),
        }));
      default:
        await file.writeAsString(msg.text);
    }
    return file;
  }

  void _showToast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _openSettings() async {
    final handler = widget.onOpenSettings;
    if (handler == null) return;
    await handler();
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final savedKey = prefs.getString('gemini_api_key');
    final savedModel = prefs.getString('gemini_model');
    // Unified provider registry (secure storage) takes precedence; legacy
    // Gemini prefs are imported into it on first load.
    String? registryKey;
    String? registryModel;
    try {
      final cfg = await AiProviderRegistry(FlutterSecureAiProviderStore()).load(
        legacyGeminiLoader: () async =>
            (apiKey: savedKey ?? '', model: (savedModel ?? '').trim()),
      );
      final gemini = cfg.activeGemini;
      registryKey = gemini?.apiKey;
      registryModel = gemini?.model;
    } catch (_) {}
    final effectiveKey =
        (registryKey != null && registryKey.trim().isNotEmpty) ? registryKey : savedKey;
    final effectiveModel =
        (registryModel != null && registryModel.trim().isNotEmpty) ? registryModel : savedModel;
    setState(() {
      if (effectiveKey != null) _key = AiChatPage.cleanApiKey(effectiveKey);
      if (effectiveModel != null && effectiveModel.isNotEmpty) _activeModel = effectiveModel;
      _model = null;
      _chat = null;
    });
    _ensureSession();
  }

  // ── Render Helpers & Markdown Parser ──────────────────────────────────────

  Widget _buildBubble(AiChatMessage msg) {
    final isUser = msg.role == 'user';
    final isSpeaking = _currentlySpeakingMessageId == msg.id;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Align(
            alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isUser
                    ? _accent.withValues(alpha: 0.18)
                    : Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(18).copyWith(
                  bottomRight: isUser ? Radius.zero : null,
                  bottomLeft: isUser ? null : Radius.zero,
                ),
                border: Border.all(
                  color: isUser ? _accent.withValues(alpha: 0.35) : Colors.transparent,
                ),
              ),
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.88),
              child: msg.text.isEmpty && !isUser
                  ? const _TypingDots()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (msg.attachments.isNotEmpty)
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: msg.attachments.map((a) {
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black26,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      a.type == AiAttachmentType.image
                                          ? Icons.image
                                          : a.type == AiAttachmentType.link
                                              ? Icons.link
                                              : a.type == AiAttachmentType.repo
                                                  ? Icons.folder
                                                  : Icons.description,
                                      size: 14,
                                      color: _accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      a.name,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        if (msg.attachments.isNotEmpty) const SizedBox(height: 8),
                        if (isUser)
                          SelectableText(
                            msg.text,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                              fontSize: 14.5,
                              height: 1.45,
                            ),
                          )
                        else
                          AiMarkdownView(
                            text: msg.text,
                            accentColor: _accent,
                            onCopyCode: (code, lang) => _copyToClipboard(code, 'Code snippet copied'),
                            onSaveCode: (code, lang) async {
                              try {
                                final ext = lang.trim().isNotEmpty ? lang.trim().toLowerCase() : 'txt';
                                final dir = await SessionPaths.downloadsDir();
                                final file = File(p.join(dir, 'snippet_${DateTime.now().millisecondsSinceEpoch}.$ext'));
                                await file.writeAsString(code);
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Saved ${p.basename(file.path)}'),
                                    action: SnackBarAction(
                                      label: 'Open in Makaw',
                                      textColor: _accent,
                                      onPressed: () => _openSavedFile(file.path),
                                    ),
                                  ),
                                );
                              } catch (e) {
                                _showToast('Failed to save snippet: $e');
                              }
                            },
                          ),
                      ],
                    ),
            ),
          ),
          // Action row below each bubble
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
            child: isUser
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        tooltip: 'Copy query',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                        onPressed: () => _copyToClipboard(msg.text, 'Query copied to clipboard'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        tooltip: 'Edit query',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                        onPressed: () {
                          _msgCtrl.text = msg.text;
                          _msgCtrl.selection = TextSelection.fromPosition(
                            TextPosition(offset: _msgCtrl.text.length),
                          );
                        },
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        tooltip: 'Copy response',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        onPressed: () => _copyToClipboard(msg.text, 'Response copied to clipboard'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.share_outlined, size: 16),
                        tooltip: 'Share response',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        onPressed: () => Share.share(msg.text, subject: 'Makaw AI Response'),
                      ),
                      IconButton(
                        icon: Icon(
                          isSpeaking ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
                          size: 17,
                          color: isSpeaking ? Colors.redAccent : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                        tooltip: isSpeaking ? 'Stop speaking' : 'Read aloud',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _speak(msg),
                      ),
                      IconButton(
                        icon: const Icon(Icons.file_download_outlined, size: 17),
                        tooltip: 'Export / Download',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        onPressed: () => _exportResponseModal(msg),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        tooltip: 'Regenerate',
                        visualDensity: VisualDensity.compact,
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        onPressed: _retry,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  String? get _lastReplyText {
    var hasUser = false;
    for (var i = _currentSession.messages.length - 1; i >= 0; i--) {
      final m = _currentSession.messages[i];
      if (m.role == 'user') hasUser = true;
      if (hasUser && m.role == 'model' && m.text.trim().length > 10) {
        return m.text;
      }
    }
    return null;
  }

  AiContentAnalysis _currentAnalysis() {
    bool attHas(AiAttachmentType type) =>
        _pendingAttachments.any((a) => a.type == type) ||
        _currentSession.messages
            .any((m) => m.attachments.any((a) => a.type == type));
    final hasAny = _pendingAttachments.isNotEmpty ||
        _currentSession.messages.any((m) => m.attachments.isNotEmpty);
    return AiContentRelevanceService.analyze(
      lastReply: _lastReplyText,
      hasImageAttach: attHas(AiAttachmentType.image),
      hasRepoAttach: attHas(AiAttachmentType.repo),
      hasAnyAttach: hasAny,
      activeWorkspaceHint:
          (widget.pageContext ?? '').trim().isNotEmpty ? 'docs' : 'general',
      mode: _aiMode,
    );
  }

  void _setMode(AiAssistantMode mode) {
    setState(() => _aiMode = mode);
    SharedPreferences.getInstance()
        .then((prefs) => prefs.setString('makaw_ai_mode', mode.tag));
  }

  void _applySmartTool(AiSmartToolAction action) {
    if (_loading) return;
    if (action.switchMode != null) _setMode(action.switchMode!);
    if (action.immediateSend) {
      unawaited(_send(action.prompt));
    } else {
      _msgCtrl.text = action.prompt;
      _msgCtrl.selection =
          TextSelection.collapsed(offset: action.prompt.length);
    }
  }

  Widget _buildModeRow() {
    final analysis = _currentAnalysis();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome_outlined, size: 16, color: _accent),
          const SizedBox(width: 4),
          DropdownButton<AiAssistantMode>(
            value: _aiMode,
            underline: const SizedBox.shrink(),
            isDense: true,
            style: TextStyle(color: cs.onSurface, fontSize: 13),
            items: [
              for (final m in AiAssistantMode.values)
                DropdownMenuItem(value: m, child: Text(m.label)),
            ],
            onChanged: (m) {
              if (m != null) _setMode(m);
            },
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              analysis.badgeText,
              style: TextStyle(
                  color: _accent, fontSize: 11, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmartToolsBar() {
    final analysis = _currentAnalysis();
    if (analysis.smartTools.isEmpty) return const SizedBox.shrink();
    final hasReply = _lastReplyText != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            analysis.primaryKind == AiContentKind.empty
                ? 'QUICK START'
                : 'SMART TOOLS',
            style: TextStyle(
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.55),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < analysis.smartTools.length; i++) ...[
                  ActionChip(
                    label: Text(analysis.smartTools[i].label),
                    tooltip: analysis.smartTools[i].tooltip,
                    onPressed: _loading
                        ? null
                        : () => _applySmartTool(analysis.smartTools[i]),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          if (hasReply && analysis.relevantTargets.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final t in analysis.relevantTargets)
                  FilledButton.tonalIcon(
                    onPressed: _loading ? null : () => _handoffTo(t),
                    icon: Icon(_targetIcon(t), size: 16),
                    label: Text(_targetLabel(t)),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  IconData _targetIcon(AiWorkspaceTarget t) => switch (t) {
        AiWorkspaceTarget.docs => Icons.description_outlined,
        AiWorkspaceTarget.sheets => Icons.table_chart_outlined,
        AiWorkspaceTarget.slides => Icons.slideshow_outlined,
        AiWorkspaceTarget.latex => Icons.functions_rounded,
        AiWorkspaceTarget.anvil => Icons.code_rounded,
      };

  String _targetLabel(AiWorkspaceTarget t) => switch (t) {
        AiWorkspaceTarget.docs => 'Open in Docs Pro',
        AiWorkspaceTarget.sheets => 'Open in Sheets',
        AiWorkspaceTarget.slides => 'Open in Slides',
        AiWorkspaceTarget.latex => 'Open in TeX',
        AiWorkspaceTarget.anvil => 'Open in Anvil',
      };

  List<List<String>> _pipeRowsOf(String text) {
    final rows = <List<String>>[];
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (!t.startsWith('|')) continue;
      if (RegExp(r'^[\s|:\-]+$').hasMatch(t) && t.contains('-')) continue;
      final cells = t.split('|').map((c) => c.trim()).toList();
      if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
      if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
      if (cells.isNotEmpty) rows.add(cells);
    }
    return rows;
  }

  List<PptxSlideContent> _slidesOf(String fallbackTitle, String text) {
    final headingRe = RegExp(r'^#{1,3}\s+(?:Slide\s*\d+\s*:?\s*)?(.*)$',
        multiLine: true);
    final matches = headingRe.allMatches(text).toList();
    if (matches.isEmpty) {
      final lines = text
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      return [
        PptxSlideContent(
          title: lines.isEmpty ? fallbackTitle : lines.first,
          lines: lines.length > 1 ? lines.sublist(1) : const [],
        ),
      ];
    }
    final slides = <PptxSlideContent>[];
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final body = text.substring(start, end);
      final lines = body
          .split('\n')
          .map((l) => l.trim().replaceFirst(RegExp(r'^[-*]\s+'), ''))
          .where((l) => l.isNotEmpty && !l.startsWith('**Speaker Notes:**'))
          .toList();
      slides.add(PptxSlideContent(
        title: matches[i].group(1)?.trim().isNotEmpty == true
            ? matches[i].group(1)!.trim()
            : 'Slide ${i + 1}',
        lines: lines,
      ));
    }
    return slides;
  }

  ({String ext, String code})? _firstCodeBlock(String text) {
    final m = RegExp(r'```([A-Za-z0-9_+#.-]*)[ \t]*\n([\s\S]*?)```')
        .firstMatch(text);
    if (m == null) return null;
    final code = m.group(2)?.trim() ?? '';
    if (code.isEmpty) return null;
    const extByLang = {
      'dart': 'dart', 'python': 'py', 'py': 'py', 'javascript': 'js',
      'js': 'js', 'typescript': 'ts', 'ts': 'ts', 'bash': 'sh', 'sh': 'sh',
      'shell': 'sh', 'json': 'json', 'html': 'html', 'css': 'css',
      'java': 'java', 'c++': 'cpp', 'cpp': 'cpp', 'c': 'c', 'sql': 'sql',
      'swift': 'swift', 'kotlin': 'kt', 'rust': 'rs', 'go': 'go',
      'ruby': 'rb', 'php': 'php', 'yaml': 'yml', 'yml': 'yml',
    };
    final lang = (m.group(1) ?? '').toLowerCase();
    return (ext: extByLang[lang] ?? 'txt', code: code);
  }

  Future<void> _handoffTo(AiWorkspaceTarget target, {String? replyOverride}) async {
    final reply = replyOverride ?? _lastReplyText;
    if (reply == null || _loading || !mounted) return;
    final title = (_currentSession.title.trim().isNotEmpty &&
            _currentSession.title != 'New Chat')
        ? _currentSession.title.trim()
        : 'Makaw AI Draft';
    final dir = await DocumentCreationService.resolveDefaultDir();
    if (!mounted) return;
    try {
      switch (target) {
        case AiWorkspaceTarget.docs:
          final res = await DocumentCreationService.createEntry(
            dirPath: dir,
            kind: FolioCreateKind.document,
            rawName: title,
            content: reply,
            bytes: OfficeDocumentWriters.buildDocxBytes(
              title: title,
              body: reply,
            ),
          );
          if (!mounted) return;
          if (res.success && res.destinationPath != null) {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  DocsProEditorPage.existing(res.destinationPath!),
            ));
          } else {
            _showToast(res.error ?? 'Could not open in Docs Pro');
          }
        case AiWorkspaceTarget.sheets:
          final rows = _pipeRowsOf(reply);
          final res = await DocumentCreationService.createEntry(
            dirPath: dir,
            kind: FolioCreateKind.workbook,
            rawName: title,
            content: '',
            bytes: OfficeDocumentWriters.buildXlsxBytes(
              rows: rows.isEmpty ? [[reply]] : rows,
              sheetName: title,
            ),
          );
          if (!mounted) return;
          if (res.success && res.destinationPath != null) {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  SheetEditorPage(filePath: res.destinationPath!),
            ));
          } else {
            _showToast(res.error ?? 'Could not open in Sheets');
          }
        case AiWorkspaceTarget.slides:
          final res = await DocumentCreationService.createEntry(
            dirPath: dir,
            kind: FolioCreateKind.slides,
            rawName: title,
            content: '',
            bytes: OfficeDocumentWriters.buildPptxBytes(
              slides: _slidesOf(title, reply),
            ),
          );
          if (!mounted) return;
          if (res.success && res.destinationPath != null) {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  SlidesEditorPage(filePath: res.destinationPath!),
            ));
          } else {
            _showToast(res.error ?? 'Could not open in Slides');
          }
        case AiWorkspaceTarget.latex:
          final texContent = reply.contains(r'\documentclass')
              ? reply
              : '\\documentclass{article}\n\\begin{document}\n$reply\n\\end{document}\n';
          final res = await DocumentCreationService.createEntry(
            dirPath: dir,
            kind: FolioCreateKind.tex,
            rawName: title,
            content: texContent,
          );
          if (!mounted) return;
          if (res.success && res.destinationPath != null) {
            await Navigator.of(context).push(MaterialPageRoute(
              builder: (_) =>
                  JotNoteEditorPage.existing(res.destinationPath!),
            ));
          } else {
            _showToast(res.error ?? 'Could not open in TeX');
          }
        case AiWorkspaceTarget.anvil:
          final block = _firstCodeBlock(reply);
          if (block == null) {
            _showToast('No code block in the last reply to open in Anvil');
            return;
          }
          final res = await DocumentCreationService.createEntry(
            dirPath: dir,
            kind: FolioCreateKind.text,
            rawName: '$title.${block.ext}',
            content: block.code,
          );
          if (!mounted) return;
          if (res.success && res.destinationPath != null) {
            _openSavedFile(res.destinationPath!);
          } else {
            _showToast(res.error ?? 'Could not open in Anvil');
          }
      }
    } catch (e) {
      if (mounted) _showToast('Handoff failed: $e');
    }
  }

  Widget _buildHistoryDrawer() {
    return Drawer(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.chat_bubble_outline_rounded, color: _accent, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chats (${_sessions.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_rounded, color: _accent),
                    tooltip: 'New Chat',
                    onPressed: _createNewChat,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close chats',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'Search chats',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: _accent.withValues(alpha: 0.08),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => setState(() => _drawerQuery = v),
              ),
            ),
            const Divider(),
            Expanded(
              child: Builder(builder: (ctx) {
                final visible = _drawerQuery.trim().isEmpty
                    ? _sessions
                    : _sessions
                        .where((s) => s.title
                            .toLowerCase()
                            .contains(_drawerQuery.trim().toLowerCase()))
                        .toList();
                if (visible.isEmpty) {
                  return Center(
                    child: Text(
                      _sessions.isEmpty
                          ? 'No chats yet — start one below'
                          : 'No chats match “$_drawerQuery”',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.6),
                      ),
                    ),
                  );
                }
                return ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (ctx, i) {
                        final s = visible[i];
                        final isSelected = s.id == _currentSessionId;
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          selectedTileColor: _accent.withValues(alpha: 0.12),
                          leading: Icon(
                            Icons.chat_outlined,
                            size: 18,
                            color: isSelected ? _accent : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                          title: Text(
                            s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isSelected ? _accent : Theme.of(context).colorScheme.onSurface,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            ),
                          ),
                          subtitle: Text(
                            '${s.messages.length} messages',
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                          trailing: PopupMenuButton<String>(
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 16,
                              color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                            onSelected: (val) {
                              if (val == 'rename') {
                                _renameChat(s);
                              } else if (val == 'delete') {
                                _deleteChat(s.id);
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(value: 'rename', child: Text('Rename')),
                              const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: Colors.redAccent))),
                            ],
                          ),
                          onTap: () => _switchChat(s.id),
                        );
                      },
                    );
              }),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  backgroundColor: _accent.withValues(alpha: 0.15),
                ),
                onPressed: _createNewChat,
                icon: const Icon(Icons.add_rounded, color: _accent),
                label: const Text('Start New Chat', style: TextStyle(color: _accent, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _contextBadgeSuffix() {
    final chars = (widget.pageContext ?? '').trim().length;
    return chars > 0 ? ' · page snapshot (${chars} chars)' : '';
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome, size: 48, color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6)),
          const SizedBox(height: 12),
          Text(
            'Ask me anything',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6), fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(
            'Powered by Gemini • $_activeModel',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5), fontSize: 12),
          ),
          if ((widget.pageUrl ?? '').isNotEmpty ||
              (widget.pageContext ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              onPressed: () => _send('Summarize this page'),
              icon: const Icon(Icons.summarize_outlined, size: 16),
              label: const Text('Summarize this page'),
            ),
          ],
          if (_key.isEmpty) ...[
            const SizedBox(height: 20),
            TextButton.icon(
              onPressed: _openSettings,
              icon: const Icon(Icons.settings, size: 16),
              label: const Text('Set API Key'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = _currentSession.messages;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildHistoryDrawer(),
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface,
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded),
          tooltip: 'Chats',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        title: InkWell(
          onTap: () => _renameChat(_currentSession),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Makaw AI', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '• ${_currentSession.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _accent),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.edit_outlined, size: 12, color: _accent),
                ],
              ),
              Text(
                _servedBy.isNotEmpty ? _servedBy : _activeModel,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                  fontWeight: FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Close Makaw AI',
            onPressed: () => Navigator.of(context).pop(),
          ),
          IconButton(
            icon: const Icon(Icons.add_comment_outlined),
            tooltip: 'New Chat',
            onPressed: _createNewChat,
          ),
          PopupMenuButton<String>(
            tooltip: 'Makaw AI tools',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              switch (value) {
                case 'chats':
                  _scaffoldKey.currentState?.openDrawer();
                case 'rename':
                  _renameChat(_currentSession);
                case 'settings':
                  _openSettings();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'chats',
                child: Text('All chats'),
              ),
              PopupMenuItem(
                value: 'rename',
                child: Text('Rename this chat'),
              ),
              PopupMenuItem(
                value: 'settings',
                child: Text('Providers & keys'),
              ),
            ],
          ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragEnd: (details) {
          if (details.primaryVelocity != null && details.primaryVelocity! > 300) {
            Navigator.of(context).pop();
          }
        },
        child: Column(
          children: [
            _buildModeRow(),
            if ((widget.pageUrl ?? '').isNotEmpty ||
                (widget.pageContext ?? '').trim().isNotEmpty)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.language, size: 16, color: _accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.pageUrl != null && widget.pageUrl!.isNotEmpty
                            ? 'Context: ${Uri.tryParse(widget.pageUrl!)?.host ?? widget.pageUrl}${_contextBadgeSuffix()}'
                            : 'Context: ${widget.pageTitle ?? 'Open page'}${_contextBadgeSuffix()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _accent, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: SelectionArea(
                      child: messages.isEmpty
                          ? _buildEmptyState()
                          : ListView.builder(
                              controller: _scrollCtrl,
                              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                              itemCount: messages.length,
                              itemBuilder: (_, i) => _buildBubble(messages[i]),
                            ),
                    ),
                  ),
                  if (_showJumpToLatest && messages.isNotEmpty)
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: FloatingActionButton.small(
                        heroTag: null,
                        backgroundColor: _accent,
                        foregroundColor: Colors.white,
                        tooltip: 'Jump to latest',
                        onPressed: _jumpToLatest,
                        child: const Icon(Icons.arrow_downward_rounded),
                      ),
                    ),
                ],
              ),
            ),
            _buildSmartToolsBar(),
            if (_lastFailed && !_loading)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _retry,
                    icon: const Icon(Icons.refresh, size: 16, color: _accent),
                    label: const Text('Retry', style: TextStyle(color: _accent)),
                  ),
                ),
              ),
            // Input attachments bar
            if (_pendingAttachments.isNotEmpty)
              Container(
                color: Theme.of(context).colorScheme.surface,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _pendingAttachments.map((att) {
                      return Container(
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).cardColor,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: _accent.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              att.type == AiAttachmentType.image
                                  ? Icons.image
                                  : att.type == AiAttachmentType.link
                                      ? Icons.link
                                      : att.type == AiAttachmentType.repo
                                          ? Icons.folder
                                          : Icons.description,
                              size: 16,
                              color: _accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              att.name.length > 20 ? '${att.name.substring(0, 20)}...' : att.name,
                              style: const TextStyle(fontSize: 12),
                            ),
                            if (att.formattedSize.isNotEmpty) ...[
                              const SizedBox(width: 4),
                              Text(
                                '(${att.formattedSize})',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () {
                                setState(() => _pendingAttachments.removeWhere((a) => a.id == att.id));
                              },
                              child: const Icon(Icons.close, size: 16),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            // Bottom input bar
            Container(
              color: Theme.of(context).colorScheme.surface,
              padding: EdgeInsets.fromLTRB(8, 8, 8, MediaQuery.of(context).padding.bottom + 8),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline_rounded, color: _accent, size: 26),
                    tooltip: 'Attach file, repo, link or image',
                    onPressed: _showAttachmentMenu,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _msgCtrl,
                      style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontSize: 14),
                      maxLines: 4,
                      minLines: 1,
                      decoration: InputDecoration(
                        hintText: 'Ask Makaw AI anything...',
                        hintStyle: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        filled: true,
                        fillColor: Theme.of(context).cardColor,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        isDense: true,
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: Icon(
                      _loading ? Icons.stop_rounded : Icons.send_rounded,
                      color: _loading ? Colors.redAccent : _accent,
                    ),
                    tooltip: _loading ? 'Stop generating' : 'Send message',
                    onPressed: () {
                      if (_loading) {
                        _stopGenerating();
                      } else {
                        _send(_msgCtrl.text);
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Animated three-dot typing indicator shown in the pending assistant
/// bubble while generation runs (replaces the circular spinner).
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 52,
      height: 22,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, __) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 3; i++) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF818CF8).withValues(
                      alpha: 0.35 +
                          0.65 *
                              (0.5 +
                                  0.5 *
                                      _phase(_ctrl.value - i * 0.22))
                                  .clamp(0.0, 1.0),
                    ),
                  ),
                ),
                if (i < 2) const SizedBox(width: 5),
              ],
            ],
          );
        },
      ),
    );
  }

  double _phase(double t) {
    final p = t - t.floor();
    // Smooth pulse peaking mid-cycle.
    return (p < 0.5) ? (2 * p) : (2 - 2 * p);
  }
}
