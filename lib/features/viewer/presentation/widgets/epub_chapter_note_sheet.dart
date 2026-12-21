import 'package:flutter/material.dart';

/// Shows the chapter-note composer bottom sheet.
///
/// Resolves to the trimmed note text, `''` when the user deletes/clears the
/// note, or `null` when cancelled/dismissed.
Future<String?> showEpubChapterNoteSheet(
  BuildContext context, {
  required int chapterNumber,
  required String chapterTitle,
  required String initialText,
  required bool hasExisting,
}) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: const Color(0xFF141826),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _EpubChapterNoteSheet(
      chapterNumber: chapterNumber,
      chapterTitle: chapterTitle,
      initialText: initialText,
      hasExisting: hasExisting,
    ),
  );
}

class _EpubChapterNoteSheet extends StatefulWidget {
  final int chapterNumber;
  final String chapterTitle;
  final String initialText;
  final bool hasExisting;

  const _EpubChapterNoteSheet({
    required this.chapterNumber,
    required this.chapterTitle,
    required this.initialText,
    required this.hasExisting,
  });

  @override
  State<_EpubChapterNoteSheet> createState() => _EpubChapterNoteSheetState();
}

class _EpubChapterNoteSheetState extends State<_EpubChapterNoteSheet> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        16,
        18,
        MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.edit_note_rounded,
                  color: Color(0xFFA78BFA), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Chapter ${widget.chapterNumber} note',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (widget.chapterTitle.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.chapterTitle.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            minLines: 3,
            maxLines: 7,
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
            decoration: InputDecoration(
              hintText: 'Write your chapter note...',
              hintStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: const Color(0xFF1E2438),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (widget.hasExisting)
                TextButton.icon(
                  onPressed: () => Navigator.pop(context, ''),
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: Colors.redAccent, size: 18),
                  label: const Text('Delete',
                      style: TextStyle(color: Colors.redAccent)),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFA78BFA),
                  foregroundColor: Colors.black,
                ),
                onPressed: () => Navigator.pop(context, _ctrl.text.trim()),
                child: const Text('Save Note'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
