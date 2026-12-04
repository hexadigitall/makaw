import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/download_manager_provider.dart';
import '../providers/download_service.dart';

class DownloadsWidget extends ConsumerWidget {
  final void Function(String url, String filename, String? savePath) onOpenDownload;
  final void Function(String url, String filename, String? savePath) onOpenLocation;
  final bool isPrivate;
  final Future<void> Function(DownloadItem item)? onExportPrivate;

  const DownloadsWidget({
    super.key,
    required this.onOpenDownload,
    required this.onOpenLocation,
    this.isPrivate = false,
    this.onExportPrivate,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mgr = ref.watch(downloadServiceProvider);
    if (mgr == null) {
      return const Center(
        child: Text('Download manager not available', style: TextStyle(color: Color(0xFF94A3B8))),
      );
    }

    return ListenableBuilder(
      listenable: mgr,
      builder: (context, _) => _buildList(context, mgr),
    );
  }

  Widget _buildList(BuildContext context, DownloadService mgr) {
    final dl = isPrivate ? mgr.privateDownloads : mgr.downloads;
    final active = isPrivate ? mgr.activePrivateDownloads : mgr.activeDownloads;
    final completed = isPrivate ? mgr.completedPrivateDownloads : mgr.completedDownloads;
    final failed = isPrivate ? mgr.failedPrivateDownloads : mgr.failedDownloads;
    final paused = dl.where((d) => d.state == DownloadState.paused).toList();
    return Column(
      children: [
        _buildHeader(context, mgr, active: active, completed: completed),
        if (isPrivate) _buildPrivacyBanner(),
        Expanded(
          child: dl.isEmpty
              ? _buildEmptyState()
              : ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  children: [
                    if (active.isNotEmpty) ...[
                      _buildSectionLabel('Active (${active.length})'),
                      ...active.map((d) => _buildDownloadItem(context, d, mgr)),
                    ],
                    if (paused.isNotEmpty) ...[
                      _buildSectionLabel('Paused (${paused.length})'),
                      ...paused.map((d) => _buildDownloadItem(context, d, mgr)),
                    ],
                    if (completed.isNotEmpty) ...[
                      _buildSectionLabel('Completed (${completed.length})'),
                      ...completed.map((d) => _buildDownloadItem(context, d, mgr)),
                    ],
                    if (failed.isNotEmpty) ...[
                      _buildSectionLabel('Failed (${failed.length})'),
                      ...failed.map((d) => _buildDownloadItem(context, d, mgr)),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildPrivacyBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF1A1630),
        border: Border(bottom: BorderSide(color: Color(0xFF312E81), width: 0.7)),
      ),
      child: const Row(
        children: [
          Icon(Icons.shield_outlined, color: Color(0xFFA78BFA), size: 17),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Saved in app-private storage. Hidden from Makaw Home, Media Library, and Search.',
              style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    DownloadService mgr, {
    required List<DownloadItem> active,
    required List<DownloadItem> completed,
  }) {
    final totalSpeed = active.fold<int>(0, (s, d) => s + d.speed.round());
    final accent = isPrivate ? const Color(0xFFA78BFA) : const Color(0xFFFB923C);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      color: const Color(0xFF1E293B),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: accent.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
            child: Icon(isPrivate ? Icons.lock_outline_rounded : Icons.download, color: accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (active.isNotEmpty)
                  Text('${active.length} active${totalSpeed > 0 ? '  •  ${_fmtSpeed(totalSpeed)}' : ''}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)))
                else
                  Text(isPrivate ? 'Private downloads' : 'All downloads',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
              ],
            ),
          ),
          if (completed.isNotEmpty)
            TextButton(
              onPressed: () => mgr.clearCompleted(isPrivate: isPrivate),
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: const Size(0, 28)),
              child: const Text('Clear completed history', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isPrivate ? Icons.lock_outline_rounded : Icons.cloud_download_outlined,
            size: 56,
            color: const Color(0xFF475569),
          ),
          const SizedBox(height: 14),
          Text(
            isPrivate ? 'No private downloads' : 'No downloads',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 15),
          ),
          const SizedBox(height: 6),
          Text(
            isPrivate
                ? 'Files downloaded in Incognito stay in app-private storage'
                : 'Downloads appear here when you download files',
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
      child: Text(label, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
    );
  }

  Widget _buildDownloadItem(BuildContext context, DownloadItem item, DownloadService mgr) {
    final canOpen = item.state == DownloadState.completed && item.savePath != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: canOpen ? () => onOpenDownload(item.url, item.filename, item.savePath) : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF334155), width: 0.5),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                _buildStateIcon(item),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(item.filename,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 3),
                      if (item.state == DownloadState.downloading) ...[
                        Row(children: [
                          Text('${(item.progress * 100).toStringAsFixed(0)}%',
                            style: const TextStyle(color: Color(0xFFFB923C), fontSize: 11, fontWeight: FontWeight.w600)),
                          const SizedBox(width: 8),
                          if (item.totalBytes > 0)
                            Text('${item.receivedStr} / ${item.sizeStr}',
                              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                          if (item.speed > 0) ...[
                            const SizedBox(width: 8),
                            Text(item.speedStr, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10)),
                          ],
                        ]),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: item.progress,
                            backgroundColor: const Color(0xFF334155),
                            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFB923C)),
                            minHeight: 4,
                          ),
                        ),
                      ] else if (item.state == DownloadState.queued) ...[
                        const Text('Waiting...', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                      ] else if (item.state == DownloadState.paused) ...[
                        const Text('Paused', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 11)),
                      ] else if (item.state == DownloadState.completed) ...[
                        Row(children: [
                          Text(item.sizeStr, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                          if (item.completedAt != null) ...[
                            const SizedBox(width: 8),
                            Text(_formatDate(item.completedAt!), style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11)),
                          ],
                        ]),
                      ] else if (item.state == DownloadState.failed) ...[
                        Text(item.error ?? 'Failed', style: const TextStyle(color: Color(0xFFEF4444), fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildActionButton(context, item, mgr),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStateIcon(DownloadItem item) {
    switch (item.state) {
      case DownloadState.downloading:
        return SizedBox(
          width: 40, height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(width: 40, height: 40,
                child: CircularProgressIndicator(
                  value: item.progress,
                  strokeWidth: 3,
                  backgroundColor: const Color(0xFF334155),
                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFB923C)),
                ),
              ),
              const Icon(Icons.cloud_download, color: Color(0xFFFB923C), size: 18),
            ],
          ),
        );
      case DownloadState.queued:
        return Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: const Color(0xFF334155), borderRadius: BorderRadius.circular(20)),
          child: const Icon(Icons.hourglass_empty, color: Color(0xFF94A3B8), size: 20),
        );
      case DownloadState.paused:
        return Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: const Color(0xFF334155), borderRadius: BorderRadius.circular(20)),
          child: const Icon(Icons.pause_circle_outline, color: Color(0xFFF59E0B), size: 20),
        );
      case DownloadState.completed:
        return Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: const Color(0xFF166534), borderRadius: BorderRadius.circular(20)),
          child: const Icon(Icons.check_circle, color: Color(0xFF22C55E), size: 22),
        );
      case DownloadState.failed:
        return Container(
          width: 40, height: 40,
          decoration: BoxDecoration(color: const Color(0xFF7F1D1D), borderRadius: BorderRadius.circular(20)),
          child: const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 20),
        );
    }
  }

  Widget _buildActionButton(BuildContext context, DownloadItem item, DownloadService mgr) {
    switch (item.state) {
      case DownloadState.downloading:
        return _smallBtn(Icons.pause, 'Pause', () => mgr.pause(item));
      case DownloadState.queued:
        return _smallBtn(Icons.close, 'Cancel download', () => mgr.cancel(item));
      case DownloadState.paused:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _smallBtn(Icons.play_arrow, 'Resume', () => mgr.resume(item)),
            const SizedBox(width: 4),
            _smallBtn(Icons.close, 'Cancel download', () => mgr.cancel(item)),
          ],
        );
      case DownloadState.completed:
        if (isPrivate) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onExportPrivate != null) ...[
                _smallBtn(Icons.drive_file_move_outlined, 'Export copy to device', () => onExportPrivate!(item)),
                const SizedBox(width: 4),
              ],
              _smallBtn(Icons.delete_outline_rounded, 'Delete private file', () => mgr.deletePrivateFile(item)),
            ],
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _smallBtn(Icons.folder_open, 'Open location', () => onOpenLocation(item.url, item.filename, item.savePath)),
            const SizedBox(width: 4),
            _smallBtn(Icons.clear, 'Remove from history (keep file)', () => mgr.removeFromHistory(item)),
          ],
        );
      case DownloadState.failed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _smallBtn(Icons.refresh, 'Retry', () => mgr.retry(item)),
            const SizedBox(width: 4),
            _smallBtn(Icons.clear, 'Remove from history', () => mgr.removeFromHistory(item)),
          ],
        );
    }
  }

  Widget _smallBtn(IconData icon, String tooltip, VoidCallback? onPressed) {
    return SizedBox(
      width: 48, height: 48,
      child: IconButton(
        icon: Icon(icon, size: 16, color: const Color(0xFF94A3B8)),
        onPressed: onPressed,
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${dt.month}/${dt.day} ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _fmtSpeed(int bytesPerSec) {
    if (bytesPerSec < 1024) return '$bytesPerSec B/s';
    if (bytesPerSec < 1048576) return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
    return '${(bytesPerSec / 1048576).toStringAsFixed(1)} MB/s';
  }
}
