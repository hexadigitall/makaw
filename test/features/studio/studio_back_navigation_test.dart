import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/studio/data/studio_project.dart';
import 'package:makaw/features/studio/data/terminal_engine.dart';
import 'package:makaw/features/studio/presentation/pages/makaw_ide_workspace.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

const _firstBefore = 'function first() {\r\n\treturn 1;\r\n}\r\n';
const _firstDraft = 'function first() {\r\n\treturn 42;\r\n}\r\n';
const _secondBefore = 'Notes before editing\n';
const _secondDraft = 'A different draft — notes\n';
const _bom = [0xef, 0xbb, 0xbf];
const _firstName = 'App.jsx';
const _secondName = 'notes.txt';

class _NoProcessEngine extends MakawTerminalEngine {
  int starts = 0;

  @override
  void startSession({
    String workingDirectory = '',
    String? executable,
    List<String> arguments = const [],
  }) {
    starts++;
    terminal.write('Studio shell fixture\r\n');
  }
}

class _FolderPickerFixture extends FilePicker {
  _FolderPickerFixture(this.path);

  final String path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async => path;
}

class _ProjectFixture {
  _ProjectFixture() {
    addTearDown(() => directory.deleteSync(recursive: true));
    first = file(_firstName)
      ..writeAsBytesSync([..._bom, ...utf8.encode(_firstBefore)]);
    second = file(_secondName)..writeAsStringSync(_secondBefore);
  }

  final directory = Directory.systemTemp.createTempSync('nav0_studio_');
  final engine = _NoProcessEngine();
  late final File first;
  late final File second;

  File file(String name) => File(p.join(directory.path, name));

