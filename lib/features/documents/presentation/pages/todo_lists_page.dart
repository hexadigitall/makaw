import 'package:flutter/material.dart';

import '../../../../core/theme/makaw_theme.dart';
import '../../data/services/todo_list_service.dart';

/// Folio Todo Lists: multiple named checklists with full item CRUD,
/// persisted as JSON by [TodoListService]. Overview lists every list;
/// tapping one opens its tasks with inline add/toggle/rename/delete.
class TodoListsPage extends StatefulWidget {
  final TodoListService? service;

  const TodoListsPage({super.key, this.service});

  @override
  State<TodoListsPage> createState() => _TodoListsPageState();
}

class _TodoListsPageState extends State<TodoListsPage> {
  late final TodoListService _svc;
  late final bool _ownsService;
  String? _selectedListId;
  final TextEditingController _itemCtrl = TextEditingController();

  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _svc = widget.service ?? TodoListService();
    _svc.addListener(_onServiceChanged);
    _svc.load();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _svc.removeListener(_onServiceChanged);
    if (_ownsService) _svc.dispose();
    _itemCtrl.dispose();
    super.dispose();
  }

  TodoList? get _selected {
    final id = _selectedListId;
    if (id == null) return null;
    return _svc.listById(id);
  }

  Future<String?> _promptName({
    required String title,
    required String hint,
    String confirmLabel = 'Save',
    String initial = '',
  }) async {
    final ctrl = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: _c.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: _c.textMuted),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    // Not disposed: the dialog exit animation still builds with this
    // controller after the future completes.
    return result;
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _c.popupBg,
        title: Text(title, style: TextStyle(color: _c.textPrimary, fontSize: 16)),
        content: Text(message, style: TextStyle(color: _c.textMuted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _createList() async {
    final name = await _promptName(
      title: 'New Todo List',
      hint: 'e.g. Groceries, Study plan',
      confirmLabel: 'Create',
    );
    if (name == null || !mounted) return;
    final list = _svc.createList(name);
    setState(() => _selectedListId = list.id);
  }

  Future<void> _renameList(TodoList list) async {
    final name = await _promptName(
      title: 'Rename List',
      hint: 'List name',
      initial: list.title,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _svc.renameList(list.id, name);
  }

  Future<void> _deleteList(TodoList list) async {
    final ok = await _confirm(
      title: 'Delete this list?',
      message: '"${list.title}" and its ${list.totalCount} task(s) will be removed.',
      confirmLabel: 'Delete',
    );
    if (!ok || !mounted) return;
    await _svc.deleteList(list.id);
    if (_selectedListId == list.id) {
      setState(() => _selectedListId = null);
    }
  }

  void _addFromField() {
    final list = _selected;
    final text = _itemCtrl.text.trim();
    if (list == null || text.isEmpty) return;
    _svc.addItem(list.id, text);
    _itemCtrl.clear();
  }

  Future<void> _renameItem(TodoList list, TodoItem item) async {
    final name = await _promptName(
      title: 'Rename Task',
      hint: 'Task',
      initial: item.title,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _svc.renameItem(list.id, item.id, name);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return PopScope(
      canPop: selected == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && selected != null) {
          setState(() => _selectedListId = null);
        }
      },
      child: Scaffold(
        backgroundColor: _c.bg,
        appBar: AppBar(
          backgroundColor: _c.surface,
          elevation: 0,
          leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: _c.textPrimary),
            tooltip: 'Back',
            onPressed: () {
              if (selected != null) {
                setState(() => _selectedListId = null);
              } else {
                Navigator.of(context).maybePop();
              }
            },
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                selected?.title ?? 'Todo Lists',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: _c.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700),
              ),
              Text(
                selected == null
                    ? 'Folio checklists'
                    : '${selected.doneCount} of ${selected.totalCount} done',
                style: TextStyle(color: _c.textMuted, fontSize: 11),
              ),
            ],
          ),
        ),
        floatingActionButton: selected == null
            ? FloatingActionButton.extended(
                key: const Key('todo-new-list-fab'),
                onPressed: _createList,
                icon: const Icon(Icons.add_rounded),
                label: const Text('New list'),
              )
            : null,
        body: !_svc.isLoaded
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : selected == null
                ? _buildOverview()
                : _buildDetail(selected),
      ),
    );
  }

  Widget _buildOverview() {
    if (_svc.lists.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.checklist_rounded, color: _c.textMuted, size: 48),
              const SizedBox(height: 12),
              Text('No todo lists yet',
                  style: TextStyle(
                      color: _c.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('Tap New list to create your first checklist.',
                  style: TextStyle(color: _c.textMuted, fontSize: 12)),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _svc.lists.length,
      itemBuilder: (_, i) => _buildListRow(_svc.lists[i]),
    );
  }

  Widget _buildListRow(TodoList list) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _c.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: _c.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: () => setState(() => _selectedListId = list.id),
          leading: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: const Color(0xFF818CF8).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.checklist_rounded,
                color: Color(0xFF818CF8), size: 22),
          ),
          title: Text(list.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: _c.textPrimary, fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${list.doneCount} of ${list.totalCount} done · ${list.openCount} open',
                style: TextStyle(color: _c.textMuted, fontSize: 11),
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: list.progress,
                  minHeight: 4,
                  backgroundColor: _c.border,
                  color: const Color(0xFF818CF8),
                ),
              ),
            ],
          ),
          trailing: PopupMenuButton<String>(
            color: _c.popupBg,
            tooltip: 'List actions',
            onSelected: (value) {
              if (value == 'rename') _renameList(list);
              if (value == 'delete') _deleteList(list);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'rename',
                  child: Text('Rename list',
                      style: TextStyle(color: _c.textPrimary))),
              const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete list',
                      style: TextStyle(color: Colors.redAccent))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetail(TodoList list) {
    return Column(
      children: [
        Expanded(
          child: list.items.isEmpty
              ? Center(
                  child: Text('No tasks yet. Add your first one below.',
                      style: TextStyle(color: _c.textMuted, fontSize: 13)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: list.items.length,
                  itemBuilder: (_, i) => _buildItemRow(list, list.items[i]),
                ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: _c.surface,
              border: Border(top: BorderSide(color: _c.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('todo-add-field'),
                    controller: _itemCtrl,
                    style: TextStyle(color: _c.textPrimary, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Add a task…',
                      hintStyle: TextStyle(color: _c.textMuted),
                      filled: true,
                      fillColor: _c.surfaceAlt,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (_) => _addFromField(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('todo-add-button'),
                  onPressed: _addFromField,
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('Add'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildItemRow(TodoList list, TodoItem item) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: _c.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: _c.borderStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Checkbox(
              value: item.done,
              onChanged: (_) => _svc.toggleItem(list.id, item.id),
            ),
            Expanded(
              child: InkWell(
                onTap: () => _renameItem(list, item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    item.title,
                    style: TextStyle(
                      color: item.done ? _c.textMuted : _c.textPrimary,
                      fontSize: 14,
                      decoration:
                          item.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              icon: Icon(Icons.delete_outline_rounded,
                  color: _c.textMuted, size: 20),
              tooltip: 'Delete task',
              onPressed: () => _svc.deleteItem(list.id, item.id),
            ),
          ],
        ),
      ),
    );
  }
}
