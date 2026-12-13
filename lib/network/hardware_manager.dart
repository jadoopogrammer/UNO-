import 'package:flutter/services.dart';

class HotspotDevice {
  final String ip;
  final String mac;
  final String interface;

  HotspotDevice({
    required this.ip,
    required this.mac,
    required this.interface,
  });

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

  BluetoothPeer({
    required this.name,
    required this.address,
  });

  factory BluetoothPeer.fromMap(Map<dynamic, dynamic> map) {
    return BluetoothPeer(
      name: map['name']?.toString() ?? 'Bluetooth Device',
      address: map['address']?.toString() ?? '',
    );
  }
}

class HardwareManager {
  static const MethodChannel _channel =
      MethodChannel('com.unomaster.uno_game/hardware');

  /// Acquires Android Wi-Fi MulticastLock so UDP broadcast/multicast packets are not filtered by Wi-Fi chip
  static Future<bool> acquireMulticastLock() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('acquireMulticastLock');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Releases Android Wi-Fi MulticastLock
  static Future<bool> releaseMulticastLock() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('releaseMulticastLock');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Checks if device Bluetooth is currently turned on
  static Future<bool> isBluetoothEnabled() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('isBluetoothEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Checks if Mobile Hotspot is currently enabled
  static Future<bool> isHotspotEnabled() async {
    try {
      final bool? result = await _channel.invokeMethod<bool>('isHotspotEnabled');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Retrieves list of devices connected to the phone's mobile hotspot from ARP table
  static Future<List<HotspotDevice>> getHotspotDevices() async {
    try {
      final List<dynamic>? result =
          await _channel.invokeMethod<List<dynamic>>('getHotspotDevices');
      if (result == null) return [];
      return result
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => HotspotDevice.fromMap(m))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Retrieves list of paired Bluetooth devices
  static Future<List<BluetoothPeer>> getPairedBluetoothDevices() async {
    try {
      final List<dynamic>? result =
          await _channel.invokeMethod<List<dynamic>>('getPairedBluetoothDevices');
      if (result == null) return [];
      return result
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => BluetoothPeer.fromMap(m))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Opens Android Tethering & Portable Hotspot settings directly
  static Future<void> openHotspotSettings() async {
    try {
      await _channel.invokeMethod('openHotspotSettings');
    } catch (_) {}
  }

  /// Opens Android Bluetooth settings directly
  static Future<void> openBluetoothSettings() async {
    try {
      await _channel.invokeMethod('openBluetoothSettings');
    } catch (_) {}
  }

  /// Opens Android Wi-Fi settings directly
  static Future<void> openWifiSettings() async {
    try {
      await _channel.invokeMethod('openWifiSettings');
    } catch (_) {}
  }
}
