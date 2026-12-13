enum ConnectionMode { hotspot, wifi, bluetooth }

extension ConnectionModeExtension on ConnectionMode {
  String get title {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'Personal Hotspot';
      case ConnectionMode.wifi:
        return 'Local Wi-Fi';
      case ConnectionMode.bluetooth:
        return 'Bluetooth Tethering Assist';
    }
  }

  String get shortTag {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'HOTSPOT MODE';
      case ConnectionMode.wifi:
        return 'WI-FI MODE';
      case ConnectionMode.bluetooth:
        return 'BLUETOOTH TETHERING';
    }
  }

  String get description {
    switch (this) {
      case ConnectionMode.hotspot:
        return 'Host creates a phone hotspot (no internet/data needed). Friends join host hotspot.';
      case ConnectionMode.wifi:
        return 'All players must be connected to the exact same Wi-Fi router.';
      case ConnectionMode.bluetooth:
        return 'Bluetooth tethering creates a local network; the game connects over that network, not directly over Bluetooth.';
    }
  }
}
