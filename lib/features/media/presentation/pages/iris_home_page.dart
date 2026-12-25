import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../../core/brand/makaw_brand.dart';
import '../../../../core/theme/makaw_theme.dart';
import 'iris_editor_page.dart';

/// Iris standalone home (`MakawBrand.gallery` = "Iris").
///
/// Iris is a full tool in its own right — reachable from Home (Apps grid
/// tile + pinnable Quick Action) and from the Lounge photo viewer — not a
/// Lounge sub-screen. This page owns the "start editing" entry points:
/// pick any photo on the device and open it in [IrisEditorPage], or jump
/// to the Lounge library to browse the indexed photo collection. Edits
/// always save as new `*_edited` copies; originals are never overwritten
/// implicitly (explicit overwrite lives in the editor's overflow menu).
class IrisHomePage extends StatelessWidget {
  /// Optional deep-link back to the Lounge library (supplied by the shell
  /// so this page stays navigation-agnostic and host-testable).
  final VoidCallback? onBrowseLounge;

  const IrisHomePage({super.key, this.onBrowseLounge});

  static const _accent = Color(0xFF818CF8);

  Future<void> _openPhoto(BuildContext context) async {
    final result =
        await FilePicker.platform.pickFiles(type: FileType.image);
    if (result == null || result.files.isEmpty) return;
    final path = result.files.first.path;
    if (path == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => IrisEditorPage(filePath: path)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = MakawColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.surface,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              MakawBrand.gallery,
              style: TextStyle(
                color: c.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              MakawBrand.galleryLabel,
              style: TextStyle(color: c.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(
                    color: _accent,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.auto_fix_high_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Iris Photo Editor',
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Crop, adjust, filters, background removal and OCR — '
                  'edits save as new copies next to the original, which '
                  'is never overwritten implicitly.',
                  style: TextStyle(color: c.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('Open a photo'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () => _openPhoto(context),
                  ),
                ),
                if (onBrowseLounge != null) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.video_collection_outlined),
                      label: const Text('Browse photos in Lounge'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.textPrimary,
                        side: BorderSide(color: c.borderStrong),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: onBrowseLounge,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Tools',
            style: TextStyle(
              color: c.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          for (final tool in const [
            (
              Icons.tune_rounded,
              'Adjust',
              'Brightness, exposure, shadows & highlights — live preview'
            ),
            (
              Icons.crop_rounded,
              'Crop & blur',
              'Drag-to-crop, aspect ratios, and region blur'
            ),
            (
              Icons.auto_fix_high_rounded,
              'Filters & presets',
              'Mono, sepia, invert, sharpen, vignette, grain'
            ),
            (
              Icons.person_off_outlined,
              'Remove background',
              'Solid-backdrop removal with fill or portrait blur'
            ),
            (
              Icons.straighten_rounded,
              'Straighten, watermark & resize',
              'Level horizons, brand marks, and downscale'
            ),
            (
              Icons.text_fields_rounded,
              'Extract text (OCR)',
              'Pull photo text out as copyable, savable .txt'
            ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: c.surface,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => _openPhoto(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: _accent.withValues(alpha: 0.16),
                          child: Icon(tool.$1, color: _accent, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tool.$2,
                                style: TextStyle(
                                  color: c.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                tool.$3,
                                style: TextStyle(
                                    color: c.textMuted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded,
                            color: c.textMuted, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
