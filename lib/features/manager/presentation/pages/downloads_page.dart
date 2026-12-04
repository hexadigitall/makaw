import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../../../browser/presentation/providers/download_manager_provider.dart';
import '../../../browser/presentation/providers/download_service.dart';
import '../../../browser/presentation/widgets/downloads_widget.dart' as feature;
import '../../../documents/presentation/pages/folders_page.dart';

class DownloadsPage extends ConsumerWidget {
  final void Function(String filePath)? onOpenFile;
  final void Function(String filePath, {bool isPrivate})? onOpenFileWithPrivacy;
  final bool initialPrivate;

  const DownloadsPage({
    super.key,
    this.onOpenFile,
    this.onOpenFileWithPrivacy,
    this.initialPrivate = false,
  });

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
      if (onOpenFileWithPrivacy != null) {
        onOpenFileWithPrivacy!(savePath, isPrivate: isPrivate);
      } else if (onOpenFile != null) {
        onOpenFile!(savePath);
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialPrivate ? 1 : 0,
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF1E293B),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('Downloads', style: TextStyle(color: Colors.white, fontSize: 17)),
          bottom: const TabBar(
            indicatorColor: Color(0xFFFB923C),
            labelColor: Colors.white,
            unselectedLabelColor: Color(0xFF94A3B8),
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
          children: [
            feature.DownloadsWidget(
              isPrivate: false,
              onOpenDownload: (url, filename, savePath) => _openDownload(savePath, isPrivate: false),
              onOpenLocation: (url, filename, savePath) async {
                if (savePath != null && onOpenFile != null) {
                  final dir = Directory(savePath).parent.path;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FoldersPage(
                        initialPath: dir,
                        openFile: onOpenFile!,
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
      ),
    );
  }
}
