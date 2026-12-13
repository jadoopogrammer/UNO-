import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Outcome of a hardware operation (audit M-06/L-07).
///
/// The old API returned a bare `bool`/empty list for every failure, so
/// "Bluetooth is off", "permission denied", "no Bluetooth hardware" and
/// "channel broken" were indistinguishable. New APIs return this status
/// (directly or inside [HardwareResult]); the old bool/list methods are
/// kept as wrappers for existing UI and keep their old behaviour.
///
/// Mapping for [HardwareManager.bluetoothStatus]:
/// `ok` = enabled, `noPermission` = BLUETOOTH_CONNECT not granted
/// (Android 12+), `unsupported` = no Bluetooth adapter / no platform
/// implementation, `unknown` = adapter present but disabled (or an
/// unrecognised native reply), `error` = channel failure. Use
/// [HardwareManager.isBluetoothEnabled] when only on/off matters.
enum HardwareStatus { ok, unsupported, noPermission, error, unknown }

/// A [HardwareStatus] plus the value produced when it succeeded.
class HardwareResult<T> {
  final HardwareStatus status;
  final T? value;
  final String? message;

  const HardwareResult({required this.status, this.value, this.message});

  bool get isOk => status == HardwareStatus.ok;

  @override
  String toString() =>
      'HardwareResult(status: $status, value: $value, message: $message)';
}

class HotspotDevice {
  final String ip;
  final String mac;
  final String interface;

  HotspotDevice({required this.ip, required this.mac, required this.interface});

  factory HotspotDevice.fromMap(Map<dynamic, dynamic> map) {
    return HotspotDevice(
      ip: map['ip']?.toString() ?? '',
      mac: map['mac']?.toString() ?? '',
      interface: map['interface']?.toString() ?? '',
    );
  }
}

class BluetoothPeer {
  final String name;
  final String address;

  BluetoothPeer({required this.name, required this.address});

  factory BluetoothPeer.fromMap(Map<dynamic, dynamic> map) {
    return BluetoothPeer(
      name: map['name']?.toString() ?? 'Bluetooth Device',
      address: map['address']?.toString() ?? '',
    );
  }
}

class HardwareManager {
  static const MethodChannel _channel = MethodChannel(
    'com.unomaster.uno_game/hardware',
  );

  static void _log(String message) => debugPrint('[HardwareManager] $message');

  // ------------------------------------------------------------------
  // Pure parsing / status mapping (unit-tested, no channel involved)
  // ------------------------------------------------------------------

  /// Native `requestBluetoothPermissions` reply -> status.
  /// `granted` -> ok, `denied` -> noPermission,
  /// `unsupported` -> unsupported, anything else -> unknown.
  static HardwareStatus permissionStatusFromString(String? value) {
    switch (value) {
      case 'granted':
        return HardwareStatus.ok;
      case 'denied':
        return HardwareStatus.noPermission;
      case 'unsupported':
        return HardwareStatus.unsupported;
      default:
        return HardwareStatus.unknown;
    }
  }

  /// Native `getBluetoothStatus` reply -> status. See [HardwareStatus]
  /// for the mapping; note `disabled` maps to `unknown` because the
  /// status enum has no dedicated disabled value.
  static HardwareStatus bluetoothStatusFromString(String? value) {
    switch (value) {
      case 'enabled':
        return HardwareStatus.ok;
      case 'noPermission':
        return HardwareStatus.noPermission;
      case 'unsupported':
        return HardwareStatus.unsupported;
      case 'disabled':
        return HardwareStatus.unknown;
      default:
        return HardwareStatus.unknown;
    }
  }

  /// Native `isHotspotEnabled` reply -> 'enabled' | 'disabled' |
  /// 'unknown'. Accepts the legacy bool reply too (true -> enabled,
  /// false -> disabled) so a mismatched native build still parses.
  static String hotspotStatusFromValue(Object? value) {
    if (value == true || value == 'enabled') return 'enabled';
    if (value == false || value == 'disabled') return 'disabled';
    return 'unknown';
  }

  /// PlatformException code from the native side -> status.
  static HardwareStatus statusFromErrorCode(String code) {
    switch (code) {
      case 'NO_PERMISSION':
        return HardwareStatus.noPermission;
      case 'UNSUPPORTED':
      case 'UNAVAILABLE':
        return HardwareStatus.unsupported;
      case 'DISABLED':
        return HardwareStatus.unknown;
      default:
        return HardwareStatus.error;
    }
  }

  /// Parses the native paired-device list, skipping malformed entries
  /// and entries without an address.
  static List<BluetoothPeer> parseBluetoothPeers(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map<dynamic, dynamic>>()
        .map(BluetoothPeer.fromMap)
        .where((peer) => peer.address.isNotEmpty)
        .toList();
  }

  /// Parses the native hotspot-client (ARP) list, skipping malformed
  /// entries and entries without an IP.
  static List<HotspotDevice> parseHotspotDevices(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map<dynamic, dynamic>>()
        .map(HotspotDevice.fromMap)
        .where((device) => device.ip.isNotEmpty)
        .toList();
  }

