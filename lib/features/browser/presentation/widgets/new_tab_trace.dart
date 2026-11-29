import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Opt-in, regular-tab QA only. Events contain no URL, text, title or tab data.
enum NewTabMark {
  create,
  editableFrame,
  firstEdit,
  imeAlreadyVisible,
  imeInset,
  submit,
  viewRequested,
  viewAttached,
  pageCommitVisible,
}

class NewTabTrace {
  NewTabTrace._(this._sample);
  static const enabled =
      kProfileMode && bool.fromEnvironment('MAKAW_TB1_TRACE');
  static int _sequence = 0;
  final int _sample;
  final _seen = <NewTabMark>{};

  static NewTabTrace? start() =>
      enabled ? (NewTabTrace._(++_sequence)..mark(NewTabMark.create)) : null;

  void mark(NewTabMark event) {
    if (!_seen.add(event)) return;
    developer.Timeline.instantSync(
      'Makaw.TB1.${event.name}',
      arguments: {'sample': _sample},
    );
  }
}
