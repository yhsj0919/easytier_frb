package xyz.yhsj.easytier_frb

import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import java.net.InetAddress

/** 瘦 VpnService：仅建立 TUN 并通过 EventChannel 回传 fd，不运行 Rust。 */
class EasytierVpnService : VpnService() {
    companion object {
        var triggerCallback: (String, Map<String, Any?>) -> Unit = { _, _ -> }

        @JvmField
        var self: EasytierVpnService? = null

        const val CONFIG_ID = "CONFIG_ID"
        const val ADDRESSES = "ADDRESSES"
        const val ROUTES = "ROUTES"
        const val DNS = "DNS"
        const val MTU = "MTU"
    }

    private var vpnInterface: ParcelFileDescriptor? = null
    private val retiredInterfaces = mutableListOf<ParcelFileDescriptor>()
    private var configId: String? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val args = intent?.extras
        val requestId = args?.getString(CONFIG_ID)

        val replacement = try {
            createVpnInterface(args)
        } catch (error: Exception) {
            triggerCallback(
                "vpn_service_error",
                mapOf("configId" to requestId, "message" to (error.message ?: "VPN 创建失败")),
            )
            if (vpnInterface == null) stopSelf()
            return START_NOT_STICKY
        }
        val previous = vpnInterface
        vpnInterface = replacement
        configId = requestId
        previous?.let(retiredInterfaces::add)
        triggerCallback(
            "vpn_service_start",
            mapOf(
                "fd" to replacement.fd,
                "configId" to (configId ?: ""),
            ),
        )
        return START_NOT_STICKY
    }

    override fun onCreate() {
        super.onCreate()
        self = this
    }

    override fun onDestroy() {
        disconnect()
        super.onDestroy()
    }

    override fun onRevoke() {
        disconnect()
        super.onRevoke()
    }

    /** 核心切换到新 fd 后，才回收旧 fd。 */
    fun finishUpdate() {
        retiredInterfaces.forEach { it.close() }
        retiredInterfaces.clear()
    }

    private fun disconnect() {
        if (self != this) return
        finishUpdate()
        if (vpnInterface != null) {
            triggerCallback(
                "vpn_service_stop",
                mapOf("configId" to configId),
            )
            vpnInterface?.close()
            vpnInterface = null
        }
        self = null
    }

    private fun createVpnInterface(args: Bundle?): ParcelFileDescriptor {
        val mtu = args?.getInt(MTU) ?: 1300
        val addresses = requireNotNull(args?.getStringArray(ADDRESSES))
        val dns = args?.getString(DNS)

        val routes = mutableSetOf(
            "224.0.0.0/4",
            "255.255.255.255/32",
        )
        args?.getStringArray(ROUTES)?.let { routes.addAll(it) }

        val builder = Builder()
            .setSession("EasyTier")
            .setBlocking(false)
            .setMtu(mtu)

        for (address in addresses) {
            val (host, prefix) = address.split("/", limit = 2)
            builder.addAddress(host, prefix.toInt())
        }

        if (!dns.isNullOrBlank()) {
            builder.addDnsServer(dns)
        }

        for (route in routes) {
            val routeParts = route.split("/")
            if (routeParts.size != 2) {
                throw IllegalArgumentException("Invalid route: $route")
            }
            val prefix = routeParts[1].toInt()
            builder.addRoute(networkAddress(routeParts[0], prefix), prefix)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        return builder.establish()
            ?: throw IllegalStateException("Failed to establish VpnService")
    }

    /** 按掩码清除主机位，兼容 /16、/24、/32 等网段。 */
    private fun networkAddress(address: String, prefix: Int): String {
        val bytes = InetAddress.getByName(address).address
        require(prefix in 0..bytes.size * 8) { "无效的路由掩码：$prefix" }
        for (index in bytes.indices) {
            val bits = (prefix - index * 8).coerceIn(0, 8)
            val mask = (0xff shl (8 - bits)) and 0xff
            bytes[index] = (bytes[index].toInt() and mask).toByte()
        }
        return InetAddress.getByAddress(bytes).hostAddress!!
    }
}


