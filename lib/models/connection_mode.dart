enum ConnectionMode {
  hotspot,
  wifi,
  bluetooth,
}

extension ConnectionModeExtension on ConnectionMode {
  String get title {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'Personal Hotspot';
      case ConnectionMode.wifi:
        return 'Local Wi-Fi';
      case ConnectionMode.bluetooth:
        return 'Bluetooth P2P';
    }
  }

  String get shortTag {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'HOTSPOT MODE';
      case ConnectionMode.wifi:
        return 'WI-FI MODE';
      case ConnectionMode.bluetooth:
        return 'BLUETOOTH MODE';
    }
  }

  String get description {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'Host creates a phone hotspot (no internet/data needed). Friends join host hotspot.';
      case ConnectionMode.wifi:
        return 'All players must be connected to the exact same Wi-Fi router.';
      case ConnectionMode.bluetooth:
        return 'Host & peers connect offline directly via Bluetooth pairing.';
    }
  }
}
