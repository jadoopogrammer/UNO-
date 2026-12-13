import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/services.dart';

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

/// One local IPv4 interface, as reported by the native side
/// (`getNetworkInterfaces`) or the Dart fallback.
class _InterfaceInfo {
  final String name;
  final String address;

  /// CIDR prefix length, or null when unknown (Dart fallback). Broadcast
  /// and subnet math then assume /24 — see [LanDiscovery._effectivePrefix].
  final int? prefixLength;

  /// Broadcast address reported natively, when available.
  final String? broadcast;

  const _InterfaceInfo({
    required this.name,
    required this.address,
    this.prefixLength,
    this.broadcast,
  });
}

/// LAN room discovery.
///
/// UDP is the primary mechanism in both directions:
///  * Host: broadcasts a `UNOGAME|gameId|hostName|port` beacon every
///    [beaconInterval] to 255.255.255.255 and each interface's subnet
///    broadcast address (computed from the real prefix length), and
///    answers client probes unicast. The room code is never in the beacon.
///  * Client: listens for beacons and sends a `UNOCLIENT_PROBE` broadcast
///    every [udpProbeInterval] so hosts reply immediately.
///
/// HTTP subnet probing (GET `http://<ip>:8080/`) is only a fallback for
/// networks where broadcast is filtered (hotspot/AP isolation). It runs
/// far less often: first round after [httpProbeInitialInterval], then
/// every 4s backing off (4 -> 8 -> [httpProbeMaxInterval]) while nothing
/// is found, resetting to 4s as soon as any room is seen (UDP or HTTP).
/// Each round probes at most [maxCandidatesPerRound] IPs with at most
/// [maxConcurrentProbes] requests in flight and a [httpProbeTimeout]
/// timeout: known gateways and each interface's gateway first, then a
/// rotating window of own-subnet hosts (only for /24-or-smaller subnets,
/// so a /16 never turns into a 65k-host sweep).
class LanDiscovery {
  static const int broadcastPort = 8888;
  static const String prefix = 'UNOGAME';
  static const String clientProbePrefix = 'UNOCLIENT_PROBE';

  static const Duration beaconInterval = Duration(seconds: 2);
  static const Duration udpProbeInterval = Duration(seconds: 2);
  static const Duration httpProbeInitialInterval = Duration(seconds: 4);
  static const Duration httpProbeMaxInterval = Duration(seconds: 12);
  static const Duration httpProbeTimeout = Duration(milliseconds: 400);
  static const int maxConcurrentProbes = 16;
  static const int maxCandidatesPerRound = 64;

  /// Assumed prefix when the native interface list is unavailable and Dart
  /// cannot report one. Only a last resort: hotspot/Wi-Fi subnets in
  /// practice are /24, and the universal broadcast still goes out either
  /// way.
  static const int fallbackPrefixLength = 24;

  static const String _logTag = 'LanDiscovery';
  static const MethodChannel _hardwareChannel = MethodChannel(
    'com.unomaster.uno_game/hardware',
  );

  /// Well-known gateway/host addresses probed first every HTTP round:
  /// Android hotspot, Bluetooth tethering, Wi-Fi Direct, common hotspot
  /// variants, and loopback (emulator / same-device testing).
  static const List<String> _knownGateways = [
    '192.168.43.1',
    '192.168.44.1',
    '192.168.49.1',
    '192.168.50.1',
    '192.168.225.1',
    '127.0.0.1',
  ];

  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _socketSub;
  Timer? _beaconTimer;
  Timer? _udpProbeTimer;
  Timer? _httpProbeTimer;
  HttpClient? _httpClient;
  StreamController<DiscoveredRoom>? _listenController;

  /// Incremented on every stop/restart so async work from a previous
  /// session (socket bind, interface lookup, probe round) can tell it is
  /// stale and bail out instead of resurrecting timers/sockets.
  int _generation = 0;
  bool _multicastHeld = false;
  bool _isProbing = false;
  bool _foundSinceLastRound = false;
  Duration _httpProbeInterval = httpProbeInitialInterval;

  /// Per-subnet rotation cursor (network address -> next host offset) so
  /// successive HTTP rounds cover different slices of the subnet.
  final Map<int, int> _rotationOffsets = {};

  static void _log(String message, {Object? error, int level = 800}) {
    developer.log(message, name: _logTag, level: level, error: error);
  }

  bool _isCurrent(int generation) => generation == _generation;

  // --- Host: UDP beacon ---

