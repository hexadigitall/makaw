import 'dart:async';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

/// Foreground playback of one granted URI, not a new Makaw music library or
/// notification session. Pauses when the caller switches away from this viewer.
class ExternalAudioPlayer extends StatefulWidget {
  const ExternalAudioPlayer({
    super.key,
    required this.uri,
    required this.title,
    required this.onClose,
  });
  final Uri uri;
  final String title;
  final VoidCallback onClose;
  @override
  State<ExternalAudioPlayer> createState() => _ExternalAudioPlayerState();
}

class _ExternalAudioPlayerState extends State<ExternalAudioPlayer>
    with WidgetsBindingObserver {
  final _player = AudioPlayer();
  bool _ready = false, _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      await _player.setAudioSource(AudioSource.uri(widget.uri));
      if (!mounted) return;
      setState(() => _ready = true);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _toggle();
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _toggle() async {
    try {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      } else if (_player.playing) {
        await _player.pause();
        return;
      }
      await _player.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_player.pause());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: BackButton(onPressed: widget.onClose),
      title: Text(widget.title),
    ),
    body: Center(
      child:
          _failed
              ? const Text('This audio could not be played.')
              : !_ready
              ? const CircularProgressIndicator()
              : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.audiotrack, size: 64),
                  StreamBuilder<Duration>(
                    stream: _player.positionStream,
                    builder: (_, snap) {
                      final total = _player.duration?.inMilliseconds ?? 0;
                      if (total <= 0) return const SizedBox.shrink();
                      return Slider(
                        semanticFormatterCallback:
                            (v) => '${v ~/ 1000} seconds',
                        max: total.toDouble(),
                        value:
                            (snap.data?.inMilliseconds ?? 0)
                                .clamp(0, total)
                                .toDouble(),
                        onChanged:
                            (v) =>
                                _player.seek(Duration(milliseconds: v.round())),
                      );
                    },
                  ),
                  StreamBuilder<PlayerState>(
                    stream: _player.playerStateStream,
                    builder: (_, snap) {
                      final playing =
                          snap.data?.playing == true &&
                          snap.data?.processingState !=
                              ProcessingState.completed;
                      return IconButton(
                        iconSize: 48,
                        tooltip: playing ? 'Pause' : 'Play',
                        onPressed: _toggle,
                        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                      );
                    },
                  ),
                ],
              ),
    ),
  );
}
