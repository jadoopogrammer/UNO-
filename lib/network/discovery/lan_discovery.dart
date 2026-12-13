import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../hardware_manager.dart';

class DiscoveredRoom {
  final String gameId;
  final String hostName;
  final String ipAddress;
  final int port;
  final int playersCount;
  final int maxPlayers;
  final String modeTag;
  final DateTime lastSeen;

  DiscoveredRoom({
    required this.gameId,
    required this.hostName,
    required this.ipAddress,
    required this.port,
    this.playersCount = 1,
    this.maxPlayers = 8,
    this.modeTag = 'LAN',
    required this.lastSeen,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoveredRoom &&
          runtimeType == other.runtimeType &&
          ipAddress == other.ipAddress &&
          port == other.port;

  @override
  int get hashCode => Object.hash(ipAddress, port);
}

class LanDiscovery {
  static const int broadcastPort = 8888;
  static const String prefix = 'UNOGAME';
  static const String clientProbePrefix = 'UNOCLIENT_PROBE';

  RawDatagramSocket? _socket;
  Timer? _beaconTimer;
  Timer? _probeTimer;
  HttpClient? _httpClient;
  bool _isProbing = false;

  /// Starts broadcasting room availability on the local subnet (for the Host)
  Future<void> startBroadcasting({
    required String gameId,
    required String hostName,
    required int port,
  }) async {
    stop();
    await HardwareManager.acquireMulticastLock();

    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        broadcastPort,
        reuseAddress: true,
      );
      _socket?.broadcastEnabled = true;

      final beaconMessage = '$prefix|$gameId|$hostName|$port';
      final beaconData = utf8.encode(beaconMessage);

      // Listen for direct client probe pings
      _socket?.listen((event) {
        if (event == RawSocketEvent.read) {
          final datagram = _socket?.receive();
          if (datagram != null) {
            try {
              final raw = utf8.decode(datagram.data);
              if (raw.startsWith(clientProbePrefix)) {
                // Client probed us - immediately send beacon back to the client directly
                _socket?.send(beaconData, datagram.address, broadcastPort);
              }
            } catch (_) {}
          }
        }
      });

      // Periodic broadcast timer (every 1.2s)
      _beaconTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) async {
        try {
          // 1. Universal broadcast
          _socket?.send(
            beaconData,
            InternetAddress('255.255.255.255'),
            broadcastPort,
          );

          // 2. Specific Subnet Broadcasts (e.g. 192.168.43.255, 192.168.1.255)
          final subnets = await _getSubnetBroadcastAddresses();
          for (final subnetAddr in subnets) {
            try {
              _socket?.send(
                beaconData,
                InternetAddress(subnetAddr),
                broadcastPort,
              );
            } catch (_) {}
          }
        } catch (_) {}
      });
    } catch (_) {}
  }

  /// Listens for room beacons on the local subnet and probes common gateway subnets (for Clients)
  Stream<DiscoveredRoom> startListening() {
    final controller = StreamController<DiscoveredRoom>.broadcast();
    final discoveredMap = <String, DiscoveredRoom>{};

    void addRoom(DiscoveredRoom room) {
      discoveredMap[room.ipAddress] = room;
      if (!controller.isClosed) {
        controller.add(room);
      }
    }

    HardwareManager.acquireMulticastLock();

    // 1. UDP Broadcast Listener (Port 8888)
    RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      broadcastPort,
      reuseAddress: true,
    ).then((socket) {
      _socket = socket;
      socket.broadcastEnabled = true;

      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final datagram = socket.receive();
          if (datagram != null) {
            try {
              final raw = utf8.decode(datagram.data);
              final parts = raw.split('|');
              if (parts.length >= 4 && parts[0] == prefix) {
                final room = DiscoveredRoom(
                  gameId: parts[1],
                  hostName: parts[2],
                  ipAddress: datagram.address.address,
                  port: int.tryParse(parts[3]) ?? 8080,
                  modeTag: datagram.address.address.startsWith('192.168.43.')
                      ? 'Hotspot'
                      : 'Wi-Fi / LAN',
                  lastSeen: DateTime.now(),
                );
                addRoom(room);
              }
            } catch (_) {}
          }
        }
      });

      // Send initial probe to trigger immediate response from host
      _sendClientProbe();
    }).catchError((_) {});

    // 2. Active Gateway & Subnet Prober (Handles Android Hotspots & Wi-Fi isolation)
    _httpClient = HttpClient()..connectionTimeout = const Duration(milliseconds: 600);

    // Initial probe immediately, then periodically every 1.5 seconds
    _runComprehensiveSubnetProbe(addRoom);
    _probeTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) {
      _sendClientProbe();
      _runComprehensiveSubnetProbe(addRoom);
    });

    return controller.stream;
  }

  void _sendClientProbe() {
    try {
      final probeData = utf8.encode('$clientProbePrefix|ping');
      _socket?.send(probeData, InternetAddress('255.255.255.255'), broadcastPort);
      _getSubnetBroadcastAddresses().then((subnets) {
        for (final subnet in subnets) {
          try {
            _socket?.send(probeData, InternetAddress(subnet), broadcastPort);
          } catch (_) {}
        }
      });
    } catch (_) {}
  }

  Future<void> _runComprehensiveSubnetProbe(void Function(DiscoveredRoom) onFound) async {
    if (_isProbing) return;
    _isProbing = true;

    try {
      final candidateIps = <String>{
        '192.168.43.1', // Android Hotspot Host Default Gateway
        '192.168.44.1', // Bluetooth Tethering Host Default Gateway
        '192.168.49.1', // Wi-Fi Direct
        '192.168.50.1',
        '192.168.225.1',
        '127.0.0.1',
      };

      final subnetsToScan = <String>[];

      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );

      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            final parts = addr.address.split('.');
            if (parts.length == 4) {
              final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
              candidateIps.add('$prefix.1'); // Router / Host candidate
              if (!subnetsToScan.contains(prefix)) {
                subnetsToScan.add(prefix);
              }
            }
          }
        }
      }

      // Fast check for priority candidates first
      await Future.wait(candidateIps.map((ip) => _probeHostAsync(ip, 8080, onFound)));

      // Fast parallel sweep of local subnet (e.g. 192.168.1.X or 192.168.43.X)
      for (final subnet in subnetsToScan) {
        // Probe in parallel batches of 25 IPs for low latency
        for (int start = 1; start <= 254; start += 25) {
          final batch = <Future>[];
          for (int i = start; i < start + 25 && i <= 254; i++) {
            final targetIp = '$subnet.$i';
            if (!candidateIps.contains(targetIp)) {
              batch.add(_probeHostAsync(targetIp, 8080, onFound));
            }
          }
          await Future.wait(batch);
        }
      }
    } catch (_) {
    } finally {
      _isProbing = false;
    }
  }

  Future<void> _probeHostAsync(
    String ip,
    int port,
    void Function(DiscoveredRoom) onFound,
  ) async {
    try {
      final client = _httpClient;
      if (client == null) return;
      final request = await client.getUrl(Uri.parse('http://$ip:$port/'));
      final response = await request.close().timeout(const Duration(milliseconds: 500));
      if (response.statusCode == 200) {
        final body = await response.transform(utf8.decoder).join();
        final data = jsonDecode(body) as Map<String, dynamic>;
        if (data.containsKey('gameId') && data.containsKey('hostName')) {
          final room = DiscoveredRoom(
            gameId: data['gameId'] as String,
            hostName: data['hostName'] as String,
            ipAddress: ip,
            port: (data['port'] as int?) ?? port,
            playersCount: (data['players'] as int?) ?? 1,
            maxPlayers: (data['maxPlayers'] as int?) ?? 8,
            modeTag: ip.startsWith('192.168.43.')
                ? 'Hotspot'
                : (ip.startsWith('192.168.44.') ? 'Bluetooth PAN' : 'Wi-Fi'),
            lastSeen: DateTime.now(),
          );
          onFound(room);
        }
      }
    } catch (_) {}
  }

  Future<List<String>> _getSubnetBroadcastAddresses() async {
    final list = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            final parts = addr.address.split('.');
            if (parts.length == 4) {
              list.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
            }
          }
        }
      }
    } catch (_) {}
    return list;
  }

  void stop() {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _probeTimer?.cancel();
    _probeTimer = null;
    _httpClient?.close(force: true);
    _httpClient = null;
    _socket?.close();
    _socket = null;
    _isProbing = false;
    HardwareManager.releaseMulticastLock();
  }
}
