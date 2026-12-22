import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/platform/file_exclusion_filter.dart';

/// Editable audio tag metadata (`MP3`).
class AudioTagMetadata {
  final String title;
  final String artist;
  final String album;
  final String? year;
  final String? genre;
  final String? trackNumber;
  final String? coverPath;

  const AudioTagMetadata({
    required this.title,
    required this.artist,
    required this.album,
    this.year,
    this.genre,
    this.trackNumber,
    this.coverPath,
  });

  AudioTagMetadata copyWith({
    String? title,
    String? artist,
    String? album,
    String? year,
    String? genre,
    String? trackNumber,
    String? coverPath,
  }) =>
      AudioTagMetadata(
        title: title ?? this.title,
        artist: artist ?? this.artist,
        album: album ?? this.album,
        year: year ?? this.year,
        genre: genre ?? this.genre,
        trackNumber: trackNumber ?? this.trackNumber,
        coverPath: coverPath ?? this.coverPath,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'album': album,
        if (year != null && year!.trim().isNotEmpty) 'year': year!.trim(),
        if (genre != null && genre!.trim().isNotEmpty) 'genre': genre!.trim(),
        if (trackNumber != null && trackNumber!.trim().isNotEmpty)
          'trackNumber': trackNumber!.trim(),
        if (coverPath != null && coverPath!.trim().isNotEmpty)
          'coverPath': coverPath!.trim(),
      };

  factory AudioTagMetadata.fromJson(Map<String, dynamic> json) =>
      AudioTagMetadata(
        title: (json['title']?.toString() ?? '').trim(),
        artist: (json['artist']?.toString() ?? '').trim(),
        album: (json['album']?.toString() ?? '').trim(),
        year: _nonEmpty(json['year']?.toString()),
        genre: _nonEmpty(json['genre']?.toString()),
        trackNumber: _nonEmpty(json['trackNumber']?.toString()),
        coverPath: _nonEmpty(json['coverPath']?.toString()),
      );
}

