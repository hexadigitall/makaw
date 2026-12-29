import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/artist_info_service.dart';

/// Tap-info sheets for Now Playing: artist name opens [showArtistInfoSheet],
/// album name opens [showAlbumInfoSheet]. Data comes from keyless public
/// catalogs (Deezer + Wikipedia); offline/no-match states say so plainly.
Future<void> showArtistInfoSheet(BuildContext context, String artist) {
  final service = ArtistInfoService();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141826),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        builder: (ctx, scrollCtrl) => FutureBuilder<ArtistInfo?>(
          future: service.fetchArtist(artist),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
                ),
              );
            }
            final info = snap.data;
            if (info == null) {
              return ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(24),
                children: [
                  Text(artist,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  const Text(
                    'No catalog info found for this artist yet. '
                    'Makaw looked in Deezer and Wikipedia — it may be an '
                    'offline file or a very local artist.',
                    style: TextStyle(color: Colors.white60, height: 1.5),
                  ),
                ],
              );
            }
            return ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 34,
                      backgroundColor: const Color(0xFF1E293B),
                      backgroundImage: info.pictureUrl.isNotEmpty
                          ? NetworkImage(info.pictureUrl)
                          : null,
                      child: info.pictureUrl.isEmpty
                          ? Text(
                              info.name.isNotEmpty
                                  ? info.name[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 22),
                            )
                          : null,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(info.name,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800)),
                          if (info.fans > 0)
                            Text('${_formatFans(info.fans)} fans on Deezer',
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 12)),
                          if (info.link.isNotEmpty)
                            InkWell(
                              onTap: () => _openLink(info.link),
                              child: const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Text('Open on Deezer ↗',
                                    style: TextStyle(
                                        color: Color(0xFF38BDF8),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (info.bio.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(info.bio,
                      style: const TextStyle(
                          color: Colors.white70, height: 1.55, fontSize: 13)),
                ],
                if (info.topTracks.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('TOP TRACKS',
                      style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8)),
                  const SizedBox(height: 8),
                  for (var i = 0; i < info.topTracks.length; i++)
                    ListTile(
                      dense: true,
                      leading: Text('${i + 1}',
                          style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontWeight: FontWeight.w700)),
                      title: Text(info.topTracks[i].title,
                          style: const TextStyle(color: Colors.white),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.open_in_new_rounded,
                          size: 16, color: Colors.white38),
                      onTap: () => _openLink(
                        info.topTracks[i].previewUrl.isNotEmpty
                            ? info.topTracks[i].previewUrl
                            : info.topTracks[i].link,
                      ),
                    ),
                ],
                if (info.albums.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('ALBUMS',
                      style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8)),
                  const SizedBox(height: 10),
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 12,
                    childAspectRatio: 0.78,
                    children: [
                      for (final album in info.albums)
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => showAlbumInfoSheet(
                            ctx,
                            album: album.title,
                            artist: info.name,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: album.coverUrl.isNotEmpty
                                    ? Image.network(
                                        album.coverUrl,
                                        height: 96,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            Container(
                                          height: 96,
                                          color: const Color(0xFF1E293B),
                                          child: const Icon(
                                              Icons.album_rounded,
                                              color: Colors.white38),
                                        ),
                                      )
                                    : Container(
                                        height: 96,
                                        color: const Color(0xFF1E293B),
                                        child: const Icon(Icons.album_rounded,
                                            color: Colors.white38),
                                      ),
                              ),
                              const SizedBox(height: 6),
                              Text(album.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              Text(
                                album.releaseDate.length >= 4
                                    ? album.releaseDate.substring(0, 4)
                                    : '',
                                style: const TextStyle(
                                    color: Colors.white38, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}

Future<void> showAlbumInfoSheet(
  BuildContext context, {
  required String album,
  required String artist,
}) {
  final service = ArtistInfoService();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF141826),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        builder: (ctx, scrollCtrl) => FutureBuilder<AlbumInfo?>(
          future: service.fetchAlbum(album, artist),
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
                ),
              );
            }
            final info = snap.data;
            if (info == null) {
              return ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(24),
                children: [
                  Text(album,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  const Text(
                    'No catalog entry found for this album yet (offline or not in Deezer).',
                    style: TextStyle(color: Colors.white60, height: 1.5),
                  ),
                ],
              );
            }
            return ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: info.coverUrl.isNotEmpty
                          ? Image.network(
                              info.coverUrl,
                              width: 92,
                              height: 92,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 92,
                                height: 92,
                                color: const Color(0xFF1E293B),
                                child: const Icon(Icons.album_rounded,
                                    color: Colors.white38, size: 36),
                              ),
                            )
                          : Container(
                              width: 92,
                              height: 92,
                              color: const Color(0xFF1E293B),
                              child: const Icon(Icons.album_rounded,
                                  color: Colors.white38, size: 36),
                            ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(info.title,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800)),
                          Text(info.artist,
                              style: const TextStyle(
                                  color: Color(0xFF38BDF8), fontSize: 13)),
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (info.releaseDate.isNotEmpty)
                                info.releaseDate.length >= 4
                                    ? info.releaseDate.substring(0, 4)
                                    : info.releaseDate,
                              if (info.tracks.isNotEmpty)
                                '${info.tracks.length} tracks',
                            ].join(' · '),
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12),
                          ),
                          if (info.link.isNotEmpty)
                            InkWell(
                              onTap: () => _openLink(info.link),
                              child: const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text('Open on Deezer ↗',
                                    style: TextStyle(
                                        color: Color(0xFF38BDF8),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (info.tracks.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  const Text('TRACKS',
                      style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8)),
                  const SizedBox(height: 8),
                  for (var i = 0; i < info.tracks.length; i++)
                    ListTile(
                      dense: true,
                      leading: Text('${i + 1}',
                          style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontWeight: FontWeight.w700)),
                      title: Text(info.tracks[i].title,
                          style: const TextStyle(color: Colors.white),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      trailing: Text(
                        info.tracks[i].durationSec > 0
                            ? _fmtDuration(info.tracks[i].durationSec)
                            : '',
                        style: const TextStyle(
                            color: Colors.white38, fontSize: 12),
                      ),
                      onTap: info.tracks[i].previewUrl.isNotEmpty
                          ? () => _openLink(info.tracks[i].previewUrl)
                          : null,
                    ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}

String _formatFans(int fans) {
  if (fans >= 1000000) return '${(fans / 1000000).toStringAsFixed(1)}M';
  if (fans >= 1000) return '${(fans / 1000).toStringAsFixed(1)}K';
  return '$fans';
}

String _fmtDuration(int sec) {
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

Future<void> _openLink(String url) async {
  if (url.isEmpty) return;
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}
