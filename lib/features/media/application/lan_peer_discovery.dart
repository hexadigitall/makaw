import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Local Wi-Fi peer announcement for zero-account Makaw LAN handoff (`CN0`).
///
/// Advertises strictly reachability (`deviceName`, `host`, `port`) and NEVER
/// transmits pairing bearer tokens or file contents over UDP broadcast.
class LanPeerAnnouncement {
  final String deviceName;
  final String host;
  final int port;
  final int announcedAtMs;

  const LanPeerAnnouncement({
    required this.deviceName,
    required this.host,
    required this.port,
    required this.announcedAtMs,
  });

  /// Pre-populated `makaw-pair://` prefix awaiting user-entered pairing token.
  String get pairingPrefix => 'makaw-pair://$host:$port?token=';

  @override
  bool operator ==(Object other) =>
      other is LanPeerAnnouncement && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);
}

class LanPeerDiscoveryService {
  LanPeerDiscoveryService._();

  static const String protocolTag = 'makaw-companion-v1';
  static const int defaultBeaconPort = 47792;

  static Uint8List encodeAnnouncement(LanPeerAnnouncement peer) {
    final map = <String, dynamic>{
      'service': protocolTag,
      'name': peer.deviceName.trim(),
      'host': peer.host.trim(),
      'port': peer.port,
      'ts': peer.announcedAtMs,
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(map)));
  }

  static LanPeerAnnouncement? parseAnnouncement(
    List<int> bytes, {
    String? fallbackHost,
  }) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      if (decoded['service']?.toString() != protocolTag) return null;
      if (decoded['probe'] == true) return null;

      final name = (decoded['name']?.toString() ?? '').trim();
      final rawHost = (decoded['host']?.toString() ?? fallbackHost ?? '').trim();
      final port = (decoded['port'] as num?)?.toInt() ?? 0;
      if (name.isEmpty || rawHost.isEmpty || port < 1024 || port > 65535) {
        return null;
      }

      return LanPeerAnnouncement(
        deviceName: name,
        host: rawHost,
        port: port,
        announcedAtMs: (decoded['ts'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }

  /// Sends a lightweight UDP probe and collects unique companion announcements.
  static Future<List<LanPeerAnnouncement>> discoverPeers({
    Duration timeout = const Duration(seconds: 2),
    int port = defaultBeaconPort,
    InternetAddress? bindAddress,
    InternetAddress? targetAddress,
  }) async {
    final peers = <String, LanPeerAnnouncement>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;

      final completer = Completer<void>();
      final timer = Timer(timeout, () {
        if (!completer.isCompleted) completer.complete();
      });

      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dgram = socket?.receive();
        if (dgram == null) return;
        final parsed = parseAnnouncement(
          dgram.data,
          fallbackHost: dgram.address.address,
        );
        if (parsed != null) {
          peers['${parsed.host}:${parsed.port}'] = parsed;
        }
      });

      final probeBytes = utf8.encode(
        jsonEncode({'service': protocolTag, 'probe': true}),
      );
      try {
        socket.send(
          probeBytes,
          targetAddress ?? InternetAddress('255.255.255.255'),
          port,
        );
      } catch (_) {
        // Ignore broadcast send restriction on restricted interfaces cleanly.
      }

      await completer.future;
      timer.cancel();
      await sub.cancel();
    } catch (_) {
      // Never crash callers on sandboxed or offline sockets.
    } finally {
      try {
        socket?.close();
      } catch (_) {}
    }
    return peers.values.toList();
  }

  /// Starts a UDP responder replying to discovery probes without exposing tokens.
  static Future<RawDatagramSocket?> startBeaconResponder({
    required String deviceName,
    required int companionPort,
    required String advertiseHost,
    int beaconPort = defaultBeaconPort,
    InternetAddress? bindAddress,
  }) async {
    try {
      final socket = await RawDatagramSocket.bind(
        bindAddress ?? InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
      );
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dgram = socket.receive();
        if (dgram == null) return;
        try {
          final decoded = jsonDecode(utf8.decode(dgram.data));
          if (decoded is Map &&
              decoded['service'] == protocolTag &&
              decoded['probe'] == true) {
            final reply = encodeAnnouncement(
              LanPeerAnnouncement(
                deviceName: deviceName,
                host: advertiseHost,
                port: companionPort,
                announcedAtMs: DateTime.now().millisecondsSinceEpoch,
              ),
            );
            socket.send(reply, dgram.address, dgram.port);
          }
        } catch (_) {}
      });
      return socket;
    } catch (_) {
      return null;
    }
  }
}
