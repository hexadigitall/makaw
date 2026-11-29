import 'dart:async';

import '../domain/entities/browser_tab.dart';

/// Navigation belongs to the tab, not the selected index. Its model holds the
/// latest committed address even before a native controller exists.
class TabNavigation<C extends Object> {
  TabNavigation({
    required this.load,
    required this.retryLater,
    required this.onFailure,
  });

  final Future<void> Function(C, String) load;
  final void Function(void Function()) retryLater;
  final void Function(int tabId, String url) onFailure;
  final _mounted = <int, TabMount<C>>{};

  TabMount<C> mount(BrowserTab tab) => _mounted[tab.id] = TabMount._(this, tab);
  TabMount<C>? operator [](int id) => _mounted[id];
  void close(int id) => _mounted.remove(id);
  void clear() => _mounted.clear();

  void commit(BrowserTab tab, String url) {
    tab.url = url;
    tab.title = url;
    tab.pushHistory(url);
    _mounted[tab.id]?._loadLatest();
  }
}

/// One native view lifetime. A late attachment/disposal cannot claim another
/// view, even if the same tab must remount after a shell lifecycle change.
class TabMount<C extends Object> {
  TabMount._(this._owner, this.tab);
  final TabNavigation<C> _owner;
  final BrowserTab tab;
  C? _controller;
  int _revision = 0;
  C? get controller => _controller;
  bool get isCurrent => identical(_owner[tab.id], this);

  bool attach(C controller) {
    if (!isCurrent || _controller != null) return false;
    _controller = controller;
    _loadLatest(); // the sole initial request; not also an initialUrlRequest
    return true;
  }

  void detach() {
    if (isCurrent) _owner.close(tab.id);
  }

  /// A link, reload or redirect inside the native engine also starts a new
  /// document, even when the address is identical (or later returns to it).
  void pageStarted() => ++_revision;

  /// Guard async work (including a screenshot) by view, request and address.
  bool Function() checkpoint() {
    final revision = _revision;
    final url = tab.url;
    return () => isCurrent && _revision == revision && tab.url == url;
  }

  void _loadLatest() {
    ++_revision;
    final target = _controller;
    if (target == null || tab.isEmpty) return;
    final url = tab.url;
    final current = checkpoint();
    Future<void> send({required bool retry}) async {
      if (!current()) return;
      try {
        await _owner.load(target, url);
      } catch (_) {
        if (!current()) return;
        if (retry) {
          _owner.retryLater(() => unawaited(send(retry: false)));
        } else {
          _owner.onFailure(tab.id, url);
        }
      }
    }

    unawaited(send(retry: true));
  }
}