  /// Parses the native network-interface list into maps with keys
  /// `name` (String), `address` (String), `prefixLength` (int) and
  /// `broadcast` (String). Entries missing a name or address are
  /// skipped; a missing/invalid prefixLength becomes 24 and a
  /// missing broadcast becomes the empty string.
  static List<Map<String, dynamic>> parseNetworkInterfaces(Object? value) {
    if (value is! List) return const [];
    final interfaces = <Map<String, dynamic>>[];
    for (final entry in value) {
      if (entry is! Map) continue;
      final name = entry['name']?.toString() ?? '';
      final address = entry['address']?.toString() ?? '';
      if (name.isEmpty || address.isEmpty) continue;
      final rawPrefix = entry['prefixLength'];
      final prefixLength = rawPrefix is num
          ? rawPrefix.toInt()
          : int.tryParse(rawPrefix?.toString() ?? '') ?? 24;
      interfaces.add(<String, dynamic>{
        'name': name,
        'address': address,
        'prefixLength': prefixLength,
        'broadcast': entry['broadcast']?.toString() ?? '',
      });
    }
    return interfaces;
  }

  // ------------------------------------------------------------------
  // Typed APIs (audit M-06/L-07, M-09)
  // ------------------------------------------------------------------

  /// Requests BLUETOOTH_CONNECT at runtime on Android 12+ (shows the
  /// system dialog). Pre-Android-12 this resolves to
  /// [HardwareStatus.ok] immediately (legacy install-time permission).
  /// BLUETOOTH_SCAN is not requested: the app never scans, it uses
  /// pairing + Bluetooth tethering, and the paired list only needs
  /// CONNECT.
  static Future<HardwareStatus> requestBluetoothPermissions() async {
    try {
      final String? result = await _channel.invokeMethod<String>(
        'requestBluetoothPermissions',
      );
      final status = permissionStatusFromString(result);
      _log('requestBluetoothPermissions -> $result ($status)');
      return status;
    } on MissingPluginException catch (e) {
      _log('requestBluetoothPermissions unsupported: $e');
      return HardwareStatus.unsupported;
    } on PlatformException catch (e) {
      _log('requestBluetoothPermissions error ${e.code}: ${e.message}');
      return statusFromErrorCode(e.code);
    } catch (e) {
      _log('requestBluetoothPermissions failed: $e');
      return HardwareStatus.error;
    }
  }

  /// Bluetooth state as a [HardwareStatus]; see the enum docs for the
  /// exact mapping (ok = enabled, unknown includes disabled).
  static Future<HardwareStatus> bluetoothStatus() async {
    try {
      final String? result = await _channel.invokeMethod<String>(
        'getBluetoothStatus',
      );
      final status = bluetoothStatusFromString(result);
      _log('bluetoothStatus -> $result ($status)');
      return status;
    } on MissingPluginException catch (e) {
      _log('bluetoothStatus unsupported: $e');
      return HardwareStatus.unsupported;
    } on PlatformException catch (e) {
      _log('bluetoothStatus error ${e.code}: ${e.message}');
      return statusFromErrorCode(e.code);
    } catch (e) {
      _log('bluetoothStatus failed: $e');
      return HardwareStatus.error;
    }
  }

  /// Paired Bluetooth devices with a typed status. On failure `value`
  /// is an empty list and `status` says why: `noPermission` (ask via
  /// [requestBluetoothPermissions] first), `unsupported` (no adapter),
  /// or `error`. An `ok` result with an empty list means Bluetooth is
  /// off or nothing is paired; [bluetoothStatus] distinguishes those.
  static Future<HardwareResult<List<BluetoothPeer>>>
  pairedBluetoothDevices() async {
    try {
      final List<dynamic>? result = await _channel.invokeMethod<List<dynamic>>(
        'getPairedBluetoothDevices',
      );
      return HardwareResult(
        status: HardwareStatus.ok,
        value: parseBluetoothPeers(result),
      );
    } on MissingPluginException catch (e) {
      _log('pairedBluetoothDevices unsupported: $e');
      return HardwareResult(
        status: HardwareStatus.unsupported,
        value: const [],
        message: e.toString(),
      );
    } on PlatformException catch (e) {
      _log('pairedBluetoothDevices error ${e.code}: ${e.message}');
      return HardwareResult(
        status: statusFromErrorCode(e.code),
        value: const [],
        message: e.message,
      );
    } catch (e) {
      _log('pairedBluetoothDevices failed: $e');
      return HardwareResult(
        status: HardwareStatus.error,
        value: const [],
        message: e.toString(),
      );
    }
  }

  /// Hotspot state: 'enabled' | 'disabled' | 'unknown' (audit M-07).
  /// Android has no public soft-AP API, so 'unknown' is a real answer
  /// on many devices and must not be shown to the user as "off".
  static Future<String> hotspotStatus() async {
    try {
      final Object? result = await _channel.invokeMethod<Object>(
        'isHotspotEnabled',
      );
      final status = hotspotStatusFromValue(result);
      _log('hotspotStatus -> $result ($status)');
      return status;
    } catch (e) {
      _log('hotspotStatus failed: $e');
      return 'unknown';
    }
  }

