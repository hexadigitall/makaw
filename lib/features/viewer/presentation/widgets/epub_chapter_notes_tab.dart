import 'package:flutter/material.dart';

/// Notes tab rendered inside the EPUB reader's contents sheet.
///
/// Shows an add/edit action for the current chapter followed by every saved
/// chapter note (sorted by chapter), with jump-to-chapter and delete actions.
class EpubChapterNotesTab extends StatelessWidget {
  final List<String> chapterTitles;
  final Map<int, String> notes;
  final int currentChapterIndex;
  final VoidCallback onAddOrEditCurrent;
  final ValueChanged<int> onJumpToChapter;
  final ValueChanged<int> onDeleteNote;

  const EpubChapterNotesTab({
    super.key,
    required this.chapterTitles,
    required this.notes,
    required this.currentChapterIndex,
    required this.onAddOrEditCurrent,
    required this.onJumpToChapter,
    required this.onDeleteNote,
  });

  @override
  Widget build(BuildContext context) {
    final entries = notes.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final currentNumber = currentChapterIndex + 1;
    final hasCurrentNote = notes.containsKey(currentChapterIndex);

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        ListTile(
          dense: true,
          leading: const Icon(Icons.note_add_rounded,
              color: Color(0xFFA78BFA), size: 20),
          title: Text(
            hasCurrentNote
                ? 'Edit note for Chapter $currentNumber'
                : 'Add note for Chapter $currentNumber',
            style: const TextStyle(color: Colors.white, fontSize: 13.5),
          ),
          onTap: onAddOrEditCurrent,
        ),
        const Divider(color: Color(0xFF283148), height: 1),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Text(
              'No chapter notes yet. Tap "Add note" to write a note for the current chapter; notes are saved per book and chapter.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
                height: 1.35,
              ),
            ),
          )
        else
          for (final entry in entries)
            ListTile(
              leading: const Icon(Icons.edit_note_rounded,
                  color: Color(0xFFA78BFA), size: 20),
              title: Text(
                'Ch ${entry.key + 1} · ${entry.key >= 0 && entry.key < chapterTitles.length ? chapterTitles[entry.key] : 'Chapter ${entry.key + 1}'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              subtitle: Text(
                entry.value.replaceAll(RegExp(r'\s+'), ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline_rounded,
                    color: Color(0xFF94A3B8), size: 19),
                tooltip: 'Delete chapter note',
                onPressed: () => onDeleteNote(entry.key),
              ),
              onTap: () => onJumpToChapter(entry.key),
            ),
      ],
    );
  }
}
