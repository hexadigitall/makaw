import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/core/services/terminal_sessions_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tick = DateTime.utc(2026, 12, 9, 12);

  test('same-tick creates preserve distinct saved tabs and targets', () async {
    final oldId = tick.microsecondsSinceEpoch & 0x7fffffff;
    final saved = TerminalSessionMeta(
      id: oldId,
      name: 'Existing remote tab',
      targetType: 'ssh',
      hostId: 'fixture-host',
      createdAt: tick,
    );
    SharedPreferences.setMockInitialValues({
      'terminal_sessions': jsonEncode([saved.toJson()]),
    });
    final store = TerminalSessionsStore(clock: () => tick);
    final created = await Future.wait([
      store.create('Local A', targetType: 'hybrid', shellId: 'makaw-sh'),
      store.create('Local B', targetType: 'hybrid', shellId: 'makaw-sh'),
    ]);
    final ids = {saved.id, ...created.map((session) => session.id)};
    expect(ids, hasLength(3));
    final reopened = TerminalSessionsStore(clock: () => tick);
    final tabs = await reopened.load();
    expect(tabs.map((session) => session.id), unorderedEquals(ids));
    expect(tabs.singleWhere((session) => session.id == oldId).hostId,
        'fixture-host');
    await reopened.remove(created.first.id);
    final afterRemoval = await TerminalSessionsStore().load();
    expect(afterRemoval.map((session) => session.id),
        unorderedEquals([saved.id, created.last.id]));
  });

  test('a closed id is not immediately reused in the same clock tick',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = TerminalSessionsStore(clock: () => tick);
    final first = await store.create('Closed tab');
    await store.remove(first.id);
    final next = await store.create('Different tab');
    expect(next.id, isNot(first.id));
  });
}
