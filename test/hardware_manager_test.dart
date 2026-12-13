import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/network/hardware_manager.dart';

/// Pure parsing / status-mapping tests only: no MethodChannel, no
/// platform. The channel itself needs a device/emulator to verify.
void main() {
  group('permissionStatusFromString', () {
    test('maps native replies', () {
      expect(
        HardwareManager.permissionStatusFromString('granted'),
        HardwareStatus.ok,
      );
      expect(
        HardwareManager.permissionStatusFromString('denied'),
        HardwareStatus.noPermission,
      );
      expect(
        HardwareManager.permissionStatusFromString('unsupported'),
        HardwareStatus.unsupported,
      );
    });

    test('null and unrecognised replies are unknown', () {
      expect(
        HardwareManager.permissionStatusFromString(null),
        HardwareStatus.unknown,
      );
      expect(
        HardwareManager.permissionStatusFromString('maybe'),
        HardwareStatus.unknown,
      );
      expect(
        HardwareManager.permissionStatusFromString(''),
        HardwareStatus.unknown,
      );
    });
  });

  group('bluetoothStatusFromString', () {
    test('maps native replies', () {
      expect(
        HardwareManager.bluetoothStatusFromString('enabled'),
        HardwareStatus.ok,
      );
      expect(
        HardwareManager.bluetoothStatusFromString('noPermission'),
        HardwareStatus.noPermission,
      );
      expect(
        HardwareManager.bluetoothStatusFromString('unsupported'),
        HardwareStatus.unsupported,
      );
    });

    test('disabled maps to unknown (enum has no disabled value)', () {
      expect(
        HardwareManager.bluetoothStatusFromString('disabled'),
        HardwareStatus.unknown,
      );
      expect(
        HardwareManager.bluetoothStatusFromString(null),
        HardwareStatus.unknown,
      );
      expect(
        HardwareManager.bluetoothStatusFromString('on'),
        HardwareStatus.unknown,
      );
    });
  });

  group('hotspotStatusFromValue', () {
    test('maps tri-state strings', () {
      expect(HardwareManager.hotspotStatusFromValue('enabled'), 'enabled');
      expect(HardwareManager.hotspotStatusFromValue('disabled'), 'disabled');
      expect(HardwareManager.hotspotStatusFromValue('unknown'), 'unknown');
    });

    test('accepts legacy bool replies', () {
      expect(HardwareManager.hotspotStatusFromValue(true), 'enabled');
      expect(HardwareManager.hotspotStatusFromValue(false), 'disabled');
    });

    test('anything else is unknown, never disabled', () {
      expect(HardwareManager.hotspotStatusFromValue(null), 'unknown');
      expect(HardwareManager.hotspotStatusFromValue(1), 'unknown');
      expect(HardwareManager.hotspotStatusFromValue('yes'), 'unknown');
    });
  });

  group('statusFromErrorCode', () {
    test('maps native error codes', () {
      expect(
        HardwareManager.statusFromErrorCode('NO_PERMISSION'),
        HardwareStatus.noPermission,
      );
      expect(
        HardwareManager.statusFromErrorCode('UNSUPPORTED'),
        HardwareStatus.unsupported,
      );
      expect(
        HardwareManager.statusFromErrorCode('UNAVAILABLE'),
        HardwareStatus.unsupported,
      );
      expect(
        HardwareManager.statusFromErrorCode('DISABLED'),
        HardwareStatus.unknown,
      );
      expect(
        HardwareManager.statusFromErrorCode('ERROR'),
        HardwareStatus.error,
      );
      expect(
        HardwareManager.statusFromErrorCode('SOMETHING_ELSE'),
        HardwareStatus.error,
      );
    });
  });

  group('parseBluetoothPeers', () {
    test('parses well-formed entries', () {
      final peers = HardwareManager.parseBluetoothPeers([
        {'name': 'Pixel 8', 'address': 'AA:BB:CC:DD:EE:FF'},
        {'name': 'Galaxy Tab', 'address': '11:22:33:44:55:66'},
      ]);
      expect(peers, hasLength(2));
      expect(peers.first.name, 'Pixel 8');
      expect(peers.first.address, 'AA:BB:CC:DD:EE:FF');
    });

    test('defaults a missing name but drops address-less entries', () {
      final peers = HardwareManager.parseBluetoothPeers([
        {'address': 'AA:BB:CC:DD:EE:FF'},
        {'name': 'No address'},
        {'name': 'Empty address', 'address': ''},
        'not a map',
        42,
      ]);
      expect(peers, hasLength(1));
      expect(peers.single.name, 'Bluetooth Device');
    });

    test('null and non-list input give an empty list', () {
      expect(HardwareManager.parseBluetoothPeers(null), isEmpty);
      expect(HardwareManager.parseBluetoothPeers('nope'), isEmpty);
      expect(HardwareManager.parseBluetoothPeers(const []), isEmpty);
    });
  });

  group('parseHotspotDevices', () {
    test('parses well-formed entries and drops IP-less ones', () {
      final devices = HardwareManager.parseHotspotDevices([
        {'ip': '192.168.43.10', 'mac': 'aa:bb:cc:dd:ee:ff', 'interface': 'ap0'},
        {'mac': '11:22:33:44:55:66', 'interface': 'ap0'},
        'junk',
      ]);
      expect(devices, hasLength(1));
      expect(devices.single.ip, '192.168.43.10');
      expect(devices.single.interface, 'ap0');
    });

    test('null input gives an empty list', () {
      expect(HardwareManager.parseHotspotDevices(null), isEmpty);
    });
  });

  group('parseNetworkInterfaces', () {
    test('parses native entries with typed values', () {
      final interfaces = HardwareManager.parseNetworkInterfaces([
        {
          'name': 'wlan0',
          'address': '192.168.1.20',
          'prefixLength': 24,
          'broadcast': '192.168.1.255',
        },
        {
          'name': 'ap0',
          'address': '192.168.43.1',
          'prefixLength': 24,
          'broadcast': '192.168.43.255',
        },
      ]);
      expect(interfaces, hasLength(2));
      expect(interfaces.first['name'], 'wlan0');
      expect(interfaces.first['prefixLength'], 24);
      expect(interfaces.first['prefixLength'], isA<int>());
      expect(interfaces.last['broadcast'], '192.168.43.255');
    });

    test('coerces string prefixLength and defaults missing fields', () {
      final interfaces = HardwareManager.parseNetworkInterfaces([
        {'name': 'wlan0', 'address': '10.0.0.5', 'prefixLength': '16'},
        {'name': 'bt-pan', 'address': '192.168.44.1'},
      ]);
      expect(interfaces[0]['prefixLength'], 16);
      expect(interfaces[0]['broadcast'], '');
      expect(interfaces[1]['prefixLength'], 24);
    });

    test('drops entries without name or address, and non-maps', () {
      final interfaces = HardwareManager.parseNetworkInterfaces([
        {'address': '192.168.1.20', 'prefixLength': 24},
        {'name': 'wlan0', 'prefixLength': 24},
        {'name': '', 'address': '192.168.1.20'},
        'wlan0',
        null,
      ]);
      expect(interfaces, isEmpty);
    });

    test('null and non-list input give an empty list', () {
      expect(HardwareManager.parseNetworkInterfaces(null), isEmpty);
      expect(HardwareManager.parseNetworkInterfaces(7), isEmpty);
    });
  });

  group('HardwareResult', () {
    test('isOk only for ok status', () {
      const ok = HardwareResult<List<BluetoothPeer>>(
        status: HardwareStatus.ok,
        value: [],
      );
      const denied = HardwareResult<List<BluetoothPeer>>(
        status: HardwareStatus.noPermission,
        value: [],
        message: 'BLUETOOTH_CONNECT permission not granted',
      );
      expect(ok.isOk, isTrue);
      expect(denied.isOk, isFalse);
      expect(denied.message, contains('BLUETOOTH_CONNECT'));
    });
  });
}
