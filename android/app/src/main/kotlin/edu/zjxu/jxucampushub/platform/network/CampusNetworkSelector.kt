package edu.zjxu.jxucampushub.platform.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import java.net.Inet4Address
import java.net.Inet6Address
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList

/**
 * 物理网络描述（纯值对象，不含敏感信息，便于单测）。
 */
data class PhysicalNetworkDescriptor(
    val handle: Long,
    val transportType: String,
    val validated: Boolean,
    val hasIpv4: Boolean,
    val hasIpv6: Boolean,
    val privateDnsActive: Boolean = false,
    val privateDnsServerName: String? = null,
)

/**
 * 当前 VPN 与系统路由概览（脱敏，用于选路与诊断）。
 */
data class VpnEnvironmentState(
    val vpnActive: Boolean,
    val defaultNetworkIsVpn: Boolean,
)

/**
 * 传输选择器依赖的系统网络提供者抽象。
 *
 * 测试可通过 fake 实现验证物理网络筛选、Wi-Fi/蜂窝切换与世代递增，
 * 无需真实系统 ConnectivityManager。
 */
interface CampusNetworkProvider {
    fun currentPhysicalNetworks(): List<PhysicalNetworkDescriptor>
    fun currentVpnState(): VpnEnvironmentState
    fun findNetworkByHandle(handle: Long): Network?
    fun registerChangeListener(onChanged: () -> Unit): AutoCloseable
}

/**
 * 对外暴露的脱敏网络快照。
 */
data class CampusNetworkSnapshot(
    val generation: Long,
    val hasPhysicalNetwork: Boolean,
    val transportType: String,
    val validated: Boolean,
    val vpnActive: Boolean,
    val defaultNetworkIsVpn: Boolean,
    val hasIpv4: Boolean,
    val hasIpv6: Boolean,
    val privateDnsActive: Boolean,
    val privateDnsServerName: String?,
    val vpnBypassPolicyStatus: String,
    internal val selectedHandle: Long?,
) {
    private companion object {
        val processEpochId: String = UUID.randomUUID().toString()
    }

    fun toChannelMap(): Map<String, Any?> = mapOf(
        "generation" to generation,
        "processEpochId" to processEpochId,
        "hasPhysicalNetwork" to hasPhysicalNetwork,
        "transportType" to transportType,
        "validated" to validated,
        "vpnActive" to vpnActive,
        "defaultNetworkIsVpn" to defaultNetworkIsVpn,
        "hasIpv4" to hasIpv4,
        "hasIpv6" to hasIpv6,
        "privateDnsActive" to privateDnsActive,
        "privateDnsServerName" to privateDnsServerName,
        "vpnBypassPolicyStatus" to vpnBypassPolicyStatus,
    )
}

/**
 * 基于 `ConnectivityManager` 的真实物理网络提供者。
 *
 * 严格禁止调用 `ConnectivityManager.bindProcessToNetwork`，避免污染外部
 * AI/更新/图书馆流量。
 */
class AndroidCampusNetworkProvider(context: Context) : CampusNetworkProvider {
    private val connectivityManager =
        context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager

    @Suppress("DEPRECATION")
    override fun currentPhysicalNetworks(): List<PhysicalNetworkDescriptor> {
        val cm = connectivityManager ?: return emptyList()
        val result = mutableListOf<PhysicalNetworkDescriptor>()
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
            val lp = cm.getLinkProperties(network)
            result.add(toDescriptor(network, caps, lp))
        }
        return result
    }

    @Suppress("DEPRECATION")
    override fun currentVpnState(): VpnEnvironmentState {
        val cm = connectivityManager ?: return VpnEnvironmentState(
            vpnActive = false,
            defaultNetworkIsVpn = false,
        )
        val activeCaps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
        val defaultIsVpn = activeCaps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true ||
            (activeCaps != null && !activeCaps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN))
        var anyVpn = defaultIsVpn
        if (!anyVpn) {
            for (network in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                    anyVpn = true
                    break
                }
            }
        }
        return VpnEnvironmentState(
            vpnActive = anyVpn,
            defaultNetworkIsVpn = defaultIsVpn,
        )
    }

    @Suppress("DEPRECATION")
    override fun findNetworkByHandle(handle: Long): Network? {
        val cm = connectivityManager ?: return null
        return cm.allNetworks.firstOrNull { it.networkHandle == handle }
    }

    override fun registerChangeListener(onChanged: () -> Unit): AutoCloseable {
        val cm = connectivityManager ?: return AutoCloseable { }
        fun callback() = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = onChanged()
            override fun onLost(network: Network) = onChanged()
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) =
                onChanged()

            override fun onLinkPropertiesChanged(network: Network, lp: LinkProperties) =
                onChanged()
        }
        val defaultCallback = callback()
        val physicalCallback = callback()
        val registered = runCatching {
            cm.registerDefaultNetworkCallback(defaultCallback)
            true
        }.getOrDefault(false)

        val requestRegistered = runCatching {
            val request = android.net.NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build()
            cm.registerNetworkCallback(request, physicalCallback)
            true
        }.getOrDefault(false)

        return AutoCloseable {
            if (registered) runCatching { cm.unregisterNetworkCallback(defaultCallback) }
            if (requestRegistered) runCatching { cm.unregisterNetworkCallback(physicalCallback) }
        }
    }

    private fun toDescriptor(
        network: Network,
        caps: NetworkCapabilities,
        lp: LinkProperties?,
    ): PhysicalNetworkDescriptor {
        val transport = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> TRANSPORT_WIFI
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> TRANSPORT_ETHERNET
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> TRANSPORT_CELLULAR
            else -> TRANSPORT_OTHER
        }
        val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        val hasIpv4 = lp?.linkAddresses?.any { it.address is Inet4Address } ?: false
        val hasIpv6 = lp?.linkAddresses?.any { it.address is Inet6Address } ?: false
        val privateDnsActive =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) lp?.isPrivateDnsActive == true
            else false
        val privateDnsHost =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                lp?.privateDnsServerName?.trim()?.takeIf { it.isNotEmpty() }
            } else {
                null
            }
        return PhysicalNetworkDescriptor(
            handle = network.networkHandle,
            transportType = transport,
            validated = validated,
            hasIpv4 = hasIpv4,
            hasIpv6 = hasIpv6,
            privateDnsActive = privateDnsActive,
            privateDnsServerName = privateDnsHost,
        )
    }

    companion object {
        const val TRANSPORT_WIFI = "wifi"
        const val TRANSPORT_CELLULAR = "cellular"
        const val TRANSPORT_ETHERNET = "ethernet"
        const val TRANSPORT_OTHER = "other"
    }
}

