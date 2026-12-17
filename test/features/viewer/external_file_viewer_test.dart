import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/viewer/presentation/external_file_viewer.dart';
import 'package:makaw/features/viewer/presentation/pages/spreadsheet_viewer_page.dart';
import 'package:makaw/features/viewer/presentation/pages/text_viewer_page.dart';
import 'package:xml/xml.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.hexadigitall.makaw/external_file');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var finishes = 0;
  setUp(() {
    finishes = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') finishes++;
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('every advertised MIME resolves on the non-launcher Activity', () {
    final manifest = XmlDocument.parse(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final activities = manifest.findAllElements('activity');
    final declared = <String>{};
    for (final activity in activities) {
      for (final filter in activity.findElements('intent-filter')) {
        final actions = filter
            .findElements('action')
            .map((e) => e.getAttribute('android:name'));
        if (actions.contains('android.intent.action.MAIN')) {
          expect(activity.getAttribute('android:name'), '.MainActivity');
        }
        if (!actions.contains('android.intent.action.VIEW')) continue;
        expect(activity.getAttribute('android:name'), '.ExternalFileActivity');
        expect(activity.getAttribute('android:launchMode'), 'standard');
        expect(activity.getAttribute('android:excludeFromRecents'), 'true');
        final data = filter.findElements('data');
        expect(
          data.map((e) => e.getAttribute('android:scheme')),
          containsAll(['file', 'content']),
        );
        declared.addAll(
          data
              .map((e) => e.getAttribute('android:mimeType'))
              .whereType<String>(),
        );
      }
    }
    const types = {
      'application/pdf': AttachmentFormat.pdf,
      'application/epub+zip': AttachmentFormat.epub,
      'application/msword': AttachmentFormat.word,
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
          AttachmentFormat.wordXml,
      'application/vnd.oasis.opendocument.text': AttachmentFormat.openDocument,
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':
          AttachmentFormat.spreadsheet,
      'application/vnd.ms-excel.sheet.macroEnabled.12':
          AttachmentFormat.spreadsheet,
      'application/vnd.ms-excel': AttachmentFormat.spreadsheet,
      'application/vnd.oasis.opendocument.spreadsheet':
          AttachmentFormat.spreadsheet,
      'text/csv': AttachmentFormat.spreadsheet,
      'text/comma-separated-values': AttachmentFormat.spreadsheet,
      'text/tab-separated-values': AttachmentFormat.spreadsheet,
      'application/vnd.openxmlformats-officedocument.presentationml.presentation':
          AttachmentFormat.presentation,
      'application/vnd.openxmlformats-officedocument.presentationml.template':
          AttachmentFormat.presentation,
      'application/vnd.openxmlformats-officedocument.presentationml.slideshow':
          AttachmentFormat.presentation,
      'application/vnd.ms-powerpoint': AttachmentFormat.presentation,
      'application/vnd.oasis.opendocument.presentation':
          AttachmentFormat.presentation,
      'application/rtf': AttachmentFormat.richText,
      'text/rtf': AttachmentFormat.richText,
      'text/plain': AttachmentFormat.plainText,
      'image/*': AttachmentFormat.image,
      'audio/*': AttachmentFormat.audio,
      'video/*': AttachmentFormat.video,
    };
    expect(declared, types.keys.toSet());
    for (final entry in types.entries) {
      expect(
        AttachmentFormat.forMime(entry.key.replaceFirst('*', 'example')),
        entry.value,
      );
    }
    expect(
      AttachmentFormat.forMime('TEXT/PLAIN; charset=utf-8'),
      AttachmentFormat.plainText,
    );
    expect(AttachmentFormat.forMime('image/svg+xml'), AttachmentFormat.svg);
    expect(AttachmentFormat.audio.stagingSuffix, isNull);
    expect(AttachmentFormat.video.stagingSuffix, isNull);
    expect(AttachmentFormat.spreadsheet.stagingSuffix, isNull);
    expect(AttachmentFormat.presentation.stagingSuffix, isNull);
    // The Kotlin stage whitelist must accept every suffix Dart can request.
    final kotlin = File(
      'android/app/src/main/kotlin/com/hexadigitall/makaw/ExternalFileActivity.kt',
    ).readAsStringSync();
    for (final suffix in const [
      'xlsx',
      'xlsm',
      'xltx',
      'xltm',
      'xls',
      'xlt',
      'ods',
      'ots',
      'csv',
      'tsv',
      'pptx',
      'pptm',
      'ppsx',
      'ppsm',
      'potx',
      'potm',
      'odp',
      'otp',
      'fodp',
      'ppt',
    ]) {
      expect(kotlin, contains('"$suffix"'));
    }
  });

  test('spreadsheet staging suffix follows strong MIME types and file names', () {
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'Budget',
      ),
      'xlsx',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'Wrong name.xls',
      ),
      'xlsx',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/vnd.ms-excel',
        'Exported.csv',
      ),
      'csv',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/vnd.ms-excel',
        'Legacy sheet',
      ),
      'xls',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix('text/csv', 'Data.tsv'),
      'tsv',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'text/comma-separated-values',
        'Data.csv',
      ),
      'csv',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'text/csv; charset=utf-8',
        'No extension',
      ),
      'csv',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/vnd.oasis.opendocument.spreadsheet',
        'Ledger.ots',
      ),
      'ots',
    );
    expect(
      AttachmentFormat.spreadsheetStagingSuffix(
        'application/octet-stream',
        'Fallback.ods',
      ),
      'ods',
    );
  });

  test('presentation staging suffix follows strong MIME types and file names', () {
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'Roadmap',
      ),
      'pptx',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'Macro deck.pptm',
      ),
      'pptm',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.openxmlformats-officedocument.presentationml.template',
        'Template',
      ),
      'potx',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.openxmlformats-officedocument.presentationml.slideshow',
        'Show.ppsm',
      ),
      'ppsm',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.ms-powerpoint',
        'Exported.pptx',
      ),
      'pptx',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.ms-powerpoint',
        'Legacy deck',
      ),
      'ppt',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/vnd.oasis.opendocument.presentation',
        'Notes.fodp',
      ),
      'fodp',
    );
    expect(
      AttachmentFormat.presentationStagingSuffix(
        'application/octet-stream',
        'Fallback.odp',
      ),
      'odp',
    );
  });

  testWidgets(
    'spreadsheet delivery stages the real extension and opens a temporary reader',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'describe') {
          return {
            'mime': 'text/csv',
            'uri': 'content://fixture/opaque-sheet',
            'title': 'Quarterly report',
          };
        }
        expect(call.arguments, {'suffix': 'csv'});
        return 'test/fixtures/external-reader.csv';
      });
      await tester.pumpWidget(const ExternalFileViewerApp());
      await tester.pump();
      for (
        var attempt = 0;
        attempt < 60 &&
            (find.byType(SpreadsheetViewerPage).evaluate().isEmpty ||
                find.text('Item').evaluate().isEmpty);
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(SpreadsheetViewerPage), findsOneWidget);
      expect(find.text('Item'), findsOneWidget);
      final page = tester.widget<SpreadsheetViewerPage>(
        find.byType(SpreadsheetViewerPage),
      );
      expect(page.title, 'Quarterly report');
      expect(page.temporary, isTrue);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pump();
      expect(finishes, 1);
      expect(calls, ['describe', 'stage']);
    },
  );

  testWidgets(
    'chooser delivery opens a single reader; Back dismisses its menu before finishing',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'describe') {
          return {
            'mime': 'text/plain',
            'uri': 'content://fixture/opaque-id',
            'title': 'Example without suffix',
          };
        }
        expect(call.arguments, {'suffix': 'txt'});
        return 'test/fixtures/external-reader.txt';
      });
      await tester.pumpWidget(const ExternalFileViewerApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(TextViewerPage), findsOneWidget);
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      expect(nav.canPop(), isFalse);
      await tester.tap(find.byTooltip('Reader Options'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(nav.canPop(), isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(TextViewerPage), findsOneWidget);
      expect(finishes, 0);
      await tester.binding.handlePopRoute();
      expect(finishes, 1);
      // An external reader's visible toolbar exit must also be discoverable
      // by TalkBack and close this Activity, not the launcher workspace.
      await tester.tap(find.byTooltip('Back'));
      await tester.pump();
      expect(finishes, 2);
      expect(calls, ['describe', 'stage']);
    },
  );

  testWidgets(
    'Back during preparation and toolbar close on denied grant both finish the viewer',
    (tester) async {
      final pending = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (_) => pending.future);
      await tester.pumpWidget(const ExternalFileViewerApp());
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.binding.handlePopRoute();
      expect(finishes, 1);
      pending.completeError(
        PlatformException(code: 'unreadable', message: 'Access expired.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Access expired.'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      expect(finishes, 2);
    },
  );

  testWidgets(
    'unsupported is a closeable error, never another chooser or Home',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return {
          'mime': 'application/unknown',
          'uri': 'content://fixture/1',
          'title': 'Looks like a PDF.pdf',
        };
      });
      await tester.pumpWidget(const ExternalFileViewerApp());
      await tester.pumpAndSettle();
      expect(find.text('Unsupported file type.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      expect(finishes, 1);
      expect(calls, ['describe']);
    },
  );
}