  /// Hotspot clients from the ARP table, with a typed status.
  /// Best-effort/optional only (audit M-08): /proc/net/arp is
  /// restricted on Android 10+, so an `ok` empty list usually means
  /// "cannot tell", not "no clients". Never use this as the only
  /// discovery mechanism.
  static Future<HardwareResult<List<HotspotDevice>>> hotspotDevices() async {
    try {
      final List<dynamic>? result = await _channel.invokeMethod<List<dynamic>>(
        'getHotspotDevices',
      );
      return HardwareResult(
        status: HardwareStatus.ok,
        value: parseHotspotDevices(result),
      );
    } on MissingPluginException catch (e) {
      _log('hotspotDevices unsupported: $e');
      return HardwareResult(
        status: HardwareStatus.unsupported,
        value: const [],
        message: e.toString(),
      );
    } on PlatformException catch (e) {
      _log('hotspotDevices error ${e.code}: ${e.message}');
      return HardwareResult(
        status: statusFromErrorCode(e.code),
        value: const [],
        message: e.message,
      );
    } catch (e) {
      _log('hotspotDevices failed: $e');
      return HardwareResult(
        status: HardwareStatus.error,
        value: const [],
        message: e.toString(),
      );
    }
  }

  /// App-private files directory (Android `filesDir`), or null when
  /// unavailable. Logged on failure instead of failing silently.
  static Future<String?> appFilesDir() async {
    try {
      final String? result = await _channel.invokeMethod<String>(
        'getAppFilesDir',
      );
      if (result == null || result.isEmpty) {
        _log('appFilesDir -> empty result');
        return null;
      }
      return result;
    } catch (e) {
      _log('appFilesDir failed: $e');
      return null;
    }
  }

  /// Up, non-loopback IPv4 interfaces as maps with keys `name`,
  /// `address`, `prefixLength`, `broadcast`, for subnet-directed
  /// broadcast discovery. Empty list on error (logged).
  static Future<List<Map<String, dynamic>>> networkInterfaces() async {
    try {
      final List<dynamic>? result = await _channel.invokeMethod<List<dynamic>>(
        'getNetworkInterfaces',
      );
      return parseNetworkInterfaces(result);
    } catch (e) {
      _log('networkInterfaces failed: $e');
      return const [];
    }
  }

  // ------------------------------------------------------------------
  // Legacy wrappers (existing UI; behaviour unchanged)
  // ------------------------------------------------------------------

  /// Acquires Android Wi-Fi MulticastLock so UDP broadcast/multicast
  /// packets are not filtered by the Wi-Fi chip.
  static Future<bool> acquireMulticastLock() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'acquireMulticastLock',
      );
      return result ?? false;
    } catch (e) {
      _log('acquireMulticastLock failed: $e');
      return false;
    }
  }

  /// Releases Android Wi-Fi MulticastLock.
  static Future<bool> releaseMulticastLock() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'releaseMulticastLock',
      );
      return result ?? false;
    } catch (e) {
      _log('releaseMulticastLock failed: $e');
      return false;
    }
  }

  /// Checks if device Bluetooth is currently turned on. False also
  /// covers unsupported/no-permission/error; use [bluetoothStatus] to
  /// tell those apart.
  static Future<bool> isBluetoothEnabled() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'isBluetoothEnabled',
      );
      return result ?? false;
    } catch (e) {
      _log('isBluetoothEnabled failed: $e');
      return false;
    }
  }

  /// Checks if the mobile hotspot is currently enabled. 'unknown'
  /// (cannot determine, common on Android 10+) maps to false here for
  /// compatibility; use [hotspotStatus] for the honest tri-state.
  static Future<bool> isHotspotEnabled() async {
    return await hotspotStatus() == 'enabled';
  }

  /// Devices connected to the phone's mobile hotspot, from the ARP
  /// table. Best-effort only; see [hotspotDevices].
  static Future<List<HotspotDevice>> getHotspotDevices() async {
    final result = await hotspotDevices();
    return result.value ?? const [];
  }

  /// Paired Bluetooth devices; empty on any failure. Use
  /// [pairedBluetoothDevices] to learn why it is empty.
  static Future<List<BluetoothPeer>> getPairedBluetoothDevices() async {
    final result = await pairedBluetoothDevices();
    return result.value ?? const [];
  }

  /// Opens Android Tethering & Portable Hotspot settings directly.
  static Future<void> openHotspotSettings() async {
    try {
      await _channel.invokeMethod('openHotspotSettings');
    } catch (e) {
      _log('openHotspotSettings failed: $e');
    }
  }

  /// Opens Android Bluetooth settings directly.
  static Future<void> openBluetoothSettings() async {
    try {
      await _channel.invokeMethod('openBluetoothSettings');
    } catch (e) {
      _log('openBluetoothSettings failed: $e');
    }
  }

  /// Opens Android Wi-Fi settings directly.
  static Future<void> openWifiSettings() async {
    try {
      await _channel.invokeMethod('openWifiSettings');
    } catch (e) {
      _log('openWifiSettings failed: $e');
    }
  }
}