/**
 * 校园物理直连网络选择器与单调世代控制器。
 *
 * 仅筛选带 `NET_CAPABILITY_INTERNET` + `NET_CAPABILITY_NOT_VPN` 的底层物理网络，
 * 路由变化时推进 [currentGeneration]。同一网络的属性补齐仅更新快照。
 */
class CampusNetworkSelector(
    private val provider: CampusNetworkProvider,
) {
    private val lock = Any()
    private val listeners = CopyOnWriteArrayList<(CampusNetworkSnapshot) -> Unit>()
    private val snapshotListeners = CopyOnWriteArrayList<(CampusNetworkSnapshot) -> Unit>()

    private var callbackHandle: AutoCloseable? = null
    private var lastSignature: SnapshotSignature? = null
    @Volatile private var publishedSnapshot: CampusNetworkSnapshot? = null
    private var bypassBlockedGeneration: Long = -1L

    private data class SnapshotSignature(
        val selectedHandle: Long?,
        val transportType: String,
        val validated: Boolean,
        val vpnActive: Boolean,
        val defaultNetworkIsVpn: Boolean,
        val hasIpv4: Boolean,
        val hasIpv6: Boolean,
        val privateDnsActive: Boolean,
        val privateDnsServerName: String?,
    )

    private fun SnapshotSignature.sameRoute(other: SnapshotSignature): Boolean =
        selectedHandle == other.selectedHandle && transportType == other.transportType &&
            vpnActive == other.vpnActive && defaultNetworkIsVpn == other.defaultNetworkIsVpn &&
            privateDnsActive == other.privateDnsActive && privateDnsServerName == other.privateDnsServerName &&
            !(hasIpv4 && !other.hasIpv4) && !(hasIpv6 && !other.hasIpv6)

    val currentGeneration: Long
        get() = publishedSnapshot?.generation ?: 1L

    fun start() {
        synchronized(lock) {
            if (callbackHandle != null) return
            callbackHandle = provider.registerChangeListener {
                onEnvironmentMaybeChanged()
            }
            val signature = captureSignature()
            lastSignature = signature
            publishedSnapshot = buildSnapshotLocked(signature, currentGeneration)
        }
    }

    fun stop() {
        synchronized(lock) {
            runCatching { callbackHandle?.close() }
            callbackHandle = null
        }
    }

    fun addGenerationListener(listener: (CampusNetworkSnapshot) -> Unit) {
        listeners.addIfAbsent(listener)
    }

    fun addSnapshotListener(listener: (CampusNetworkSnapshot) -> Unit) {
        snapshotListeners.addIfAbsent(listener)
    }

    fun removeGenerationListener(listener: (CampusNetworkSnapshot) -> Unit) {
        listeners.remove(listener)
    }

    /**
     * 当 `bindSocket` / 直连 socket 因系统 always-on / lockdown / 禁止绕行 VPN
     * 被系统策略阻断时，在同一网络世代内标记状态并如实暴露给诊断与错误分类。
     */
    fun markVpnBypassBlocked(forGeneration: Long) {
        val next = synchronized(lock) {
            if (forGeneration != currentGeneration || bypassBlockedGeneration == forGeneration) return
            val signature = lastSignature ?: return
            bypassBlockedGeneration = forGeneration
            buildSnapshotLocked(signature, forGeneration).also { publishedSnapshot = it }
        }
        snapshotListeners.forEach { listener -> runCatching { listener(next) } }
    }

    /** The file replacement and generation transition share the selector lock. */
    fun publishForGeneration(expected: Long, publish: () -> Unit) {
        onEnvironmentMaybeChanged()
        synchronized(lock) {
            val snapshot = currentSnapshot()
            if (expected != snapshot.generation) {
                throw CampusDirectTransportException(
                    CampusDirectHttpClient.ERROR_GENERATION_CHANGED, "提交期间底层网络代际已变化",
                    snapshot.generation, snapshot.transportType, snapshot.vpnActive,
                    attemptedGeneration = expected,
                )
            }
            publish()
        }
    }

    fun onEnvironmentMaybeChanged(): CampusNetworkSnapshot {
        val nextSnapshot: CampusNetworkSnapshot
        val changed: Boolean
        val retired: Boolean
        synchronized(lock) {
            val signature = captureSignature()
            val previous = lastSignature
            changed = signature != previous
            retired = previous != null && !previous.sameRoute(signature)
            val generation = currentGeneration + if (retired) 1 else 0
            lastSignature = signature
            nextSnapshot = buildSnapshotLocked(signature, generation)
            publishedSnapshot = nextSnapshot
        }
        if (retired) listeners.forEach { listener -> runCatching { listener(nextSnapshot) } }
        if (changed) snapshotListeners.forEach { listener -> runCatching { listener(nextSnapshot) } }
        return nextSnapshot
    }

    fun currentSnapshot(): CampusNetworkSnapshot = publishedSnapshot ?: synchronized(lock) {
        val signature = lastSignature ?: captureSignature().also { lastSignature = it }
        buildSnapshotLocked(signature, currentGeneration).also { publishedSnapshot = it }
    }

    fun resolveNetwork(handle: Long): Network? = provider.findNetworkByHandle(handle)

    private fun buildSnapshotLocked(
        signature: SnapshotSignature,
        generation: Long,
    ): CampusNetworkSnapshot {
        val hasPhysical = signature.selectedHandle != null
        val policyStatus = when {
            !hasPhysical -> BYPASS_NO_PHYSICAL
            bypassBlockedGeneration == generation && signature.vpnActive ->
                BYPASS_POLICY_BLOCKED
            else -> BYPASS_AVAILABLE
        }
        return CampusNetworkSnapshot(
            generation = generation,
            hasPhysicalNetwork = hasPhysical,
            transportType = signature.transportType,
            validated = signature.validated,
            vpnActive = signature.vpnActive,
            defaultNetworkIsVpn = signature.defaultNetworkIsVpn,
            hasIpv4 = signature.hasIpv4,
            hasIpv6 = signature.hasIpv6,
            privateDnsActive = signature.privateDnsActive,
            privateDnsServerName = signature.privateDnsServerName,
            vpnBypassPolicyStatus = policyStatus,
            selectedHandle = signature.selectedHandle,
        )
    }

    private fun captureSignature(): SnapshotSignature {
        val selected = selectBestPhysicalNetwork(provider.currentPhysicalNetworks())
        val vpn = provider.currentVpnState()
        return SnapshotSignature(
            selectedHandle = selected?.handle,
            transportType = selected?.transportType ?: TRANSPORT_NONE,
            validated = selected?.validated ?: false,
            vpnActive = vpn.vpnActive,
            defaultNetworkIsVpn = vpn.defaultNetworkIsVpn,
            hasIpv4 = selected?.hasIpv4 ?: false,
            hasIpv6 = selected?.hasIpv6 ?: false,
            privateDnsActive = selected?.privateDnsActive ?: false,
            privateDnsServerName = selected?.privateDnsServerName,
        )
    }

    companion object {
        const val TRANSPORT_NONE = "none"
        const val BYPASS_AVAILABLE = "available"
        const val BYPASS_NO_PHYSICAL = "no_physical_network"
        const val BYPASS_POLICY_BLOCKED = "vpn_policy_blocked"

        internal fun selectBestPhysicalNetwork(
            candidates: List<PhysicalNetworkDescriptor>,
        ): PhysicalNetworkDescriptor? {
            if (candidates.isEmpty()) return null
            return candidates.maxWithOrNull(
                compareBy<PhysicalNetworkDescriptor>(
                    { it.validated },
                    { transportPriority(it.transportType) },
                    { it.hasIpv4 || it.hasIpv6 },
                    { it.hasIpv4 },
                    { -it.handle },
                ),
            )
        }

        private fun transportPriority(transportType: String): Int = when (transportType) {
            AndroidCampusNetworkProvider.TRANSPORT_WIFI -> 3
            AndroidCampusNetworkProvider.TRANSPORT_ETHERNET -> 2
            AndroidCampusNetworkProvider.TRANSPORT_CELLULAR -> 1
            else -> 0
        }
    }
}
