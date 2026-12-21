import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/todo_list.dart';

export '../../domain/todo_list.dart';

/// Persists Folio Todo Lists as a single JSON file in the app documents
/// `Makaw` folder. All mutations save immediately (atomic tmp+rename) and
/// notify listeners. A missing or corrupt store loads as an empty list.
class TodoListService extends ChangeNotifier {
  TodoListService({
    Directory? directory,
    Future<Directory> Function()? directoryProvider,
  })  : _directory = directory,
        _directoryProvider = directoryProvider;

  final Directory? _directory;
  final Future<Directory> Function()? _directoryProvider;

  final List<TodoList> _lists = [];
  List<TodoList> get lists => List.unmodifiable(_lists);

  bool _loaded = false;
  bool get isLoaded => _loaded;

  int _idSeq = 0;

  String _newId(String prefix) {
    _idSeq++;
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}-$_idSeq';
  }

  Future<Directory> _resolveDir() async {
    if (_directory != null) return _directory;
    if (_directoryProvider != null) return _directoryProvider();
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'Makaw'));
  }

  Future<File> _storeFile() async {
    final dir = await _resolveDir();
    return File(p.join(dir.path, 'folio_todos.json'));
  }

  /// Loads persisted lists. Never throws: corrupt or missing stores start
  /// empty so the UI stays usable.
  Future<void> load() async {
    try {
      final file = await _storeFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        _lists.clear();
        if (decoded is Map<String, dynamic>) {
          final raw = decoded['lists'];
          if (raw is List) {
            for (final entry in raw.whereType<Map<String, dynamic>>()) {
              final list = TodoList.fromJson(entry);
              if (list.id.isNotEmpty) _lists.add(list);
            }
          }
        }
      }
    } catch (_) {
      _lists.clear();
    }
    _sortLists();
    _loaded = true;
    notifyListeners();
  }

  void _sortLists() {
    _lists.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
  }

  TodoList? listById(String id) {
    for (final list in _lists) {
      if (list.id == id) return list;
    }
    return null;
  }

  Future<void> _persistChain = Future<void>.value();

  /// Serializes overlapping persists so rapid mutations cannot interleave
  /// writes to the shared tmp file. The returned future completes with the
  /// caller's own write.
  Future<void> _persist() {
    _persistChain = _persistChain.then((_) => _doPersist());
    return _persistChain;
  }

  Future<void> _doPersist() async {
    try {
      final file = await _storeFile();
      await file.parent.create(recursive: true);
      final payload = jsonEncode({
        'version': 1,
        'lists': _lists.map((l) => l.toJson()).toList(),
      });
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(payload, flush: true);
      try {
        await tmp.rename(file.path);
      } catch (_) {
        await file.writeAsString(payload, flush: true);
        await tmp.delete().catchError((_) => tmp);
      }
    } catch (_) {
      // Persistence is best-effort; in-memory state remains authoritative
      // for this session and the next load retries from disk.
    }
  }

  Future<void> _touch(TodoList list) async {
    list.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _sortLists();
    notifyListeners();
    await _persist();
  }

  // ── List CRUD ─────────────────────────────────────────────────────────────

  TodoList createList(String title) {
    final clean = title.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final list = TodoList(
      id: _newId('list'),
      title: clean.isEmpty ? 'Untitled list' : clean,
      createdAtMs: now,
      updatedAtMs: now,
    );
    _lists.insert(0, list);
    _touch(list);
    return list;
  }

  Future<void> renameList(String listId, String title) async {
    final list = listById(listId);
    final clean = title.trim();
    if (list == null || clean.isEmpty) return;
    list.title = clean;
    await _touch(list);
  }

  Future<void> deleteList(String listId) async {
    _lists.removeWhere((l) => l.id == listId);
    notifyListeners();
    await _persist();
  }

  // ── Item CRUD ─────────────────────────────────────────────────────────────

  TodoItem? addItem(String listId, String title) {
    final list = listById(listId);
    final clean = title.trim();
    if (list == null || clean.isEmpty) return null;
    final item = TodoItem(
      id: _newId('item'),
      title: clean,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    list.items.add(item);
    _touch(list);
    return item;
  }

  TodoItem? _item({required TodoList list, required String itemId}) {
    for (final item in list.items) {
      if (item.id == itemId) return item;
    }
    return null;
  }

  Future<void> toggleItem(String listId, String itemId) async {
    final list = listById(listId);
    if (list == null) return;
    final item = _item(list: list, itemId: itemId);
    if (item == null) return;
    item.done = !item.done;
    item.completedAtMs =
        item.done ? DateTime.now().millisecondsSinceEpoch : null;
    await _touch(list);
  }

  Future<void> renameItem(String listId, String itemId, String title) async {
    final list = listById(listId);
    final clean = title.trim();
    if (list == null || clean.isEmpty) return;
    final item = _item(list: list, itemId: itemId);
    if (item == null) return;
    item.title = clean;
    await _touch(list);
  }

  Future<void> deleteItem(String listId, String itemId) async {
    final list = listById(listId);
    if (list == null) return;
    list.items.removeWhere((i) => i.id == itemId);
    await _touch(list);
  }

  /// Moves [itemId] to [newIndex] (clamped). Returns without changes when
  /// the list or item does not exist.
  Future<void> moveItem(String listId, String itemId, int newIndex) async {
    final list = listById(listId);
    if (list == null) return;
    final from = list.items.indexWhere((i) => i.id == itemId);
    if (from < 0) return;
    final to = newIndex.clamp(0, list.items.length - 1);
    if (from == to) return;
    final item = list.items.removeAt(from);
    list.items.insert(to, item);
    await _touch(list);
  }
}
