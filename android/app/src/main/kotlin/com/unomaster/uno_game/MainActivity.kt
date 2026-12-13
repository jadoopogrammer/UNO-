package com.unomaster.uno_game

import android.bluetooth.BluetoothAdapter
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.FileReader

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.unomaster.uno_game/hardware"
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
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
                    try {
                        val btAdapter = BluetoothAdapter.getDefaultAdapter()
                        result.success(btAdapter?.isEnabled == true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "isHotspotEnabled" -> {
                    try {
                        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                        val method = wifiManager.javaClass.getDeclaredMethod("isWifiApEnabled")
                        method.isAccessible = true
                        val isAp = method.invoke(wifiManager) as? Boolean ?: false
                        result.success(isAp)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "getHotspotDevices" -> {
                    try {
                        val list = getHotspotConnectedDevices()
                        result.success(list)
                    } catch (e: Exception) {
                        result.success(emptyList<Map<String, String>>())
                    }
                }
                "getPairedBluetoothDevices" -> {
                    try {
                        val list = getPairedBluetoothDevices()
                        result.success(list)
                    } catch (e: Exception) {
                        result.success(emptyList<Map<String, String>>())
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
                            result.error("UNAVAILABLE", "Cannot open hotspot settings: ${e2.message}", null)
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

    private fun acquireMulticastLock() {
        try {
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            if (multicastLock == null) {
                multicastLock = wifiManager.createMulticastLock("unomaster_multicast_lock")
                multicastLock?.setReferenceCounted(true)
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun getHotspotConnectedDevices(): List<Map<String, String>> {
        val devices = mutableListOf<Map<String, String>>()
        try {
            val br = BufferedReader(FileReader("/proc/net/arp"))
            var line: String?
            // Skip header
            br.readLine()
            while (br.readLine().also { line = it } != null) {
                val tokens = line!!.split("\\s+".toRegex())
                if (tokens.size >= 4) {
                    val ip = tokens[0]
                    val flags = tokens[2]
                    val mac = tokens[3]
                    val iface = if (tokens.size >= 6) tokens[5] else ""
                    if (flags != "0x0" && mac != "00:00:00:00:00:00" && !ip.startsWith("0.")) {
                        devices.add(mapOf(
                            "ip" to ip,
                            "mac" to mac,
                            "interface" to iface
                        ))
                    }
                }
            }
            br.close()
        } catch (e: Exception) {
            e.printStackTrace()
        }
        return devices
    }

    private fun getPairedBluetoothDevices(): List<Map<String, String>> {
        val devices = mutableListOf<Map<String, String>>()
        try {
            val btAdapter = BluetoothAdapter.getDefaultAdapter()
            if (btAdapter != null && btAdapter.isEnabled) {
                val bonded = btAdapter.bondedDevices
                for (device in bonded) {
                    devices.add(mapOf(
                        "name" to (device.name ?: "Unknown Device"),
                        "address" to device.address
                    ))
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        return devices
    }

    override fun onDestroy() {
        releaseMulticastLock()
        super.onDestroy()
    }
}
