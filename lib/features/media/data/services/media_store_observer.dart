import 'dart:async';

import 'package:flutter/services.dart';

/// Tracks which media catalogs (`video`, `audio`, `images`) have stale
/// in-memory state after external Android MediaStore mutations and coalesces
/// background reconciliation without overlapping scans.
class MediaStoreChangeCoordinator {
  bool _dirtyVideo = false;
  bool _dirtyAudio = false;
  bool _dirtyImages = false;
  Future<void>? _activeReconcile;

  Future<void> Function()? _onReconcileVideo;
  Future<void> Function()? _onReconcileAudio;
  Future<void> Function()? _onReconcileImages;

  bool get hasDirtyVideo => _dirtyVideo;
  bool get hasDirtyAudio => _dirtyAudio;
  bool get hasDirtyImages => _dirtyImages;
  bool get hasAnyDirty => _dirtyVideo || _dirtyAudio || _dirtyImages;

  void bind({
    Future<void> Function()? onReconcileVideo,
    Future<void> Function()? onReconcileAudio,
    Future<void> Function()? onReconcileImages,
  }) {
    _onReconcileVideo = onReconcileVideo;
    _onReconcileAudio = onReconcileAudio;
    _onReconcileImages = onReconcileImages;
  }

  void markDirty(Iterable<String> kinds) {
    for (final raw in kinds) {
      final kind = raw.trim().toLowerCase();
      if (kind == 'all') {
        _dirtyVideo = true;
        _dirtyAudio = true;
        _dirtyImages = true;
      } else if (kind == 'video') {
        _dirtyVideo = true;
      } else if (kind == 'audio' || kind == 'music') {
        _dirtyAudio = true;
      } else if (kind == 'images' || kind == 'photos') {
        _dirtyImages = true;
      }
    }
  }

  Future<void> reconcileDirty() {
    final ongoing = _activeReconcile;
    if (ongoing != null) return ongoing;
    if (!hasAnyDirty) return Future<void>.value();

    final future = _runReconcilePass().whenComplete(() {
      _activeReconcile = null;
    });
    _activeReconcile = future;
    return future;
  }

  Future<void> _runReconcilePass() async {
    final runVideo = _dirtyVideo;
    final runAudio = _dirtyAudio;
    final runImages = _dirtyImages;
    _dirtyVideo = false;
    _dirtyAudio = false;
    _dirtyImages = false;

    final tasks = <Future<void>>[];
    if (runVideo && _onReconcileVideo != null) {
      tasks.add(_onReconcileVideo!().catchError((_) {}));
    }
    if (runAudio && _onReconcileAudio != null) {
      tasks.add(_onReconcileAudio!().catchError((_) {}));
    }
    if (runImages && _onReconcileImages != null) {
      tasks.add(_onReconcileImages!().catchError((_) {}));
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }
}

/// Bridges Android `MediaStore` `ContentObserver` push invalidations on
/// `com.hexadigitall.makaw/metadata` into non-destructive library refreshes.
class MediaStoreObserver {
  MediaStoreObserver._();
  static final MediaStoreObserver instance = MediaStoreObserver._();

  static const MethodChannel _channel = MethodChannel('com.hexadigitall.makaw/metadata');

  final MediaStoreChangeCoordinator coordinator = MediaStoreChangeCoordinator();
  bool _channelBound = false;
  bool Function()? _shouldReconcileImmediately;
  void Function(Set<String> kinds)? _onMarkedDirty;

  void attach({
    required Future<void> Function() onReconcileVideo,
    required Future<void> Function() onReconcileAudio,
    required Future<void> Function() onReconcileImages,
    bool Function()? shouldReconcileImmediately,
    void Function(Set<String> kinds)? onMarkedDirty,
  }) {
    coordinator.bind(
      onReconcileVideo: onReconcileVideo,
      onReconcileAudio: onReconcileAudio,
      onReconcileImages: onReconcileImages,
    );
    _shouldReconcileImmediately = shouldReconcileImmediately;
    _onMarkedDirty = onMarkedDirty;

    if (_channelBound) return;
    _channelBound = true;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onMediaStoreChanged') {
          final args = call.arguments;
          final kinds = <String>[];
          if (args is Map && args['kinds'] is List) {
            for (final item in args['kinds'] as List) {
              if (item != null) kinds.add(item.toString());
            }
          } else {
            kinds.add('all');
          }
          handleNativeChange(
            kinds,
            reconcileImmediately: _shouldReconcileImmediately?.call() ?? false,
          );
        }
        return null;
      });
    } catch (_) {}
  }

  void handleNativeChange(
    Iterable<String> kinds, {
    bool reconcileImmediately = false,
  }) {
    final normalized = kinds.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();
    if (normalized.isEmpty) return;
    coordinator.markDirty(normalized);
    _onMarkedDirty?.call(normalized);
    if (reconcileImmediately) {
      unawaited(coordinator.reconcileDirty());
    }
  }

  Future<void> reconcileOnResume() => coordinator.reconcileDirty();
}
