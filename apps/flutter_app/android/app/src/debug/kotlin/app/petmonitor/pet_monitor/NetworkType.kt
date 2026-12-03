package app.petmonitor.pet_monitor

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities

fun networkType(context: Context): String {
    val manager = context.getSystemService(ConnectivityManager::class.java)
    val active = manager.activeNetwork ?: return "offline"
    val caps = manager.getNetworkCapabilities(active) ?: return "unknown"
    return when {
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "unknown"
        else -> "other"
    }
}
