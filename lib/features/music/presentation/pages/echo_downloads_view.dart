import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/theme/makaw_theme.dart';
import '../../../../core/ui/makaw_toast.dart';
import '../../application/audio_tag_editor_service.dart';
import '../../data/services/echo_discover/echo_playlist_download_manager.dart';
import '../../data/services/music_player_service.dart';
import '../../domain/entities/song_info.dart';

/// Echo Downloads drawer (`AN-PARITY-ECHODISCOVER`): live playlist jobs
/// from the persisted queue journal with per-track pause/resume/retry/
/// cancel and immediate Play-in-Echo for completed tracks.
class EchoDownloadsView extends StatefulWidget {
  final EchoPlaylistDownloadManager manager;
  final MusicPlayerService music;

  const EchoDownloadsView({
    super.key,
    required this.manager,
    required this.music,
  });

  @override
  State<EchoDownloadsView> createState() => _EchoDownloadsViewState();
}

class _EchoDownloadsViewState extends State<EchoDownloadsView> {
  MakawColors get _c => MakawColors.of(context);

  @override
  void initState() {
    super.initState();
    widget.manager.load();
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  void _playCompleted(EchoTrackJob track) {
    final path = track.finalPath;
    if (path == null) return;
    var title = track.title;
    var artist = track.artist;
    var album = track.album;
    try {
      final tags = AudioTagEditorService.readMp3Id3Tags(File(path));
      if (tags != null) {
        if (tags.title.isNotEmpty) title = tags.title;
        if (tags.artist.isNotEmpty) artist = tags.artist;
        if (tags.album.isNotEmpty) album = tags.album;
      }
    } catch (_) {}
    widget.music.playSongInfo(SongInfo(
      id: path.hashCode.abs(),
      title: title,
      artist: artist,
      album: album,
      filePath: path,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.manager,
      builder: (ctx, _) {
        final jobs = widget.manager.jobs;
        if (jobs.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.download_done_rounded,
                      color: _c.textMuted, size: 44),
                  const SizedBox(height: 12),
                  Text('No downloads yet',
                      style: TextStyle(
                          color: _c.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(
                      'Songs you save from Discover & Charts land here for offline listening.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _c.textMuted, fontSize: 12)),
                ],
              ),
            ),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: jobs.length,
          itemBuilder: (_, i) => _jobCard(jobs[i]),
        );
      },
    );
  }

  Widget _jobCard(EchoPlaylistJob job) {
    final pct = (job.progress * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          color: _c.surfaceAlt,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _c.borderStrong),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(job.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: _c.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700)),
                      Text(
                          '${job.doneCount}/${job.tracks.length} tracks · $pct%',
                          style:
                              TextStyle(color: _c.textMuted, fontSize: 11.5)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.pause_circle_outline_rounded),
                  tooltip: 'Pause all',
                  color: _c.textSecondary,
                  onPressed: () => widget.manager.pauseAll(job.id),
                ),
                IconButton(
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  tooltip: 'Resume all',
                  color: _c.accentIndigo,
                  onPressed: () => widget.manager.resumeAll(job.id),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: job.progress,
                minHeight: 5,
                backgroundColor: _c.border,
                color: _c.accentIndigo,
              ),
            ),
            const SizedBox(height: 6),
            for (final track in job.tracks) _trackRow(job, track),
          ],
        ),
      ),
    );
  }

  Widget _trackRow(EchoPlaylistJob job, EchoTrackJob track) {
    final status = track.status;
    final active = status == EchoTrackJobStatus.downloading ||
        status == EchoTrackJobStatus.transcoding ||
        status == EchoTrackJobStatus.tagging;
    final IconData statusIcon = switch (status) {
      EchoTrackJobStatus.completed => Icons.check_circle_rounded,
      EchoTrackJobStatus.skippedExisting => Icons.copy_all_rounded,
      EchoTrackJobStatus.failed => Icons.error_outline_rounded,
      EchoTrackJobStatus.cancelled => Icons.cancel_outlined,
      EchoTrackJobStatus.paused => Icons.pause_circle_outline_rounded,
      _ => Icons.downloading_rounded,
    };
    final statusColor = status == EchoTrackJobStatus.completed
        ? const Color(0xFF10B981)
        : status == EchoTrackJobStatus.failed
            ? Colors.redAccent
            : _c.textMuted;
    final progressText = track.bytesTotal > 0
        ? '${_fmtBytes(track.bytesDone)} / ${_fmtBytes(track.bytesTotal)}'
        : (track.bytesDone > 0 ? _fmtBytes(track.bytesDone) : '');
    final playable = status == EchoTrackJobStatus.completed ||
        status == EchoTrackJobStatus.skippedExisting;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(statusIcon, color: statusColor, size: 20),
      title: Text(track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: _c.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600)),
      subtitle: Text(
        [
          track.artist,
          status.label,
          if (track.savedNativeFormat) 'Saved in native format',
          if (progressText.isNotEmpty) progressText,
          if (status == EchoTrackJobStatus.failed && track.error != null)
            track.error!,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: _c.textMuted, fontSize: 11),
      ),
      trailing: Wrap(
        spacing: 2,
        children: [
          if (playable)
            IconButton(
              icon: const Icon(Icons.play_circle_outline_rounded, size: 20),
              tooltip: 'Play in Echo',
              color: _c.accentIndigo,
              onPressed: () => _playCompleted(track),
            ),
          if (active || status == EchoTrackJobStatus.queued)
            IconButton(
              icon: const Icon(Icons.pause_rounded, size: 18),
              tooltip: 'Pause',
              color: _c.textSecondary,
              onPressed: () => widget.manager.pauseTrack(job.id, track.trackId),
            ),
          if (status == EchoTrackJobStatus.paused)
            IconButton(
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              tooltip: 'Resume',
              color: _c.accentIndigo,
              onPressed: () => widget.manager.resumeTrack(job.id, track.trackId),
            ),
          if (status == EchoTrackJobStatus.failed ||
              status == EchoTrackJobStatus.cancelled)
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 18),
              tooltip: 'Retry',
              color: _c.accentIndigo,
              onPressed: () => widget.manager.retryTrack(job.id, track.trackId),
            ),
          if (status != EchoTrackJobStatus.completed &&
              status != EchoTrackJobStatus.skippedExisting &&
              status != EchoTrackJobStatus.cancelled)
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              tooltip: 'Cancel',
              color: _c.textMuted,
              onPressed: () {
                widget.manager.cancelTrack(job.id, track.trackId);
                MakawToast.success(
                    context, 'Download cancelled (partial saved for resume)');
              },
            ),
        ],
      ),
    );
  }
}
