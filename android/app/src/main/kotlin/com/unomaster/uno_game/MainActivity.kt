package com.unomaster.uno_game

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.FileReader
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    private val channelName = "com.unomaster.uno_game/hardware"
    private var multicastLock: WifiManager.MulticastLock? = null

    // Result of an in-flight requestBluetoothPermissions call, completed
    // from onRequestPermissionsResult. Only one request runs at a time.
    private var pendingBluetoothPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        acquireMulticastLock()
                        result.success(true)
                    }
                    "releaseMulticastLock" -> {
                        releaseMulticastLock()
                        result.success(true)
                    }
                    "isBluetoothEnabled" -> {
                        // Legacy bool API kept for existing UI. Prefer
                        // getBluetoothStatus, which distinguishes
                        // unsupported / noPermission / disabled.
                        result.success(
                            try {
                                bluetoothAdapter()?.isEnabled == true
                            } catch (e: SecurityException) {
                                Log.w(TAG, "isBluetoothEnabled: permission denied", e)
                                false
                            } catch (e: Exception) {
                                Log.w(TAG, "isBluetoothEnabled failed", e)
                                false
                            }
                        )
                    }
                    "getBluetoothStatus" -> result.success(bluetoothStatus())
                    "requestBluetoothPermissions" ->
                        requestBluetoothPermissions(result)
                    "isHotspotEnabled" -> {
                        // Returns String "enabled" | "disabled" | "unknown"
                        // (audit M-07). It used to return Boolean, where
                        // "could not determine" was silently reported as
                        // false. The Dart isHotspotEnabled() bool wrapper
                        // maps unknown -> false for existing UI.
                        result.success(hotspotStatus())
                    }
                    "getHotspotDevices" -> {
                        // Optional/best-effort only (audit M-08): never
                        // throws, empty list when the ARP table is not
                        // readable (the norm on Android 10+).
                        result.success(getHotspotConnectedDevices())
                    }
                    "getPairedBluetoothDevices" ->
                        getPairedBluetoothDevices(result)
                    "getAppFilesDir" -> {
                        try {
                            result.success(filesDir.absolutePath)
                        } catch (e: Exception) {
                            Log.w(TAG, "getAppFilesDir failed", e)
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "getNetworkInterfaces" -> {
                        try {
                            result.success(networkInterfaces())
                        } catch (e: Exception) {
                            Log.w(TAG, "getNetworkInterfaces failed", e)
                            result.error("ERROR", e.message, null)
                        }
                    }
                    "openHotspotSettings" -> {
                        try {
                            val intent = Intent()
                            intent.action = "android.settings.TETHER_SETTINGS"
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            try {
                                val intent = Intent(Settings.ACTION_WIRELESS_SETTINGS)
                                intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                                startActivity(intent)
                                result.success(true)
                            } catch (e2: Exception) {
                                result.error(
                                    "UNAVAILABLE",
                                    "Cannot open hotspot settings: ${e2.message}",
                                    null
                                )
                            }
                        }
                    }
                    "openBluetoothSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("UNAVAILABLE", e.message, null)
                        }
                    }
                    "openWifiSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_WIFI_SETTINGS)
                            intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("UNAVAILABLE", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ------------------------------------------------------------------
    // Bluetooth (audit M-09)
    // ------------------------------------------------------------------

    private fun bluetoothAdapter(): BluetoothAdapter? {
        return try {
            val manager =
                applicationContext.getSystemService(Context.BLUETOOTH_SERVICE)
                    as? BluetoothManager
            manager?.adapter
        } catch (e: Exception) {
            Log.w(TAG, "bluetoothAdapter lookup failed", e)
            null
        }
    }

    /**
     * BLUETOOTH_CONNECT is a runtime permission on Android 12+ (API 31).
     * Before that, the legacy BLUETOOTH permission was install-time, so
     * access is always granted. BLUETOOTH_SCAN is deliberately not
     * requested: the app never scans (Bluetooth mode uses pairing +
     * Bluetooth tethering), and the paired-device list only needs
     * BLUETOOTH_CONNECT.
     */
    private fun hasBluetoothConnectPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED
    }

    /** "enabled" | "disabled" | "unsupported" | "noPermission" */
    private fun bluetoothStatus(): String {
        val adapter = bluetoothAdapter() ?: return "unsupported"
        if (!hasBluetoothConnectPermission()) return "noPermission"
        return try {
            if (adapter.isEnabled) "enabled" else "disabled"
        } catch (e: SecurityException) {
            Log.w(TAG, "bluetoothStatus: permission denied", e)
            "noPermission"
        } catch (e: Exception) {
            Log.w(TAG, "bluetoothStatus failed", e)
            "disabled"
        }
    }

    /**
     * Completes [result] with "granted" | "denied" | "unsupported".
     * On Android 12+ this shows the system permission dialog for
     * BLUETOOTH_CONNECT and completes from onRequestPermissionsResult.
     */
    private fun requestBluetoothPermissions(result: MethodChannel.Result) {
        if (bluetoothAdapter() == null) {
            result.success("unsupported")
            return
        }
        if (hasBluetoothConnectPermission()) {
            // Covers pre-Android-12 as well: nothing to ask for.
            result.success("granted")
            return
        }
        // A previous request never got its callback (e.g. activity was
        // recreated); complete it as denied instead of leaking the
        // Dart future forever.
        pendingBluetoothPermissionResult?.success("denied")
        pendingBluetoothPermissionResult = result
        try {
            requestPermissions(
                arrayOf(Manifest.permission.BLUETOOTH_CONNECT),
                REQUEST_BLUETOOTH_CONNECT
            )
        } catch (e: Exception) {
            Log.w(TAG, "requestBluetoothPermissions failed", e)
            pendingBluetoothPermissionResult = null
            result.success("denied")
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_BLUETOOTH_CONNECT) return
        val pending = pendingBluetoothPermissionResult ?: return
        pendingBluetoothPermissionResult = null
        // Re-check the live permission state rather than trusting the
        // grantResults array alone (it can be empty if the request was
        // interrupted).
        pending.success(
            if (hasBluetoothConnectPermission()) "granted" else "denied"
        )
    }

    private fun getPairedBluetoothDevices(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter()
        if (adapter == null) {
            result.error("UNSUPPORTED", "No Bluetooth adapter on this device", null)
            return
        }
        if (!hasBluetoothConnectPermission()) {
            // Explicit error instead of the old silent empty list, so the
            // UI can ask for permission instead of claiming no devices.
            result.error(
                "NO_PERMISSION",
                "BLUETOOTH_CONNECT permission not granted",
                null
            )
            return
        }
        try {
            val devices = mutableListOf<Map<String, String>>()
            if (adapter.isEnabled) {
                val bonded = adapter.bondedDevices
                if (bonded != null) {
                    for (device in bonded) {
                        devices.add(
                            mapOf(
                                "name" to (device.name ?: "Unknown Device"),
                                "address" to device.address
                            )
                        )
                    }
                }
            }
            // Bluetooth off -> empty list; callers distinguish that via
            // getBluetoothStatus.
            result.success(devices)
        } catch (e: SecurityException) {
            Log.w(TAG, "getPairedBluetoothDevices: permission denied", e)
            result.error("NO_PERMISSION", e.message, null)
        } catch (e: Exception) {
            Log.w(TAG, "getPairedBluetoothDevices failed", e)
            result.error("ERROR", e.message, null)
        }
    }

    // ------------------------------------------------------------------
    // Hotspot (audit M-07)
    // ------------------------------------------------------------------

    /**
     * "enabled" | "disabled" | "unknown".
     *
     * There is no public API for "is the Wi-Fi hotspot (soft AP) on".
     * The hidden WifiManager.isWifiApEnabled() reflection works on some
     * devices and is blocked by hidden-API restrictions on others, so
     * every step is guarded. If reflection is unavailable, fall back to
     * a supported-API heuristic: an up interface with an IPv4 address
     * whose name looks like a soft-AP interface (ap0, swlan0, ...).
     * Finding one proves the hotspot is on; not finding one proves
     * nothing (interface naming varies by OEM), so the honest answer
     * then is "unknown", not "disabled".
     */
    private fun hotspotStatus(): String {
        try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE)
                    as? WifiManager
            if (wifiManager != null) {
                val method =
                    wifiManager.javaClass.getDeclaredMethod("isWifiApEnabled")
                try {
                    method.isAccessible = true
                } catch (e: Exception) {
                    Log.w(TAG, "isWifiApEnabled not accessible", e)
                }
                val isAp = method.invoke(wifiManager) as? Boolean
                if (isAp != null) {
                    return if (isAp) "enabled" else "disabled"
                }
            }
        } catch (e: Exception) {
            // NoSuchMethodException, SecurityException, hidden-API
            // block, InvocationTargetException, ... all land here.
            Log.w(TAG, "isWifiApEnabled reflection unavailable", e)
        }

        return if (hasSoftApInterface()) "enabled" else "unknown"
    }

    private fun hasSoftApInterface(): Boolean {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
                ?: return false
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                try {
                    if (!iface.isUp || iface.isLoopback) continue
                    val name = iface.name?.lowercase() ?: continue
                    val looksLikeAp = name.startsWith("ap") ||
                        name.startsWith("swlan") ||
                        name.startsWith("softap") ||
                        name == "wlan1"
                    if (!looksLikeAp) continue
                    val addresses = iface.inetAddresses
                    while (addresses.hasMoreElements()) {
                        val address = addresses.nextElement()
                        if (address is Inet4Address && !address.isLoopbackAddress) {
                            return true
                        }
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "hasSoftApInterface: skipping interface", e)
                }
            }
            false
        } catch (e: Exception) {
            Log.w(TAG, "hasSoftApInterface failed", e)
            false
        }
    }

    // ------------------------------------------------------------------
    // Hotspot clients from the ARP table (audit M-08)
    // ------------------------------------------------------------------

    /**
     * OPTIONAL, best-effort only. Reading /proc/net/arp has been
     * restricted since Android 10 (SELinux): on most modern devices this
     * returns nothing or only the device's own entries. Callers must
     * treat an empty list as "unknown", never as "no clients", and must
     * not depend on this for discovery. Never throws.
     */
    private fun getHotspotConnectedDevices(): List<Map<String, String>> {
        val devices = mutableListOf<Map<String, String>>()
        try {
            BufferedReader(FileReader("/proc/net/arp")).use { reader ->
                reader.readLine() // header
                var line = reader.readLine()
                while (line != null) {
                    val currentLine = line ?: break
                    val tokens = currentLine.split("\\s+".toRegex())
                    if (tokens.size >= 4) {
                        val ip = tokens[0]
                        val flags = tokens[2]
                        val mac = tokens[3]
                        val iface = if (tokens.size >= 6) tokens[5] else ""
                        if (flags != "0x0" &&
                            mac != "00:00:00:00:00:00" &&
                            !ip.startsWith("0.")
                        ) {
                            devices.add(
                                mapOf(
                                    "ip" to ip,
                                    "mac" to mac,
                                    "interface" to iface
                                )
                            )
                        }
                    }
                    line = reader.readLine()
                }
            }
        } catch (e: Exception) {
            // Expected on Android 10+: permission denied / restricted.
            Log.w(TAG, "getHotspotDevices: ARP table not readable", e)
        }
        return devices
    }

    // ------------------------------------------------------------------
    // Network interfaces
    // ------------------------------------------------------------------

    /**
     * Up, non-loopback IPv4 addresses with prefix length and broadcast
     * address, for LAN discovery (subnet-directed broadcast). One entry
     * per address; an interface with two IPv4 addresses appears twice.
     */
    private fun networkInterfaces(): List<Map<String, Any>> {
        val result = mutableListOf<Map<String, Any>>()
        val interfaces = NetworkInterface.getNetworkInterfaces()
            ?: return result
        while (interfaces.hasMoreElements()) {
            val iface = interfaces.nextElement()
            try {
                if (!iface.isUp || iface.isLoopback) continue
                val name = iface.name ?: continue
                for (interfaceAddress in iface.interfaceAddresses) {
                    val address = interfaceAddress.address
                    if (address !is Inet4Address) continue
                    if (address.isLoopbackAddress) continue
                    val prefixLength = interfaceAddress.networkPrefixLength
                        .toInt()
                    if (prefixLength < 0 || prefixLength > 32) continue
                    val host = address.hostAddress ?: continue
                    val broadcast = interfaceAddress.broadcast?.hostAddress
                        ?: broadcastAddress(address, prefixLength)
                    result.add(
                        mapOf(
                            "name" to name,
                            "address" to host,
                            "prefixLength" to prefixLength,
                            "broadcast" to broadcast
                        )
                    )
                }
            } catch (e: Exception) {
                Log.w(TAG, "networkInterfaces: skipping interface", e)
            }
        }
        result.sortWith(
            compareBy<Map<String, Any>> { it["name"].toString() }
                .thenBy { it["address"].toString() }
        )
        return result
    }

    private fun broadcastAddress(address: Inet4Address, prefixLength: Int): String {
        val bytes = address.address
        if (bytes.size != 4) return address.hostAddress ?: ""
        val value = ((bytes[0].toInt() and 0xFF) shl 24) or
            ((bytes[1].toInt() and 0xFF) shl 16) or
            ((bytes[2].toInt() and 0xFF) shl 8) or
            (bytes[3].toInt() and 0xFF)
        val hostMask = when (prefixLength) {
            0 -> -1 // all host bits; avoids 1 shl 32 overflow
            32 -> 0
            else -> (1 shl (32 - prefixLength)) - 1
        }
        val broadcast = value or hostMask
        return listOf(24, 16, 8, 0).joinToString(".") { shift ->
            ((broadcast shr shift) and 0xFF).toString()
        }
    }

    // ------------------------------------------------------------------
    // Multicast lock
    // ------------------------------------------------------------------

    private fun acquireMulticastLock() {
        try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE)
                    as WifiManager
            if (multicastLock == null) {
                multicastLock =
                    wifiManager.createMulticastLock("unomaster_multicast_lock")
                multicastLock?.setReferenceCounted(true)
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "acquireMulticastLock failed", e)
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (e: Exception) {
            Log.w(TAG, "releaseMulticastLock failed", e)
        }
    }

    override fun onDestroy() {
        // Do not leave a Dart future hanging if the activity goes away
        // while the permission dialog is up.
        try {
            pendingBluetoothPermissionResult?.success("denied")
        } catch (e: Exception) {
            Log.w(TAG, "completing pending permission result failed", e)
        }
        pendingBluetoothPermissionResult = null
        releaseMulticastLock()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "UnoHardware"
        private const val REQUEST_BLUETOOTH_CONNECT = 4101
    }
}
