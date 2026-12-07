import 'dart:collection';

import '../domain/entities/browser_tab.dart';
import 'tab_close_transition.dart';

/// Selection and creation policy shared by the shell's tray, strip and keys.
class BrowserTabs {
  final _tabs = <BrowserTab>[];
  late final List<BrowserTab> tabs = UnmodifiableListView(_tabs);
  int _sequence = 0;
  int _activeId = 0;
  int get activeId => _activeId;
  BrowserTab get active => _tabs.firstWhere(
    (t) => t.id == _activeId,
    orElse: () => BrowserTab(id: 0),
  );
  int? _focusNewId;
  bool get inputRequested => _focusNewId == _activeId;
  void clearInputRequest() => _focusNewId = null;

  BrowserTab create({
    String? url,
    bool incognito = false,
    bool focusInput = true,
    bool activate = true,
  }) {
    final tab = BrowserTab(
      id: ++_sequence,
      url: url ?? '',
      incognito: incognito,
      title: incognito ? 'Incognito' : 'New Tab',
    );
    if (!tab.isEmpty) {
      tab.title = tab.url;
      tab.pushHistory(tab.url);
    }
    _tabs.add(tab);
    if (activate || _tabs.length == 1) {
      _activeId = tab.id;
      _focusNewId = tab.isEmpty && !incognito && focusInput ? tab.id : null;
    }
    return tab;
  }

  /// A regular landing with ID 0 or a blank in another profile is not reusable.
  BrowserTab? targetForAddress({
    required bool openNew,
    required bool incognito,
  }) {
    final tab = active;
    return tab.id == 0 ||
            tab.incognito != incognito ||
            (openNew && !tab.isEmpty)
        ? null
        : tab;
  }

  void select(int id) {
    if (!_tabs.any((tab) => tab.id == id)) return;
    _activeId = id;
    clearInputRequest();
  }

  TabCloseTransition close(Set<int> ids) {
    final change = TabCloseTransition(_tabs, _activeId, ids);
    if (change.closed.isNotEmpty) {
      if (_activeId != change.activeId) clearInputRequest();
      _activeId = change.activeId;
      _tabs
        ..clear()
        ..addAll(change.remaining);
    }
    return change;
  }
}
