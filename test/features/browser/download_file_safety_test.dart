import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makaw/features/browser/presentation/providers/download_manager_provider.dart';
import 'package:makaw/features/browser/presentation/widgets/downloads_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:makaw/features/browser/presentation/providers/download_service.dart';
import 'package:path/path.dart' as p;

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  ResponseBody Function(RequestOptions) respond =
      (_) => ResponseBody.fromString('new file', 200);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancel,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _until(DownloadService svc, bool Function() condition) async {
  if (condition()) return;
  final done = Completer<void>();
  void check() {
    if (!done.isCompleted && condition()) done.complete();
  }

  svc.addListener(check);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    svc.removeListener(check);
  }
}

void main() {
  late Directory root, downloads;
  late _Adapter adapter;
  late DownloadService svc;
  late List<DownloadItem> finished;
  const url = 'https://fixture.invalid/clip.txt';
  File file(String name) => File(p.join(downloads.path, name));
  File history() => File(p.join(root.path, 'makaw_downloads.json'));
  DownloadItem row(String name, DownloadState state) => DownloadItem(
    id: name,
    url: url,
    filename: name,
    state: state,
    savePath: file(name).path,
  );
  DownloadService open() => DownloadService(
    dio: Dio()..httpClientAdapter = adapter,
    getDownloadDir: () => downloads.path,
    historyDirectory: () async => root,
    onComplete: finished.add,
    showNotification: (_) {},
  );
  Future<void> load([List<DownloadItem> rows = const []]) async {
    await history().writeAsString(
      jsonEncode(rows.map((r) => r.toJson()).toList()),
    );
    svc = open();
    await svc.ready;
  }

  Future<void> waitForFinished(DownloadItem item) =>
      _until(svc, () => finished.contains(item));
  List<Directory> stages() =>
      downloads.listSync().whereType<Directory>().toList();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('makaw-download-fixture-');
    downloads = await Directory(p.join(root.path, 'Downloads')).create();
    adapter = _Adapter();
    finished = [];
  });
  tearDown(() async {
    svc.dispose();
    await svc.flushHistory();
    await root.delete(recursive: true);
  });

  test(
    'Remove completed record keeps exact source bytes with no .part, including after reopen',
    () async {
      await file('clip.txt').writeAsBytes([0, 17, 255]);
      await load([row('clip.txt', DownloadState.completed)]);
      final item = svc.downloads.single;
      await svc.cancel(
        item,
      ); // Stale job actions must not apply to a finished file.
      svc.retry(item);
      await svc.removeFromHistory(item);
      expect(svc.downloads, isEmpty);
      expect(jsonDecode(await history().readAsString()), isEmpty);
      svc.dispose();
      svc = open();
      await svc.ready;
      expect(svc.downloads, isEmpty);
      expect(await file('clip.txt').readAsBytes(), [0, 17, 255]);
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'Clear completed is record-only; cancelling restored paused job owns no legacy paths',
    () async {
      await load([
        row('a', DownloadState.completed),
        row('b', DownloadState.completed),
        row('c', DownloadState.paused),
      ]);
      for (final name in ['a', 'b', 'a.part', 'c', 'c.part']) {
        await file(name).writeAsString(name);
      }
      await svc.clearCompleted();
      final paused = svc.downloads.single;
      await svc.removeFromHistory(paused);
      expect(svc.downloads.single, same(paused));
      await svc.cancel(paused);
      expect(jsonDecode(await history().readAsString()), isEmpty);
      for (final name in ['a', 'b', 'a.part', 'c', 'c.part']) {
        expect(await file(name).readAsString(), name);
      }
    },
  );

  test(
    'Retry never overwrites an existing destination; explicit keep-both saves new bytes',
    () async {
      await file('clip.txt').writeAsString('original');
      await file('clip.txt.part').writeAsString('foreign partial');
      await load([row('clip.txt', DownloadState.failed)]);
      final failed = svc.failedDownloads.single;
      svc.retry(failed);
      await waitForFinished(failed);
      expect(failed.state, DownloadState.failed);
      expect(failed.savePath, isNull);
      expect(adapter.requests, isEmpty);
      final second = await svc.enqueue(url, forceNew: true);
      await waitForFinished(second);
      expect(second.state, DownloadState.completed);
      expect(second.savePath, file('clip (1).txt').path);
      expect(await File(second.savePath!).readAsString(), 'new file');
      expect(await file('clip.txt').readAsString(), 'original');
      expect(await file('clip.txt.part').readAsString(), 'foreign partial');
      expect(stages(), isEmpty);
    },
  );

  test(
    'Collision after transfer starts leaves the late destination untouched',
    () async {
      await load();
      adapter.respond = (_) {
        file('clip.txt').writeAsStringSync('arrived during request');
        return ResponseBody.fromString('network bytes', 200);
      };
      final item = await svc.enqueue(url);
      await waitForFinished(item);
      expect(item.state, DownloadState.failed);
      expect(item.savePath, isNull);
      expect(await file('clip.txt').readAsString(), 'arrived during request');
      expect(stages(), isEmpty);
    },
  );

  test(
    'Cancel in flight drains the worker, cleans only its staging and starts the next job',
    () async {
      await load();
      svc.maxParallel = 1;
      await file('clip.txt.part').writeAsString('not ours');
      final chunks = StreamController<Uint8List>();
      adapter.respond =
          (_) =>
              adapter.requests.length == 1
                  ? ResponseBody(chunks.stream, 200)
                  : ResponseBody.fromString('second', 200);
      final active = await svc.enqueue(url);
      final queued = await svc.enqueue('https://fixture.invalid/other');
      chunks.add(Uint8List.fromList([1, 2, 3]));
      await _until(svc, () => active.receivedBytes == 3);
      expect(await file('clip.txt').exists(), isFalse);
      expect(stages(), hasLength(1));
      await svc.cancel(active);
      await chunks.close();
      await waitForFinished(queued);
      expect(svc.downloads, [queued]);
      expect(finished, [queued]);
      expect(await file('clip.txt.part').readAsString(), 'not ours');
      expect(await file('clip.txt').exists(), isFalse);
      expect(await File(queued.savePath!).readAsString(), 'second');
      expect(stages(), isEmpty);
    },
  );

  for (final kind in ['honoured', 'ignored', 'wrong offset']) {
    test(
      'Quick pause/resume: Range $kind never duplicates or loses the prefix',
      () async {
        await load();
        final chunks = StreamController<Uint8List>();
        adapter.respond = (options) {
          if (adapter.requests.length == 1) {
            return ResponseBody(
              chunks.stream,
              200,
              headers: {
                'etag': ['"v1"'],
                'content-length': ['5'],
              },
            );
          }
          if (kind == 'ignored') return ResponseBody.fromString('fresh', 200);
          return ResponseBody.fromString(
            'def',
            206,
            headers: {
              'content-range': [
                kind == 'wrong offset' ? 'bytes 1-4/5' : 'bytes 2-4/5',
              ],
              'etag': ['"v1"'],
            },
          );
        };
        final item = await svc.enqueue(url);
        chunks.add(Uint8List.fromList([97, 98]));
        await _until(svc, () => item.receivedBytes == 2);
        svc.pause(item);
        svc.resume(item);
        await waitForFinished(item);
        await chunks.close();
        expect(adapter.requests, hasLength(2));
        expect(adapter.requests.last.headers['Range'], 'bytes=2-');
        expect(adapter.requests.last.headers['If-Range'], '"v1"');
        if (kind == 'wrong offset') {
          expect(item.state, DownloadState.failed);
          expect(await file('clip.txt').exists(), isFalse);
        } else {
          expect(item.state, DownloadState.completed);
          expect(
            await file('clip.txt').readAsString(),
            kind == 'ignored' ? 'fresh' : 'abdef',
          );
        }
        expect(stages(), isEmpty);
      },
    );
  }

  test('A short response is not published or marked completed', () async {
    await load();
    adapter.respond =
        (_) => ResponseBody.fromString(
          'abc',
          200,
          headers: {
            'content-length': ['10'],
          },
        );
    final item = await svc.enqueue(url);
    await waitForFinished(item);
    expect(item.state, DownloadState.failed);
    expect(item.savePath, isNull);
    expect(await file('clip.txt').exists(), isFalse);
    expect(stages(), isEmpty);
  });
  test(
    'Two parallel jobs for one filename cannot replace the first commit',
    () async {
      await load();
      final a = StreamController<Uint8List>(),
          b = StreamController<Uint8List>();
      final bothRequested = Completer<void>();
      adapter.respond = (request) {
        if (adapter.requests.length == 2) bothRequested.complete();
        return ResponseBody(
          request.path.endsWith('/a') ? a.stream : b.stream,
          200,
        );
      };
      final first = await svc.enqueue(
        'https://fixture.invalid/a',
        filename: 'same.txt',
      );
      final second = await svc.enqueue(
        'https://fixture.invalid/b',
        filename: 'same.txt',
      );
      await bothRequested.future.timeout(const Duration(seconds: 5));
      a.add(Uint8List.fromList([1, 2]));
      await a.close();
      await waitForFinished(first);
      b.add(Uint8List.fromList([3, 4]));
      await b.close();
      await waitForFinished(second);
      expect(first.state, DownloadState.completed);
      expect(second.state, DownloadState.failed);
      expect(await file('same.txt').readAsBytes(), [1, 2]);
      expect(stages(), isEmpty);
    },
  );

  test(
    'Restored filenames cannot redirect retries outside Downloads',
    () async {
      final sibling = File(p.join(root.path, 'sibling.txt'));
      await sibling.writeAsString('keep');
      await load([row('../sibling.txt', DownloadState.failed)]);
      final item = svc.failedDownloads.single;
      svc.retry(item);
      await waitForFinished(item);
      expect(item.state, DownloadState.failed);
      expect(adapter.requests, isEmpty);
      await svc.removeFromHistory(item);
      expect(await sibling.readAsString(), 'keep');
    },
  );

  testWidgets(
    'Downloads offers record removal separately from cancelling a paused job',
    (tester) async {
      await tester.runAsync(() async {
        await file('done.txt').writeAsString('keep');
        await load([
          row('done.txt', DownloadState.completed),
          row('waiting.txt', DownloadState.paused),
        ]);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [downloadServiceProvider.overrideWith((_) => svc)],
          child: MaterialApp(
            home: Scaffold(
              body: DownloadsWidget(
                onOpenDownload: (_, __, ___) {},
                onOpenLocation: (_, __, ___) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Paused (1)'), findsOneWidget);
      expect(find.byTooltip('Resume'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Remove from history (keep file)'));
        await svc.flushHistory();
      });
      await tester.pump();
      expect(find.text('done.txt'), findsNothing);
      expect(find.text('waiting.txt'), findsOneWidget);
      expect(file('done.txt').readAsStringSync(), 'keep');
      expect(find.byTooltip('Cancel download'), findsOneWidget);
    },
  );
}