  /// Starts broadcasting room availability on the local subnet (for the
  /// Host). Never throws: failures are logged (the server calls this
  /// without awaiting).
  Future<void> startBroadcasting({
    required String gameId,
    required String hostName,
    required int port,
  }) async {
    stop();
    final generation = _generation;
    await _acquireMulticastLock(generation);
    if (!_isCurrent(generation)) return;

    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        broadcastPort,
        reuseAddress: true,
      );
      if (!_isCurrent(generation)) {
        socket.close();
        return;
      }
      _socket = socket;
      socket.broadcastEnabled = true;

      // '|' is the field separator; keep the wire format parseable even
      // if a host name contains one. Format is unchanged:
      // UNOGAME|gameId|hostName|port (no room code).
      final safeGameId = gameId.replaceAll('|', ' ');
      final safeHostName = hostName.replaceAll('|', ' ');
      final beaconData = utf8.encode('$prefix|$safeGameId|$safeHostName|$port');

      // Answer direct client probes unicast, immediately.
      _socketSub = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          try {
            final raw = utf8.decode(datagram.data);
            if (raw.startsWith(clientProbePrefix)) {
              socket.send(beaconData, datagram.address, datagram.port);
            }
          } catch (e) {
            _log('Ignoring malformed UDP datagram', error: e, level: 500);
          }
        },
        onError: (Object e) =>
            _log('Beacon socket error', error: e, level: 900),
      );

      Future<void> sendBeacon() async {
        if (!_isCurrent(generation) || _socket != socket) return;
        try {
          socket.send(
            beaconData,
            InternetAddress('255.255.255.255'),
            broadcastPort,
          );
        } catch (e) {
          _log('Universal beacon send failed', error: e, level: 900);
        }
        for (final broadcast in await _broadcastAddresses()) {
          if (!_isCurrent(generation) || _socket != socket) return;
          try {
            socket.send(beaconData, InternetAddress(broadcast), broadcastPort);
          } catch (e) {
            _log('Beacon send to $broadcast failed', error: e, level: 500);
          }
        }
      }

      unawaited(sendBeacon());
      _beaconTimer = Timer.periodic(beaconInterval, (_) {
        unawaited(sendBeacon());
      });
      _log('Broadcasting beacon for game $safeGameId on port $port');
    } catch (e, stack) {
      developer.log(
        'Failed to start broadcasting',
        name: _logTag,
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }
  }

  // --- Client: UDP listen + probe, HTTP fallback ---

  /// Listens for room beacons on the local subnet (for Clients).
  ///
  /// Probing starts when the stream gets its first listener and stops
  /// when the last listener cancels (the lobby cancels on dispose and
  /// before each re-scan), so no timers/sockets outlive the UI. Calling
  /// [stop] also closes the stream.
  Stream<DiscoveredRoom> startListening() {
    stop();
    late StreamController<DiscoveredRoom> controller;
    controller = StreamController<DiscoveredRoom>.broadcast(
      onListen: () {
        // Use the generation current at listen time: a cancel/restart
        // cycle on this same stream bumps it via _stopSession.
        if (identical(_listenController, controller)) {
          unawaited(_startClientSession(_generation, controller));
        }
      },
      onCancel: () {
        // Last listener gone: stop probing but leave the controller open
        // so a later listener on this same stream can restart the session
        // via onListen. stop() is what closes the stream for good.
        if (identical(_listenController, controller)) {
          _stopSession(closeController: false);
        }
      },
    );
    _listenController = controller;
    return controller.stream;
  }

  Future<void> _startClientSession(
    int generation,
    StreamController<DiscoveredRoom> controller,
  ) async {
    if (_socket != null || _udpProbeTimer != null) return; // Already running.
    _httpProbeInterval = httpProbeInitialInterval;
    _foundSinceLastRound = false;
    _rotationOffsets.clear();

    await _acquireMulticastLock(generation);
    if (!_isCurrent(generation) || controller.isClosed) return;

    void addRoom(DiscoveredRoom room) {
      if (!_isCurrent(generation) || controller.isClosed) return;
      // Any sighting (UDP or HTTP) resets the HTTP backoff: a live room
      // means the fallback is worth running at full cadence.
      _foundSinceLastRound = true;
      _httpProbeInterval = httpProbeInitialInterval;
      controller.add(room);
    }

    // 1. UDP beacon listener (primary).
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        broadcastPort,
        reuseAddress: true,
      );
      if (!_isCurrent(generation) || controller.isClosed) {
        socket.close();
        return;
      }
      _socket = socket;
      socket.broadcastEnabled = true;
      _socketSub = socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          try {
            final parts = utf8.decode(datagram.data).split('|');
            if (parts.length >= 4 && parts[0] == prefix) {
              addRoom(
                DiscoveredRoom(
                  gameId: parts[1],
                  hostName: parts[2],
                  ipAddress: datagram.address.address,
                  port: int.tryParse(parts[3]) ?? 8080,
                  modeTag: datagram.address.address.startsWith('192.168.43.')
                      ? 'Hotspot'
                      : 'Wi-Fi / LAN',
                  lastSeen: DateTime.now(),
                ),
              );
            }
          } catch (e) {
            _log('Ignoring malformed beacon', error: e, level: 500);
          }
        },
        onError: (Object e) =>
            _log('Discovery socket error', error: e, level: 900),
      );
    } catch (e, stack) {
      // UDP unavailable (port taken, no permission): HTTP fallback below
      // still runs.
      developer.log(
        'Failed to bind UDP discovery socket; HTTP fallback only',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    }
    if (!_isCurrent(generation) || controller.isClosed) return;

    // UDP probe now and every udpProbeInterval: hosts answer unicast, so
    // this finds rooms even when their beacons are filtered inbound.
    unawaited(_sendClientProbe(generation));
    _udpProbeTimer = Timer.periodic(udpProbeInterval, (_) {
      unawaited(_sendClientProbe(generation));
    });

    // 2. HTTP subnet probe (fallback only). First round after the initial
    // interval, giving UDP a chance to find the room first.
    _httpClient = HttpClient()..connectionTimeout = httpProbeTimeout;
    _scheduleHttpProbeRound(generation, addRoom, httpProbeInitialInterval);
    _log('Listening for rooms (UDP primary, HTTP fallback)');
  }

  Future<void> _sendClientProbe(int generation) async {
    final socket = _socket;
    if (socket == null) return;
    final probeData = utf8.encode('$clientProbePrefix|ping');
    try {
      socket.send(probeData, InternetAddress('255.255.255.255'), broadcastPort);
    } catch (e) {
      _log('Universal client probe failed', error: e, level: 500);
    }
    for (final broadcast in await _broadcastAddresses()) {
      if (!_isCurrent(generation) || _socket != socket) return;
      try {
        socket.send(probeData, InternetAddress(broadcast), broadcastPort);
      } catch (e) {
        _log('Client probe to $broadcast failed', error: e, level: 500);
      }
    }
  }

  void _scheduleHttpProbeRound(
    int generation,
    void Function(DiscoveredRoom) onFound,
    Duration delay,
  ) {
    _httpProbeTimer?.cancel();
    _httpProbeTimer = Timer(delay, () {
      unawaited(_runHttpProbeRound(generation, onFound));
    });
  }

  Future<void> _runHttpProbeRound(
    int generation,
    void Function(DiscoveredRoom) onFound,
  ) async {
    if (!_isCurrent(generation) || _isProbing) return;
    _isProbing = true;
    try {
      final candidates = await _probeCandidates();
      if (!_isCurrent(generation)) return;
      _log(
        'HTTP probe round: ${candidates.length} candidates '
        '(interval ${_httpProbeInterval.inSeconds}s)',
        level: 500,
      );
      // Bounded concurrency: batches of at most maxConcurrentProbes.
      for (var i = 0; i < candidates.length; i += maxConcurrentProbes) {
        if (!_isCurrent(generation)) return;
        final batch = candidates.skip(i).take(maxConcurrentProbes);
        await Future.wait(
          batch.map((ip) => _probeHostAsync(ip, 8080, onFound)),
        );
      }
    } catch (e, stack) {
      developer.log(
        'HTTP probe round failed',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    } finally {
      // Only the current session may clear the flag; a stale round must
      // not unblock a second concurrent round in a newer session.
      if (_isCurrent(generation)) _isProbing = false;
    }

    if (!_isCurrent(generation)) return;
    // Backoff: double the interval (capped) while nothing is found;
    // addRoom() has already reset it to the initial interval on a find.
    if (!_foundSinceLastRound) {
      final doubled = _httpProbeInterval * 2;
      _httpProbeInterval = doubled > httpProbeMaxInterval
          ? httpProbeMaxInterval
          : doubled;
    }
    _foundSinceLastRound = false;
    _scheduleHttpProbeRound(generation, onFound, _httpProbeInterval);
  }

  /// Candidate IPs for one HTTP round, capped at [maxCandidatesPerRound]:
  /// known gateways, then each interface's gateway (network + 1), then a
  /// rotating window of own-subnet hosts for /24-or-smaller subnets.
  Future<List<String>> _probeCandidates() async {
    final candidates = <String>[..._knownGateways];
    final seen = candidates.toSet();

    void add(String ip) {
      if (candidates.length < maxCandidatesPerRound && seen.add(ip)) {
        candidates.add(ip);
      }
    }

    final interfaces = await _interfaces();
    // Gateways for every interface first, before any host sweep.
    for (final iface in interfaces) {
      final ip = _ipv4ToInt(iface.address);
      if (ip == null) continue;
      final network = ip & _mask(_effectivePrefix(iface));
      add(_intToIpv4(network + 1));
    }
    // Rotating host windows share whatever budget remains.
    for (final iface in interfaces) {
      if (candidates.length >= maxCandidatesPerRound) break;
      final prefixLength = _effectivePrefix(iface);
      // Only sweep subnets of /24 or smaller; on a larger subnet the
      // gateway + UDP broadcast are the targeted options.
      if (prefixLength < 24 || prefixLength > 30) continue;
      final ip = _ipv4ToInt(iface.address);
      if (ip == null) continue;
      final network = ip & _mask(prefixLength);
      final hostCount = (1 << (32 - prefixLength)) - 2; // excl. net/bcast
      if (hostCount <= 0) continue;
      final budget = maxCandidatesPerRound - candidates.length;
      final take = budget < hostCount ? budget : hostCount;
      var offset = (_rotationOffsets[network] ?? 0) % hostCount;
      var added = 0;
      var scanned = 0;
      while (added < take && scanned < hostCount) {
        final hostIp = network + 1 + offset;
        offset = (offset + 1) % hostCount;
        scanned++;
        if (hostIp == ip) continue; // Never probe ourselves.
        final before = candidates.length;
        add(_intToIpv4(hostIp));
        if (candidates.length > before) added++;
      }
      _rotationOffsets[network] = offset;
    }
    return candidates;
  }

  Future<void> _probeHostAsync(
    String ip,
    int port,
    void Function(DiscoveredRoom) onFound,
  ) async {
    HttpClientRequest? request;
    try {
      final client = _httpClient;
      if (client == null) return;
      request = await client
          .getUrl(Uri.parse('http://$ip:$port/'))
          .timeout(httpProbeTimeout);
      final response = await request.close().timeout(httpProbeTimeout);
      if (response.statusCode != 200) {
        await response.drain<void>().timeout(httpProbeTimeout);
        return;
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(httpProbeTimeout);
      final data = jsonDecode(body);
      if (data is! Map) return;
      final gameId = data['gameId'];
      final hostName = data['hostName'];
      if (gameId is! String || hostName is! String) return;
      int intOr(Object? value, int fallback) =>
          (value is num && value.isFinite) ? value.toInt() : fallback;
      onFound(
        DiscoveredRoom(
          gameId: gameId,
          hostName: hostName,
          ipAddress: ip,
          port: intOr(data['port'], port),
          playersCount: intOr(data['players'], 1),
          maxPlayers: intOr(data['maxPlayers'], 8),
          modeTag: ip.startsWith('192.168.43.')
              ? 'Hotspot'
              : (ip.startsWith('192.168.44.') ? 'Bluetooth PAN' : 'Wi-Fi'),
          lastSeen: DateTime.now(),
        ),
      );
    } catch (e) {
      // Expected for the overwhelming majority of candidates (no host
      // there): refused/timeout/not-our-server. Logged at fine level so
      // it is visible in debug logs without spamming at info.
      request?.abort();
      _log('HTTP probe $ip:$port no room', error: e, level: 500);
    }
  }

  // --- Interface / broadcast address resolution ---

  int _effectivePrefix(_InterfaceInfo iface) {
    final prefixLength = iface.prefixLength;
    if (prefixLength == null || prefixLength < 0 || prefixLength > 32) {
      return fallbackPrefixLength;
    }
    return prefixLength;
  }

  /// Subnet broadcast addresses for all interfaces, computed from the
  /// actual prefix length (native list first; Dart fallback assumes /24).
  Future<List<String>> _broadcastAddresses() async {
    final addresses = <String>{};
    for (final iface in await _interfaces()) {
      final native = iface.broadcast;
      if (native != null && _ipv4ToInt(native) != null) {
        addresses.add(native);
        continue;
      }
      final computed = broadcastFor(iface.address, _effectivePrefix(iface));
      if (computed != null) addresses.add(computed);
    }
    return addresses.toList();
  }

  /// Broadcast address for [ip] under [prefixLength], e.g.
  /// `broadcastFor('192.168.1.42', 24) == '192.168.1.255'` and
  /// `broadcastFor('10.0.5.42', 16) == '10.0.255.255'`.
  /// Returns null for a malformed IP or out-of-range prefix.
  static String? broadcastFor(String ip, int prefixLength) {
    final value = _ipv4ToInt(ip);
    if (value == null || prefixLength < 0 || prefixLength > 32) return null;
    return _intToIpv4(value | (~_mask(prefixLength) & 0xFFFFFFFF));
  }

  static int _mask(int prefixLength) =>
      prefixLength == 0 ? 0 : (0xFFFFFFFF << (32 - prefixLength)) & 0xFFFFFFFF;

  static int? _ipv4ToInt(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    var value = 0;
    for (final part in parts) {
      final octet = int.tryParse(part);
      if (octet == null || octet < 0 || octet > 255) return null;
      value = (value << 8) | octet;
    }
    return value;
  }

  static String _intToIpv4(int value) =>
      '${(value >> 24) & 0xFF}.${(value >> 16) & 0xFF}.'
      '${(value >> 8) & 0xFF}.${value & 0xFF}';

  /// Local IPv4 interfaces: native channel first (it knows the real
  /// prefix length and broadcast address), Dart [NetworkInterface] as
  /// fallback (address only; /24 assumed downstream).
  Future<List<_InterfaceInfo>> _interfaces() async {
    try {
      final result = await _hardwareChannel.invokeMethod<List<dynamic>>(
        'getNetworkInterfaces',
      );
      if (result != null && result.isNotEmpty) {
        final interfaces = <_InterfaceInfo>[];
        for (final entry in result) {
          if (entry is! Map) continue;
          final address = entry['address']?.toString();
          if (address == null || _ipv4ToInt(address) == null) continue;
          if (address.startsWith('127.') || address.startsWith('169.254.')) {
            continue;
          }
          final rawPrefix = entry['prefixLength'];
          interfaces.add(
            _InterfaceInfo(
              name: entry['name']?.toString() ?? '',
              address: address,
              prefixLength: rawPrefix is num
                  ? rawPrefix.toInt()
                  : int.tryParse(rawPrefix?.toString() ?? ''),
              broadcast: entry['broadcast']?.toString(),
            ),
          );
        }
        if (interfaces.isNotEmpty) return interfaces;
        _log('Native interface list had no usable IPv4 entries', level: 500);
      }
    } catch (e) {
      _log(
        'getNetworkInterfaces unavailable, using Dart fallback',
        error: e,
        level: 500,
      );
    }

    try {
      final interfaces = <_InterfaceInfo>[];
      final dartInterfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in dartInterfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            interfaces.add(
              _InterfaceInfo(name: iface.name, address: addr.address),
            );
          }
        }
      }
      return interfaces;
    } catch (e) {
      _log('NetworkInterface.list failed', error: e, level: 900);
      return const [];
    }
  }

  // --- Lifecycle ---

  Future<void> _acquireMulticastLock(int generation) async {
    final acquired = await HardwareManager.acquireMulticastLock();
    if (acquired && !_isCurrent(generation)) {
      // Session was stopped while acquiring: don't leak the lock.
      unawaited(HardwareManager.releaseMulticastLock());
      return;
    }
    if (acquired) _multicastHeld = true;
    _log('Multicast lock acquired=$acquired', level: 500);
  }

  /// Stops everything: timers, sockets, HTTP client, multicast lock, and
  /// closes the listening stream if one is open.
  void stop() => _stopSession(closeController: true);

  void _stopSession({required bool closeController}) {
    _generation++;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _udpProbeTimer?.cancel();
    _udpProbeTimer = null;
    _httpProbeTimer?.cancel();
    _httpProbeTimer = null;
    unawaited(
      _socketSub?.cancel().catchError((Object e) {
            _log('Socket subscription cancel failed', error: e, level: 500);
          }) ??
          Future.value(),
    );
    _socketSub = null;
    _socket?.close();
    _socket = null;
    _httpClient?.close(force: true);
    _httpClient = null;
    _isProbing = false;
    if (_multicastHeld) {
      _multicastHeld = false;
      unawaited(
        HardwareManager.releaseMulticastLock().catchError((Object e) {
          _log('Multicast lock release failed', error: e, level: 900);
          return false;
        }),
      );
    }
    if (closeController) {
      final controller = _listenController;
      _listenController = null;
      if (controller != null && !controller.isClosed) {
        unawaited(
          controller.close().catchError((Object e) {
            _log('Discovery stream close failed', error: e, level: 500);
          }),
        );
      }
    }
  }
}
