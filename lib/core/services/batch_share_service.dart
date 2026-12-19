import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../features/documents/data/services/archive_service.dart';

/// Shared batch-share actions used by File Explorer, Folio and Lounge tools.
///
/// One sheet offers the same three outcomes everywhere: share individual
/// files, share a ZIP bundle (folders included), or copy the selected paths.
class BatchShareService {
  BatchShareService._();

  static List<String> existingPaths(Iterable<String> paths) {
    final seen = <String>{};
    final result = <String>[];
    for (final path in paths) {
      final trimmed = path.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      if (FileSystemEntity.typeSync(trimmed, followLinks: false) ==
          FileSystemEntityType.notFound) {
        continue;
      }
      result.add(trimmed);
    }
    return result;
  }

  /// Regular files can be handed to the system share sheet directly; folders
  /// are only shareable through [createZipBundle].
  static List<String> filesForDirectShare(Iterable<String> paths) => [
        for (final path in paths)
          if (FileSystemEntity.isFileSync(path)) path,
      ];

  static String pathsToClipboardText(Iterable<String> paths) =>
      paths.where((path) => path.trim().isNotEmpty).join('\n');

  static Future<String?> createZipBundle({
    required List<String> sourcePaths,
    String prefix = 'makaw_batch',
    String? outputDirectory,
  }) async {
    final existing = existingPaths(sourcePaths);
    if (existing.isEmpty) return null;
    final dir = outputDirectory ??
        (await getTemporaryDirectory()).path;
    final safePrefix = prefix.trim().isEmpty ? 'makaw_batch' : prefix.trim();
    final outZip = p.join(
      dir,
      '${safePrefix}_${DateTime.now().millisecondsSinceEpoch}.zip',
    );
    final res = await ArchiveService.createZip(
      sourcePaths: existing,
      outputZipPath: outZip,
    );
    return res.success ? outZip : null;
  }

  static Future<bool> shareFiles(
    List<String> paths, {
    String? text,
  }) async {
    final files = filesForDirectShare(paths);
    if (files.isEmpty) return false;
    try {
      await Share.shareXFiles(files.map((path) => XFile(path)).toList(),
          text: text);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareZip(
    List<String> paths, {
    String prefix = 'makaw_batch',
    String? text,
  }) async {
    try {
      final zipPath = await createZipBundle(sourcePaths: paths, prefix: prefix);
      if (zipPath == null) return false;
      await Share.shareXFiles([XFile(zipPath)], text: text);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> copyPaths(List<String> paths) async {
    await Clipboard.setData(
      ClipboardData(text: pathsToClipboardText(paths)),
    );
  }

  static Future<void> showSheet(
    BuildContext context, {
    required List<String> paths,
    String zipPrefix = 'makaw_batch',
    String? text,
  }) async {
    final existing = existingPaths(paths);
    if (existing.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('No files selected to share')),
      );
      return;
    }
    final files = filesForDirectShare(existing);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final colors = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.ios_share_rounded, color: colors.primary),
              title: Text(
                'Share ${existing.length} '
                'item${existing.length == 1 ? '' : 's'}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('Share files'),
              subtitle: Text(
                files.isEmpty
                    ? 'Folders are included when sharing as ZIP'
                    : '${files.length} file${files.length == 1 ? '' : 's'}',
              ),
              enabled: files.isNotEmpty,
              onTap: files.isEmpty
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      final ok = await shareFiles(files, text: text);
                      if (!ok) {
                        messenger?.showSnackBar(
                          const SnackBar(
                            content: Text('Unable to share files'),
                          ),
                        );
                      }
                    },
            ),
            ListTile(
              leading: const Icon(Icons.folder_zip_outlined),
              title: const Text('Share as ZIP'),
              subtitle: const Text('Compress selection into one archive'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ok = await shareZip(
                  existing,
                  prefix: zipPrefix,
                  text: text,
                );
                if (!ok) {
                  messenger?.showSnackBar(
                    const SnackBar(
                      content: Text('Unable to create ZIP for sharing'),
                    ),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_rounded),
              title: const Text('Copy file paths'),
              subtitle: Text(
                '${existing.length} path${existing.length == 1 ? '' : 's'} to clipboard',
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                await copyPaths(existing);
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text(
                      'Copied ${existing.length} path'
                      '${existing.length == 1 ? '' : 's'}',
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
