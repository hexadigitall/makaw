import 'package:flutter/material.dart';

import '../../../../core/theme/makaw_theme.dart';

/// Actions offered by the Folio `+` create menu.
enum FolioCreateAction {
  folder,
  document,
  note,
  text,
  tex,
  slides,
  spreadsheet,
  workbook,
  webPage,
  todoLists,
}

class _CreateItem {
  final FolioCreateAction action;
  final IconData icon;
  final Color color;
  final String label;
  final String subtitle;

  const _CreateItem(this.action, this.icon, this.color, this.label, this.subtitle);
}

/// Vertical pill menu shown above the Folio `+` FAB. Pure presentation:
/// the host page owns creation flows via [onSelected].
class FolioCreateMenu extends StatelessWidget {
  final ValueChanged<FolioCreateAction> onSelected;

  const FolioCreateMenu({super.key, required this.onSelected});

  static const _items = <_CreateItem>[
    _CreateItem(
      FolioCreateAction.folder,
      Icons.create_new_folder_outlined,
      Color(0xFFF59E0B),
      'New Folder',
      'Organize library folders',
    ),
    _CreateItem(
      FolioCreateAction.document,
      Icons.description_outlined,
      Color(0xFF60A5FA),
      'Document',
      'Docs · .docx · Opens in Docs Pro',
    ),
    _CreateItem(
      FolioCreateAction.note,
      Icons.edit_note_rounded,
      Color(0xFF10B981),
      'Note (Jot)',
      '.md · Markdown note',
    ),
    _CreateItem(
      FolioCreateAction.text,
      Icons.article_outlined,
      Color(0xFF38BDF8),
      'Text Document',
      '.txt · Plain text',
    ),
    _CreateItem(
      FolioCreateAction.tex,
      Icons.code_rounded,
      Color(0xFF14B8A6),
      'TeX Document',
      '.tex · LaTeX source',
    ),
    _CreateItem(
      FolioCreateAction.slides,
      Icons.slideshow_rounded,
      Color(0xFFF472B6),
      'Slides',
      'Slides · .pptx · Presentation',
    ),
    _CreateItem(
      FolioCreateAction.spreadsheet,
      Icons.table_chart_outlined,
      Color(0xFF22C55E),
      'Spreadsheet (CSV)',
      '.csv · Opens in Sheets',
    ),
    _CreateItem(
      FolioCreateAction.workbook,
      Icons.grid_on_rounded,
      Color(0xFF4ADE80),
      'Sheet',
      'Sheets · .xlsx · Excel workbook',
    ),
    _CreateItem(
      FolioCreateAction.webPage,
      Icons.language_rounded,
      Color(0xFFF97316),
      'Web Page',
      '.html · HTML document',
    ),
    _CreateItem(
      FolioCreateAction.todoLists,
      Icons.checklist_rounded,
      Color(0xFF818CF8),
      'Todo List',
      'Checklists and tasks',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('folio-create-menu'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final item in _items) _buildRow(context, item),
      ],
    );
  }

  Widget _buildRow(BuildContext context, _CreateItem item) {
    final c = MakawColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('folio-create-${item.action.name}'),
          borderRadius: BorderRadius.circular(28),
          onTap: () => onSelected(item.action),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: c.surfaceAlt,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: c.borderStrong),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 10,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.label,
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      item.subtitle,
                      style: TextStyle(color: c.textMuted, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(width: 10),
                CircleAvatar(
                  radius: 16,
                  backgroundColor: item.color,
                  child: Icon(item.icon, size: 17, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
