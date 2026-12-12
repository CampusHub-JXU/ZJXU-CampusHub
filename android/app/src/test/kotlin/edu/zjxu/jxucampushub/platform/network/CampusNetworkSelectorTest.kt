package edu.zjxu.jxucampushub.platform.network

import android.net.Network
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CampusNetworkSelectorTest {
    private class FakeNetworkProvider : CampusNetworkProvider {
        var physicalNetworks: List<PhysicalNetworkDescriptor> = emptyList()
        var vpnState: VpnEnvironmentState = VpnEnvironmentState(
            vpnActive = false,
            defaultNetworkIsVpn = false,
        )
        private var changeCallback: (() -> Unit)? = null

        override fun currentPhysicalNetworks(): List<PhysicalNetworkDescriptor> = physicalNetworks

        override fun currentVpnState(): VpnEnvironmentState = vpnState

        override fun findNetworkByHandle(handle: Long): Network? = null

        override fun registerChangeListener(onChanged: () -> Unit): AutoCloseable {
            changeCallback = onChanged
            return AutoCloseable { changeCallback = null }
        }

        fun notifyChanged() {
            changeCallback?.invoke()
        }
    }

    @Test
    fun `prefers validated wifi over cellular and exposes vpn flags`() {
        val provider = FakeNetworkProvider().apply {
            physicalNetworks = listOf(
                PhysicalNetworkDescriptor(
                    handle = 100L,
                    transportType = AndroidCampusNetworkProvider.TRANSPORT_CELLULAR,
                    validated = true,
                    hasIpv4 = true,
                    hasIpv6 = true,
                ),
                PhysicalNetworkDescriptor(
                    handle = 200L,
                    transportType = AndroidCampusNetworkProvider.TRANSPORT_WIFI,
                    validated = true,
                    hasIpv4 = true,
                    hasIpv6 = false,
                    privateDnsActive = true,
                    privateDnsServerName = "dns.alidns.com",
                ),
            )
            vpnState = VpnEnvironmentState(vpnActive = true, defaultNetworkIsVpn = true)
        }

        val selector = CampusNetworkSelector(provider)
        val snapshot = selector.currentSnapshot()

        assertTrue(snapshot.hasPhysicalNetwork)
        assertEquals(200L, snapshot.selectedHandle)
        assertEquals(AndroidCampusNetworkProvider.TRANSPORT_WIFI, snapshot.transportType)
        assertTrue(snapshot.vpnActive)
        assertTrue(snapshot.defaultNetworkIsVpn)
        assertTrue(snapshot.privateDnsActive)
        assertEquals("dns.alidns.com", snapshot.privateDnsServerName)
        assertEquals(CampusNetworkSelector.BYPASS_AVAILABLE, snapshot.vpnBypassPolicyStatus)
    }

    @Test
    fun `generation increments when physical network switches or capability changes`() {
        val provider = FakeNetworkProvider().apply {
            physicalNetworks = listOf(
                PhysicalNetworkDescriptor(
                    handle = 10L,
                    transportType = AndroidCampusNetworkProvider.TRANSPORT_WIFI,
                    validated = true,
                    hasIpv4 = true,
                    hasIpv6 = false,
                ),
            )
        }
        val selector = CampusNetworkSelector(provider)
        val emitted = mutableListOf<CampusNetworkSnapshot>()
        selector.addGenerationListener { emitted.add(it) }
        selector.start()
        val initialGen = selector.currentGeneration

        // 幂等事件：无实质变化不得递增代次。
        provider.notifyChanged()
        assertEquals(initialGen, selector.currentGeneration)
        assertTrue(emitted.isEmpty())

        // Wi-Fi 切换到蜂窝：必须推进代次并触发监听器。
        provider.physicalNetworks = listOf(
            PhysicalNetworkDescriptor(
                handle = 20L,
                transportType = AndroidCampusNetworkProvider.TRANSPORT_CELLULAR,
                validated = true,
                hasIpv4 = true,
                hasIpv6 = true,
            ),
        )
        provider.notifyChanged()

        assertEquals(initialGen + 1, selector.currentGeneration)
        assertEquals(1, emitted.size)
        assertEquals(AndroidCampusNetworkProvider.TRANSPORT_CELLULAR, emitted.single().transportType)
    }

    @Test
    fun `same network capability completion publishes a snapshot without retiring calls`() {
        val provider = FakeNetworkProvider().apply {
            physicalNetworks = listOf(PhysicalNetworkDescriptor(4L, "wifi", false, true, false))
        }
        val selector = CampusNetworkSelector(provider).apply { start() }
        val generations = mutableListOf<Long>()
        val snapshots = mutableListOf<CampusNetworkSnapshot>()
        selector.addGenerationListener { generations.add(it.generation) }
        selector.addSnapshotListener(snapshots::add)
        provider.physicalNetworks = listOf(provider.physicalNetworks.single().copy(validated = true, hasIpv6 = true))
        provider.notifyChanged()
        assertTrue(snapshots.single().validated)
        assertTrue(snapshots.single().hasIpv6)
        assertEquals(1L, snapshots.single().generation)
        assertTrue(generations.isEmpty())
        provider.vpnState = VpnEnvironmentState(vpnActive = true, defaultNetworkIsVpn = true)
        provider.notifyChanged()
        assertEquals(listOf(2L), generations)
    }

    @Test
    fun `reports vpn_policy_blocked only within the blocked generation while vpn is active`() {
        val provider = FakeNetworkProvider().apply {
            physicalNetworks = listOf(
                PhysicalNetworkDescriptor(
                    handle = 10L,
                    transportType = AndroidCampusNetworkProvider.TRANSPORT_WIFI,
                    validated = true,
                    hasIpv4 = true,
                    hasIpv6 = false,
                ),
            )
            vpnState = VpnEnvironmentState(vpnActive = true, defaultNetworkIsVpn = true)
        }
        val selector = CampusNetworkSelector(provider)
        selector.start()
        val gen1 = selector.currentGeneration

        val snapshots = mutableListOf<CampusNetworkSnapshot>()
        selector.addSnapshotListener(snapshots::add)
        selector.markVpnBypassBlocked(gen1)
        assertEquals(CampusNetworkSelector.BYPASS_POLICY_BLOCKED, snapshots.single().vpnBypassPolicyStatus)
        assertEquals(gen1, snapshots.single().generation)
        selector.markVpnBypassBlocked(gen1)
        assertEquals(1, snapshots.size)
        assertEquals(
            CampusNetworkSelector.BYPASS_POLICY_BLOCKED,
            selector.currentSnapshot().vpnBypassPolicyStatus,
        )

        // 切换网络后代次前进，重新恢复待检测态。
        provider.physicalNetworks = listOf(
            PhysicalNetworkDescriptor(
                handle = 20L,
                transportType = AndroidCampusNetworkProvider.TRANSPORT_CELLULAR,
                validated = true,
                hasIpv4 = true,
                hasIpv6 = false,
            ),
        )
        provider.notifyChanged()
        assertEquals(
            CampusNetworkSelector.BYPASS_AVAILABLE,
            selector.currentSnapshot().vpnBypassPolicyStatus,
        )
    }

    @Test
    fun `a retired generation cannot publish a session image`() {
        val provider = FakeNetworkProvider().apply {
            physicalNetworks = listOf(PhysicalNetworkDescriptor(10L, "wifi", true, true, false))
        }
        val selector = CampusNetworkSelector(provider).apply { start() }
        val previous = selector.currentGeneration
        provider.physicalNetworks = listOf(PhysicalNetworkDescriptor(20L, "cellular", true, true, false))
        var publishes = 0
        val refusal = runCatching { selector.publishForGeneration(previous) { publishes++ } }.exceptionOrNull()
            as CampusDirectTransportException
        assertEquals(CampusDirectHttpClient.ERROR_GENERATION_CHANGED, refusal.code)
        assertEquals(previous, refusal.toDetailsMap()["attemptedGeneration"])
        assertEquals(0, publishes)
        selector.publishForGeneration(previous + 1) { publishes++ }
        assertEquals(1, publishes)
    }

    @Test
    fun `no physical network exposes no_physical_network`() {
        val provider = FakeNetworkProvider()
        val selector = CampusNetworkSelector(provider)
        val snapshot = selector.currentSnapshot()

        assertFalse(snapshot.hasPhysicalNetwork)
        assertNull(snapshot.selectedHandle)
        assertEquals(CampusNetworkSelector.TRANSPORT_NONE, snapshot.transportType)
        assertEquals(CampusNetworkSelector.BYPASS_NO_PHYSICAL, snapshot.vpnBypassPolicyStatus)
    }
}