  void expectInitialBytes() {
    expect(first.readAsBytesSync(), [..._bom, ...utf8.encode(_firstBefore)]);
    expect(second.readAsBytesSync(), utf8.encode(_secondBefore));
  }
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  // Directory scanning uses an isolate and saving uses real filesystem I/O.
  await tester.runAsync(() async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 5)) {
      await tester.pump(const Duration(milliseconds: 16));
      if (ready()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  expect(ready(), isTrue, reason: 'Studio did not reach the expected state');
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _openStudio(WidgetTester tester, _ProjectFixture fixture) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 850);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (home) => TextButton(
                onPressed:
                    () => Navigator.of(home).push(
                      MaterialPageRoute<void>(
                        builder:
                            (projects) => Scaffold(
                              appBar: AppBar(
                                title: const Text('Project list fixture'),
                              ),
                              body: TextButton(
                                onPressed:
                                    () => Navigator.of(projects).push(
                                      MaterialPageRoute<void>(
                                        builder:
                                            (_) => MakawIdeWorkspace(
                                              project: StudioProject(
                                                fixture.directory,
                                              ),
                                              createTerminalEngine:
                                                  () => fixture.engine,
                                            ),
                                      ),
                                    ),
                                child: const Text('Open Studio'),
                              ),
                            ),
                      ),
                    ),
                child: const Text('Home fixture'),
              ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Home fixture'));
  await _tap(tester, find.text('Open Studio'));
  await _waitFor(tester, () => find.byType(CodeField).evaluate().isNotEmpty);
  expect(_codeField(tester).controller.fullText, _firstBefore);
}

CodeField _codeField(WidgetTester tester) =>
    tester.widget<CodeField>(find.byType(CodeField));

Future<void> _edit(WidgetTester tester, String text) async {
  final editor = find.byType(EditableText);
  await tester.showKeyboard(editor);
  final controller = _codeField(tester).controller;
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
  await tester.enterText(editor, text);
  await tester.pumpAndSettle();
  expect(_codeField(tester).controller.fullText, text);
}

Future<void> _openFromDrawer(WidgetTester tester, String name) async {
  await _tap(tester, find.byTooltip('Project files'));
  await _tap(
    tester,
    find.descendant(of: find.byType(Drawer), matching: find.text(name)),
  );
  expect(find.text('EXPLORER'), findsNothing);
}

Future<void> _back(WidgetTester tester, {required bool system}) async {
  if (system) {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  } else {
    await _tap(tester, find.byTooltip('Back'));
  }
}

Finder get _workspace => find.byType(MakawIdeWorkspace);
Finder get _origin => find.text('Project list fixture');
Finder get _unsaved => find.text('Unsaved changes');
Finder get _saveButton => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == 'Save file',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  for (final system in [true, false]) {
    final input = system ? 'System' : 'Toolbar';
    testWidgets('$input Back unwinds Studio panels and saves the right bytes', (
      tester,
    ) async {
      final fixture = _ProjectFixture();
      await _openStudio(tester, fixture);
      final firstController = _codeField(tester).controller;
      await _edit(tester, _firstDraft);
      await _openFromDrawer(tester, _secondName);
      expect(_codeField(tester).controller, isNot(same(firstController)));
      await _edit(tester, _secondDraft);
      fixture.expectInitialBytes();
      await _tap(tester, find.text(_firstName));
      expect(_codeField(tester).controller, same(firstController));
      expect(firstController.fullText, _firstDraft);

      if (system) {
        await _tap(tester, find.text('Terminal'));
        expect(find.byType(TerminalView), findsOneWidget);
        await _tap(tester, find.byTooltip('Project files'));
        expect(find.text('EXPLORER'), findsOneWidget);
        await _back(tester, system: true);
        expect(find.text('EXPLORER'), findsNothing);
        expect(find.byType(TerminalView), findsOneWidget);
        await _back(tester, system: true);
        expect(find.byType(TerminalView), findsNothing);
        expect(fixture.engine.starts, 1);
        expect(
          fixture.engine.terminal.buffer.getText(),
          contains('Studio shell fixture'),
        );
      } else {
        await _tap(tester, find.text('Preview'));
        expect(find.text('Preview Server Offline'), findsOneWidget);
        await _back(tester, system: false);
        expect(find.text('Preview Server Offline'), findsNothing);
      }
      expect(_unsaved, findsNothing);
      expect(_workspace, findsOneWidget);
      expect(_origin, findsNothing);
      expect(_codeField(tester).controller.fullText, _firstDraft);

      await _back(tester, system: system);
      expect(_unsaved, findsOneWidget);
      if (system) {
        // System Back dismisses the confirmation rather than leaving Studio.
        await _back(tester, system: true);
      } else {
        await _tap(tester, find.text('Cancel'));
      }
      expect(_unsaved, findsNothing);
      expect(_workspace, findsOneWidget);
      fixture.expectInitialBytes();
      await _tap(tester, find.text(_secondName));
      expect(_codeField(tester).controller.fullText, _secondDraft);
      await _back(tester, system: system);
      await tester.tap(find.text('Save all'));
      await _waitFor(tester, () => _origin.evaluate().isNotEmpty);
      expect(find.text('Home fixture'), findsNothing);
      expect(fixture.first.readAsBytesSync(), [
        ..._bom,
        ...utf8.encode(_firstDraft),
      ]);
      expect(fixture.second.readAsBytesSync(), utf8.encode(_secondDraft));
    });
  }

  testWidgets('A failed batch save leaves Studio open with the failed draft', (
    tester,
  ) async {
    final fixture = _ProjectFixture();
    await _openStudio(tester, fixture);
    await _edit(tester, _firstDraft);
    await _openFromDrawer(tester, _secondName);
    await _edit(tester, _secondDraft);
    fixture.second.deleteSync();
    final blocked = Directory(fixture.second.path)..createSync();

    await _back(tester, system: true);
    await tester.tap(find.text('Save all'));
    final error = find.textContaining('Could not save notes.txt.');
    await _waitFor(tester, () => error.evaluate().isNotEmpty);
    expect(_workspace, findsOneWidget);
    expect(_origin, findsNothing);
    expect(fixture.first.readAsBytesSync(), [
      ..._bom,
      ...utf8.encode(_firstDraft),
    ]);
    expect(blocked.existsSync(), isTrue);
    expect(_codeField(tester).controller.fullText, _secondDraft);

    await _back(tester, system: false);
    expect(
      find.text('Save changes to notes.txt before you close Studio?'),
      findsOneWidget,
    );
    await _tap(tester, find.text('Discard'));
    expect(_origin, findsOneWidget);
    expect(blocked.existsSync(), isTrue);
  });

  testWidgets('Closing an inactive dirty tab writes only that tab on Save', (
    tester,
  ) async {
    final fixture = _ProjectFixture();
    await _openStudio(tester, fixture);
    await _edit(tester, _firstDraft);
    await _openFromDrawer(tester, _secondName);
    await _edit(tester, _secondDraft);
    await _tap(tester, find.byTooltip('Close App.jsx'));
    expect(
      find.text('Save changes to App.jsx before you close this tab?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save'));
    await _waitFor(tester, () => find.text(_firstName).evaluate().isEmpty);
    expect(fixture.first.readAsBytesSync(), [
      ..._bom,
      ...utf8.encode(_firstDraft),
    ]);
    expect(fixture.second.readAsStringSync(), _secondBefore);
    expect(_codeField(tester).controller.fullText, _secondDraft);

    await tester.tap(find.byTooltip('Save file'));
    await _waitFor(tester, () => find.text('Saved').evaluate().isNotEmpty);
    expect(fixture.second.readAsStringSync(), _secondDraft);
    await _back(tester, system: false);
    expect(_origin, findsOneWidget);
    expect(_unsaved, findsNothing);
  });

  testWidgets(
    'Studio detects a changed on-disk revision without overwriting it',
    (tester) async {
      final fixture = _ProjectFixture();
      await _openStudio(tester, fixture);
      await _openFromDrawer(tester, _secondName);
      await _edit(tester, _secondDraft);
      const outside = 'Outside disk change!\n';
      expect(utf8.encode(outside).length, utf8.encode(_secondBefore).length);
      fixture.second.writeAsStringSync(outside);

      await tester.tap(find.byTooltip('Save file'));
      final error = find.textContaining('notes.txt changed on disk.');
      await _waitFor(tester, () => error.evaluate().isNotEmpty);
      expect(_codeField(tester).controller.fullText, _secondDraft);
      expect(fixture.second.readAsStringSync(), outside);
      await _back(tester, system: true);
      expect(_unsaved, findsOneWidget);
      await _tap(tester, find.text('Discard'));
      expect(_origin, findsOneWidget);
      expect(fixture.second.readAsStringSync(), outside);
    },
  );

  testWidgets('Folder switch prompts before replacing the active project', (
    tester,
  ) async {
    final fixture = _ProjectFixture();
    await _openStudio(tester, fixture);
    await _edit(tester, _firstDraft);
    final next = Directory.systemTemp.createTempSync('nav0_project_');
    addTearDown(() => next.deleteSync(recursive: true));
    final replacement = File(p.join(next.path, 'next.txt'))
      ..writeAsStringSync('Second project fixture');
    FilePicker? originalPicker;
    try {
      originalPicker = FilePicker.platform;
    } catch (_) {
      // A host test may have no platform picker registered in this isolate.
    }
    final savedPicker = originalPicker;
    if (savedPicker != null) {
      addTearDown(() => FilePicker.platform = savedPicker);
    }
    FilePicker.platform = _FolderPickerFixture(next.path);

    Future<void> askToSwitch() async {
      await _tap(tester, find.byTooltip('Project files'));
      await _tap(tester, find.byTooltip('Open project folder'));
      expect(
        find.text('Save changes to App.jsx before you switch folders?'),
        findsOneWidget,
      );
    }

    await askToSwitch();
    await _tap(tester, find.text('Cancel'));
    expect(_codeField(tester).controller.fullText, _firstDraft);
    fixture.expectInitialBytes();
    expect(fixture.engine.starts, 1);

    await askToSwitch();
    await tester.tap(find.text('Discard'));
    await _waitFor(
      tester,
      () => find.text('Opened ${p.basename(next.path)}').evaluate().isNotEmpty,
    );
    expect(_codeField(tester).controller.fullText, 'Second project fixture');
    expect(replacement.readAsStringSync(), 'Second project fixture');
    expect(fixture.engine.starts, 2);
    expect(find.text(_firstName), findsNothing);
    fixture.expectInitialBytes();
    await _back(tester, system: false);
    expect(_origin, findsOneWidget);
  });

  testWidgets(
    'Studio excludes sensitive scan results and opens invalid bytes read-only',
    (tester) async {
      final fixture = _ProjectFixture();
      const excluded = [
        'desktop.ini',
        'thumbs.db',
        '.env',
        'client.key',
        'passwords.csv',
      ];
      for (final name in excluded) {
        fixture.file(name).writeAsStringSync('synthetic fixture');
      }
      final binary = fixture.file('unknown.txt')
        ..writeAsBytesSync([0xc0, 0xff, 0x00]);
      await _openStudio(tester, fixture);
      await _tap(tester, find.byTooltip('Project files'));
      for (final name in excluded) {
        expect(find.text(name), findsNothing);
      }
      await _tap(tester, find.text('unknown.txt'));
      expect(_codeField(tester).readOnly, isTrue);
      expect(tester.widget<IconButton>(_saveButton).onPressed, isNull);
      await _back(tester, system: true);
      expect(_origin, findsOneWidget);
      expect(binary.readAsBytesSync(), [0xc0, 0xff, 0x00]);
    },
  );
}
