import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/services/privacy_gate_service.dart';
import '../../../../core/ui/privacy_gate_dialog.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../../../browser/presentation/providers/download_manager_provider.dart';
import '../../../browser/presentation/providers/download_service.dart';
import '../../../browser/presentation/widgets/downloads_widget.dart' as feature;
import '../../../documents/presentation/pages/folders_page.dart';

class DownloadsPage extends ConsumerStatefulWidget {
  final void Function(String filePath)? onOpenFile;
  final void Function(String filePath, {bool isPrivate})? onOpenFileWithPrivacy;
  final bool initialPrivate;

  const DownloadsPage({
    super.key,
    this.onOpenFile,
    this.onOpenFileWithPrivacy,
    this.initialPrivate = false,
  });

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabController;
  bool _gating = false;

  @override
  void initState() {
    super.initState();
    final startPrivate =
        widget.initialPrivate && privacyGateService.isUnlocked;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: startPrivate ? 1 : 0,
    );
    _tabController.addListener(_onTabChanged);
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialPrivate && !startPrivate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _gatePrivateTab());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _tabController.index == 1 &&
        !privacyGateService.isUnlocked) {
      _tabController.animateTo(0);
    }
  }

  void _onTabChanged() {
    if (_tabController.index != 1 ||
        _gating ||
        privacyGateService.isUnlocked) {
      return;
    }
    _tabController.animateTo(0);
    _gatePrivateTab();
  }

  Future<void> _gatePrivateTab() async {
    if (_gating || !mounted) return;
    _gating = true;
    final ok = await showPrivacyGate(context);
    _gating = false;
    if (ok && mounted) {
      _tabController.animateTo(1);
    }
  }

  /// Returns an Android DocumentsProvider content URI for the given absolute
  /// filesystem directory path, or null when it can't be represented.
  String? _folderContentUri(String dirPath) {
    if (!Platform.isAndroid) return null;
    // Normalize to the external storage tree, e.g.
    //   /storage/emulated/0/Download/Makaw/MakawDownloads
    //     -> primary:Download/Makaw/MakawDownloads
    const prefixes = ['/storage/emulated/0/', '/sdcard/'];
    String? rel;
    for (final prefix in prefixes) {
      if (dirPath.startsWith(prefix)) {
        rel = dirPath.substring(prefix.length);
        break;
      }
    }
    if (rel == null) return null;
    final encoded = rel.split('/').map(Uri.encodeComponent).join('%2F');
    return 'content://com.android.externalstorage.documents/tree/$encoded';
  }

  Future<void> _openLocation(String? savePath) async {
    if (savePath == null) return;
    final dir = Directory(savePath).parent.path;
    // Windows/Linux/macOS: reveal in the OS file manager.
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      try {
        await Process.run(
          Platform.isWindows ? 'explorer.exe' : 'xdg-open',
          [dir],
        );
      } catch (_) {}
      return;
    }
    final uri = _folderContentUri(dir);
    if (uri == null) return;
    try {
      await launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _openDownload(String? savePath, {required bool isPrivate}) async {
    if (savePath == null || savePath.isEmpty) return;
    try {
      if (widget.onOpenFileWithPrivacy != null) {
        widget.onOpenFileWithPrivacy!(savePath, isPrivate: isPrivate);
      } else if (widget.onOpenFile != null) {
        widget.onOpenFile!(savePath);
      } else {
        await OpenFilex.open(savePath);
      }
    } catch (_) {}
  }

  Future<void> _exportPrivate(BuildContext context, WidgetRef ref, DownloadItem item) async {
    final mgr = ref.read(downloadServiceProvider);
    if (mgr == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    File? exported;
    try {
      exported = await mgr.exportPrivateToPublic(item);
    } catch (_) {
      exported = null;
    }
    if (!context.mounted) return;
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          exported != null
              ? 'Exported copy to Downloads: ${p.basename(exported.path)}'
              : 'Could not export private file',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
        backgroundColor: exported != null ? const Color(0xFF0F766E) : const Color(0xFF7F1D1D),
      ),
    );
  }

  static const List<({int bps, String label})> _speedPresets = [
    (bps: 0, label: 'Unlimited'),
    (bps: 512 * 1024, label: '512 KB/s'),
    (bps: 1024 * 1024, label: '1 MB/s'),
    (bps: 2 * 1024 * 1024, label: '2 MB/s'),
    (bps: 5 * 1024 * 1024, label: '5 MB/s'),
  ];

  static String _formatCapLabel(int bps) {
    if (bps <= 0) return 'Unlimited';
    if (bps >= 1024 * 1024) {
      final mb = bps / (1024 * 1024);
      return '${mb == mb.roundToDouble() ? mb.toInt() : mb.toStringAsFixed(1)} MB/s';
    }
    return '${(bps / 1024).round()} KB/s';
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    final mgr = ref.watch(downloadServiceProvider);
    return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          backgroundColor: c.surface,
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: c.textPrimary),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text('Downloads', style: TextStyle(color: c.textPrimary, fontSize: 17)),
          actions: [
            if (mgr != null)
              ListenableBuilder(
                listenable: mgr,
                builder: (_, __) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (mgr.hasActiveDownloads())
                      IconButton(
                        icon: Icon(Icons.pause_circle_outline_rounded, color: c.textPrimary),
                        tooltip: 'Pause all downloads',
                        onPressed: () => mgr.pauseAll(),
                      ),
                    if (mgr.hasPausedDownloads())
                      IconButton(
                        icon: Icon(Icons.play_circle_outline_rounded, color: c.textPrimary),
                        tooltip: 'Resume all downloads',
                        onPressed: () => mgr.resumeAll(),
                      ),
                    PopupMenuButton<int>(
                      tooltip: mgr.maxBytesPerSecond > 0
                          ? 'Speed limit: ${_formatCapLabel(mgr.maxBytesPerSecond)}'
                          : 'Speed limit: Unlimited',
                      icon: Icon(
                        Icons.speed_rounded,
                        color: mgr.maxBytesPerSecond > 0 ? c.accent : c.textPrimary,
                      ),
                      color: c.surface,
                      onSelected: (bps) => mgr.setMaxBytesPerSecond(bps),
                      itemBuilder: (_) => [
                        for (final preset in _speedPresets)
                          PopupMenuItem<int>(
                            value: preset.bps,
                            child: Row(
                              children: [
                                Icon(
                                  mgr.maxBytesPerSecond == preset.bps
                                      ? Icons.check_rounded
                                      : Icons.speed_rounded,
                                  size: 16,
                                  color: mgr.maxBytesPerSecond == preset.bps
                                      ? c.accent
                                      : c.textMuted,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  preset.label,
                                  style: TextStyle(color: c.textPrimary, fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
          bottom: TabBar(
            controller: _tabController,
            indicatorColor: const Color(0xFFFB923C),
            labelColor: c.textPrimary,
            unselectedLabelColor: c.textMuted,
            tabs: [
              Tab(text: 'Downloads'),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 15),
                    SizedBox(width: 6),
                    Text('Private'),
                  ],
                ),
              ),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            feature.DownloadsWidget(
              isPrivate: false,
              onOpenDownload: (url, filename, savePath) => _openDownload(savePath, isPrivate: false),
              onOpenLocation: (url, filename, savePath) async {
                if (savePath != null && widget.onOpenFile != null) {
                  final dir = Directory(savePath).parent.path;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FoldersPage(
                        initialPath: dir,
                        openFile: widget.onOpenFile!,
                      ),
                    ),
                  );
                  return;
                }
                await _openLocation(savePath);
              },
            ),
            feature.DownloadsWidget(
              isPrivate: true,
              onOpenDownload: (url, filename, savePath) => _openDownload(savePath, isPrivate: true),
              onOpenLocation: (_, __, ___) {},
              onExportPrivate: (item) => _exportPrivate(context, ref, item),
            ),
          ],
        ),
    );
  }
}