String? _nonEmpty(String? v) {
  if (v == null) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// Non-destructive local MP3 ID3v2.3 tag reader/writer and universal
/// `SharedPreferences` metadata override store (`MP3`).
class AudioTagEditorService {
  AudioTagEditorService._();

  static const String overridesPrefKey = 'music_tag_overrides_v1';

  static bool isBlockedPath(String filePath) {
    final clean = filePath.trim();
    if (clean.isEmpty) return true;
    return FileExclusionFilter.isPrivateManagedPath(clean) ||
        FileExclusionFilter.shouldExclude(clean);
  }

  /// Safely decodes synchsafe 28-bit ID3v2 header size integers.
  static int decodeSynchsafe(Uint8List bytes, int offset) {
    return ((bytes[offset] & 0x7F) << 21) |
        ((bytes[offset + 1] & 0x7F) << 14) |
        ((bytes[offset + 2] & 0x7F) << 7) |
        (bytes[offset + 3] & 0x7F);
  }

  static Uint8List encodeSynchsafe(int value) {
    return Uint8List.fromList([
      (value >> 21) & 0x7F,
      (value >> 14) & 0x7F,
      (value >> 7) & 0x7F,
      value & 0x7F,
    ]);
  }

  static int _readUint32BigEndian(Uint8List bytes, int offset) {
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  /// Computes total ID3v2 tag byte length at the start of [file], or `0` if none.
  static int computeId3v2Offset(RandomAccessFile raf, int fileLength) {
    if (fileLength < 10) return 0;
    raf.setPositionSync(0);
    final hdr = raf.readSync(10);
    if (hdr.length < 10 || hdr[0] != 0x49 || hdr[1] != 0x44 || hdr[2] != 0x33) {
      return 0;
    }
    final tagBodySize = decodeSynchsafe(hdr, 6);
    final hasFooter = (hdr[5] & 0x10) != 0;
    final total = 10 + tagBodySize + (hasFooter ? 10 : 0);
    return total.clamp(0, fileLength);
  }

  /// Reads ID3v2.3 or ID3v2.4 frames (`TIT2`, `TPE1`, `TALB`, `TYER`/`TDRC`, `TCON`).
  static AudioTagMetadata? readMp3Id3Tags(File file) {
    if (isBlockedPath(file.path) || !file.existsSync()) return null;
    if (!file.path.toLowerCase().endsWith('.mp3')) return null;

    RandomAccessFile? raf;
    try {
      final len = file.lengthSync();
      if (len < 10) return null;
      raf = file.openSync(mode: FileMode.read);
      final hdr = raf.readSync(10);
      if (hdr.length < 10 || hdr[0] != 0x49 || hdr[1] != 0x44 || hdr[2] != 0x33) {
        return null;
      }
      final majorVersion = hdr[3];
      if (majorVersion != 3 && majorVersion != 4) return null;

      final tagBodySize = decodeSynchsafe(hdr, 6);
      final readLen = tagBodySize.clamp(0, len - 10);
      if (readLen <= 0) return null;
      final body = raf.readSync(readLen);

      String title = '';
      String artist = '';
      String album = '';
      String? year;
      String? genre;
      String? trackNumber;

      int pos = 0;
      // Skip ID3v2 extended header when bit 6 (0x40) is set.
      if ((hdr[5] & 0x40) != 0 && body.length >= 4) {
        final extSize = majorVersion == 4
            ? decodeSynchsafe(body, 0)
            : _readUint32BigEndian(body, 0) + 4;
        pos = extSize.clamp(0, body.length);
      }

      while (pos + 10 <= body.length) {
        // Null padding at end of ID3v2 block.
        if (body[pos] == 0) break;
        final frameId = ascii.decode(body.sublist(pos, pos + 4), allowInvalid: true);
        if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(frameId)) break;

        final frameSize = majorVersion == 4
            ? decodeSynchsafe(body, pos + 4)
            : _readUint32BigEndian(body, pos + 4);
        pos += 10;
        if (frameSize <= 0 || pos + frameSize > body.length) break;

        final payload = body.sublist(pos, pos + frameSize);
        pos += frameSize;

        if (frameId == 'TIT2' ||
            frameId == 'TPE1' ||
            frameId == 'TALB' ||
            frameId == 'TYER' ||
            frameId == 'TDRC' ||
            frameId == 'TCON' ||
            frameId == 'TRCK') {
          final decoded = _decodeTextFrame(payload);
          if (frameId == 'TIT2') title = decoded;
          if (frameId == 'TPE1') artist = decoded;
          if (frameId == 'TALB') album = decoded;
          if (frameId == 'TYER' || (frameId == 'TDRC' && (year == null || year.isEmpty))) {
            year = _nonEmpty(decoded);
          }
          if (frameId == 'TCON') genre = _nonEmpty(decoded);
          if (frameId == 'TRCK') trackNumber = _nonEmpty(decoded);
        }
      }

      return AudioTagMetadata(
        title: title.trim(),
        artist: artist.trim(),
        album: album.trim(),
        year: year,
        genre: genre,
        trackNumber: trackNumber,
      );
    } catch (_) {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  static String _decodeTextFrame(Uint8List payload) {
    if (payload.isEmpty) return '';
    final enc = payload[0];
    final data = payload.sublist(1);
    String raw;
    if (enc == 0x03) {
      raw = utf8.decode(data, allowMalformed: true);
    } else if (enc == 0x01) {
      raw = _decodeUtf16WithBom(data);
    } else if (enc == 0x02) {
      raw = _decodeUtf16Units(data, bigEndian: true);
    } else {
      raw = latin1.decode(data, allowInvalid: true);
    }
    return raw.replaceAll('\x00', '').trim();
  }

  static String _decodeUtf16WithBom(Uint8List data) {
    if (data.length < 2) return '';
    if (data[0] == 0xFF && data[1] == 0xFE) {
      return _decodeUtf16Units(data.sublist(2), bigEndian: false);
    }
    if (data[0] == 0xFE && data[1] == 0xFF) {
      return _decodeUtf16Units(data.sublist(2), bigEndian: true);
    }
    return _decodeUtf16Units(data, bigEndian: false);
  }

  static String _decodeUtf16Units(Uint8List data, {required bool bigEndian}) {
    final len = data.length - (data.length % 2);
    final units = <int>[];
    for (int i = 0; i < len; i += 2) {
      final code = bigEndian
          ? (data[i] << 8) | data[i + 1]
          : (data[i + 1] << 8) | data[i];
      if (code == 0) break;
      units.add(code);
    }
    return String.fromCharCodes(units);
  }

  static Uint8List _encodeTextFrame(String frameId, String value) {
    final textUnits = value.codeUnits;
    // Frame encoding 0x01: UTF-16LE with BOM (0xFF, 0xFE) for full Unicode safety.
    final payloadSize = 1 + 2 + (textUnits.length * 2) + 2;
    final out = BytesBuilder(copy: false);
    out.add(ascii.encode(frameId));
    out.add([
      (payloadSize >> 24) & 0xFF,
      (payloadSize >> 16) & 0xFF,
      (payloadSize >> 8) & 0xFF,
      payloadSize & 0xFF,
    ]);
    out.add(const [0x00, 0x00]); // ID3v2.3 frame flags
    out.add(const [0x01, 0xFF, 0xFE]); // UTF-16LE BOM
    for (final unit in textUnits) {
      out.addByte(unit & 0xFF);
      out.addByte((unit >> 8) & 0xFF);
    }
    out.add(const [0x00, 0x00]);
    return out.toBytes();
  }

  /// APIC frame (front cover, latin-1 description) for embedded artwork.
  static Uint8List _encodeApicFrame(List<int> imageBytes, String path) {
    final mime =
        path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
    final payload = BytesBuilder(copy: false)
      ..addByte(0x00) // text encoding: latin-1
      ..add(ascii.encode(mime))
      ..addByte(0x00) // MIME terminator
      ..addByte(0x03) // picture type: cover (front)
      ..addByte(0x00) // empty description terminator (latin-1)
      ..add(imageBytes);
    final body = payload.toBytes();
    final header = Uint8List.fromList([
      ...ascii.encode('APIC'),
      (body.length >> 24) & 0xFF,
      (body.length >> 16) & 0xFF,
      (body.length >> 8) & 0xFF,
      body.length & 0xFF,
      0x00, 0x00, // frame flags
    ]);
    return Uint8List.fromList([...header, ...body]);
  }

  /// Builds an ID3v2.3 header+frames byte array from [tags].
  static Uint8List buildId3v23TagBytes(AudioTagMetadata tags) {
    final frames = BytesBuilder(copy: false);
    if (tags.title.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TIT2', tags.title.trim()));
    }
    if (tags.artist.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TPE1', tags.artist.trim()));
    }
    if (tags.album.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TALB', tags.album.trim()));
    }
    if (tags.year != null && tags.year!.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TYER', tags.year!.trim()));
    }
    if (tags.genre != null && tags.genre!.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TCON', tags.genre!.trim()));
    }
    if (tags.trackNumber != null && tags.trackNumber!.trim().isNotEmpty) {
      frames.add(_encodeTextFrame('TRCK', tags.trackNumber!.trim()));
    }
    final coverPath = tags.coverPath;
    if (coverPath != null && coverPath.trim().isNotEmpty) {
      try {
        final cover = File(coverPath).readAsBytesSync();
        if (cover.isNotEmpty) {
          frames.add(_encodeApicFrame(cover, coverPath));
        }
      } catch (_) {}
    }
    final frameBytes = frames.toBytes();
    final header = Uint8List.fromList([
      0x49, 0x44, 0x33, // "ID3"
      0x03, 0x00, // v2.3
      0x00, // flags
      ...encodeSynchsafe(frameBytes.length),
    ]);
    return Uint8List.fromList([...header, ...frameBytes]);
  }

  /// Writes updated ID3v2.3 header onto an MP3 file without altering audio bytes.
  ///
  /// Uses a temp staging file and atomic/verified replacement so source audio is
  /// never corrupted or truncated on write failures.
  static Future<bool> writeMp3Id3Tags(File file, AudioTagMetadata tags) async {
    if (isBlockedPath(file.path) || !file.existsSync()) return false;
    if (!file.path.toLowerCase().endsWith('.mp3')) return false;

    final tempFile = File('${file.path}.makaw-tag-tmp');
    RandomAccessFile? src;
    IOSink? dst;
    try {
      final origLen = await file.length();
      src = await file.open(mode: FileMode.read);
      final audioOffset = computeId3v2Offset(src, origLen);
      await src.close();
      src = null;

      final tagBytes = buildId3v23TagBytes(tags);
      dst = tempFile.openWrite(mode: FileMode.write);
      dst.add(tagBytes);
      await dst.addStream(file.openRead(audioOffset));
      await dst.flush();
      await dst.close();
      dst = null;

      final expectedSize = tagBytes.length + (origLen - audioOffset);
      if (!tempFile.existsSync() || await tempFile.length() != expectedSize) {
        if (tempFile.existsSync()) await tempFile.delete();
        return false;
      }

      try {
        await tempFile.rename(file.path);
      } catch (_) {
        // Windows rename-over-existing fallback while keeping backup safety.
        final backupFile = File('${file.path}.makaw-tag-bak');
        await file.rename(backupFile.path);
        try {
          await tempFile.rename(file.path);
          if (backupFile.existsSync()) await backupFile.delete();
        } catch (e) {
          if (!file.existsSync() && backupFile.existsSync()) {
            await backupFile.rename(file.path);
          }
          rethrow;
        }
      }
      return true;
    } catch (_) {
      try {
        await dst?.close();
      } catch (_) {}
      try {
        await src?.close();
      } catch (_) {}
      try {
        if (tempFile.existsSync()) await tempFile.delete();
      } catch (_) {}
      return false;
    }
  }

  static Future<Map<String, AudioTagMetadata>> loadOverrides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(overridesPrefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final result = <String, AudioTagMetadata>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        if (isBlockedPath(key) || entry.value is! Map) continue;
        result[key] = AudioTagMetadata.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveOverride(
    String filePath,
    AudioTagMetadata tags,
  ) async {
    if (isBlockedPath(filePath)) return;
    try {
      final all = await loadOverrides();
      all[filePath] = tags;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        overridesPrefKey,
        jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
      );
    } catch (_) {}
  }

  static Future<void> clearOverride(String filePath) async {
    if (filePath.trim().isEmpty) return;
    try {
      final all = await loadOverrides();
      if (all.remove(filePath) != null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          overridesPrefKey,
          jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
        );
      }
    } catch (_) {}
  }
}
