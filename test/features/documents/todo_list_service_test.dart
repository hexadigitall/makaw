import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/documents/data/services/todo_list_service.dart';

Future<void> _waitForStore(Directory dir, String needle) async {
  final file = File('${dir.path}${Platform.pathSeparator}folio_todos.json');
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (DateTime.now().isBefore(deadline)) {
    if (file.existsSync() && file.readAsStringSync().contains(needle)) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  fail('Timed out waiting for todo store to contain: $needle');
}

void main() {
  late Directory root;
  late TodoListService svc;

  setUp(() {
    root = Directory.systemTemp.createTempSync('makaw_todos_');
    svc = TodoListService(directory: root);
  });

  tearDown(() {
    svc.dispose();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('missing store loads as an empty list', () async {
    await svc.load();
    expect(svc.isLoaded, isTrue);
    expect(svc.lists, isEmpty);
  });

  test('list CRUD: create, rename, delete', () async {
    await svc.load();
    final blank = svc.createList('   ');
    expect(blank.title, 'Untitled list');

    final list = svc.createList('Groceries');
    expect(svc.lists.map((l) => l.title), containsAll(['Groceries', 'Untitled list']));

    await svc.renameList(list.id, 'Weekly groceries');
    expect(svc.listById(list.id)!.title, 'Weekly groceries');

    await svc.renameList(list.id, '   ');
    expect(svc.listById(list.id)!.title, 'Weekly groceries');

    await svc.deleteList(blank.id);
    expect(svc.listById(blank.id), isNull);
    expect(svc.lists.length, 1);
  });

  test('item CRUD: add, toggle, rename, delete with progress counts', () async {
    await svc.load();
    final list = svc.createList('Study plan');
    final first = svc.addItem(list.id, 'Read chapter 1')!;
    final second = svc.addItem(list.id, 'Solve exercises')!;

    expect(list.totalCount, 2);
    expect(list.doneCount, 0);
    expect(list.openCount, 2);
    expect(list.progress, 0.0);

    await svc.toggleItem(list.id, first.id);
    expect(list.doneCount, 1);
    expect(list.progress, closeTo(0.5, 0.001));
    expect(first.done, isTrue);
    expect(first.completedAtMs, isNotNull);

    await svc.toggleItem(list.id, first.id);
    expect(first.done, isFalse);
    expect(first.completedAtMs, isNull);

    await svc.renameItem(list.id, second.id, 'Solve chapter exercises');
    expect(second.title, 'Solve chapter exercises');

    await svc.deleteItem(list.id, second.id);
    expect(list.items.map((i) => i.id), [first.id]);

    expect(svc.addItem(list.id, '   '), isNull);
    expect(svc.addItem('missing-list', 'Nope'), isNull);
  });

  test('moveItem reorders and clamps indexes', () async {
    await svc.load();
    final list = svc.createList('Order');
    final a = svc.addItem(list.id, 'A')!;
    svc.addItem(list.id, 'B');
    svc.addItem(list.id, 'C');

    await svc.moveItem(list.id, a.id, 2);
    expect(list.items.map((i) => i.title), ['B', 'C', 'A']);

    await svc.moveItem(list.id, a.id, 99);
    expect(list.items.map((i) => i.title), ['B', 'C', 'A']);

    await svc.moveItem(list.id, a.id, -5);
    expect(list.items.map((i) => i.title), ['A', 'B', 'C']);
  });

  test('persists to JSON and round-trips through a fresh service', () async {
    await svc.load();
    final list = svc.createList('Trip packing');
    final item = svc.addItem(list.id, 'Passport')!;
    svc.addItem(list.id, 'Charger');
    await svc.toggleItem(list.id, item.id);
    await _waitForStore(root, '"done":true');

    final reloaded = TodoListService(directory: root);
    addTearDown(reloaded.dispose);
    await reloaded.load();

    expect(reloaded.lists.length, 1);
    final loaded = reloaded.lists.single;
    expect(loaded.title, 'Trip packing');
    expect(loaded.items.map((i) => i.title), ['Passport', 'Charger']);
    expect(loaded.items.first.done, isTrue);
    expect(loaded.doneCount, 1);
  });

  test('corrupt store loads empty without throwing', () async {
    File('${root.path}${Platform.pathSeparator}folio_todos.json')
        .writeAsStringSync('this is not json{{{');
    await svc.load();
    expect(svc.lists, isEmpty);
    expect(svc.isLoaded, isTrue);
  });

  test('malformed entries are skipped, valid ones survive', () async {
    File('${root.path}${Platform.pathSeparator}folio_todos.json').writeAsStringSync(
      '{"version":1,"lists":[{"id":"","title":"no id","items":[]},'
      '{"id":"ok-1","title":"Kept","createdAtMs":1,"updatedAtMs":2,'
      '"items":[{"id":"i1","title":"Task","done":true,"createdAtMs":3}]}]}',
    );
    await svc.load();
    expect(svc.lists.length, 1);
    expect(svc.lists.single.title, 'Kept');
    expect(svc.lists.single.items.single.done, isTrue);
  });
}
