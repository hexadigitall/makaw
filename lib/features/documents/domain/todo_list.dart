/// Pure-Dart models for Folio Todo Lists (checklists persisted as JSON).
///
/// Kept UI- and IO-free; [TodoListService] owns mutation and persistence.
library;

/// A single checkable task inside a [TodoList].
class TodoItem {
  final String id;
  String title;
  bool done;
  final int createdAtMs;
  int? completedAtMs;

  TodoItem({
    required this.id,
    required this.title,
    this.done = false,
    required this.createdAtMs,
    this.completedAtMs,
  });

  TodoItem copy() => TodoItem(
        id: id,
        title: title,
        done: done,
        createdAtMs: createdAtMs,
        completedAtMs: completedAtMs,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'done': done,
        'createdAtMs': createdAtMs,
        'completedAtMs': completedAtMs,
      };

  factory TodoItem.fromJson(Map<String, dynamic> map) => TodoItem(
        id: map['id']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        done: map['done'] == true,
        createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
        completedAtMs: (map['completedAtMs'] as num?)?.toInt(),
      );
}

/// A named checklist with ordered [items].
class TodoList {
  final String id;
  String title;
  final int createdAtMs;
  int updatedAtMs;
  final List<TodoItem> items;

  TodoList({
    required this.id,
    required this.title,
    required this.createdAtMs,
    required this.updatedAtMs,
    List<TodoItem>? items,
  }) : items = items ?? <TodoItem>[];

  int get totalCount => items.length;
  int get doneCount => items.where((i) => i.done).length;
  int get openCount => totalCount - doneCount;
  double get progress => totalCount == 0 ? 0.0 : doneCount / totalCount;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'items': items.map((i) => i.toJson()).toList(),
      };

  factory TodoList.fromJson(Map<String, dynamic> map) {
    final rawItems = map['items'];
    return TodoList(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? 'Untitled list',
      createdAtMs: (map['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (map['updatedAtMs'] as num?)?.toInt() ?? 0,
      items: rawItems is List
          ? rawItems
              .whereType<Map<String, dynamic>>()
              .map(TodoItem.fromJson)
              .where((i) => i.id.isNotEmpty)
              .toList()
          : <TodoItem>[],
    );
  }
}
