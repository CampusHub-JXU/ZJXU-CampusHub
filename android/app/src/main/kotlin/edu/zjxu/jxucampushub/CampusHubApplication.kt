package edu.zjxu.jxucampushub

import android.app.Application
import edu.zjxu.campus_engine_channels.CampusEngineChannelsPlugin
import edu.zjxu.jxucampushub.platform.auth.SharedAuthStoreChannelHandler
import edu.zjxu.jxucampushub.platform.network.CampusDirectTransportChannelHandler
import edu.zjxu.jxucampushub.platform.webview.WebViewCookieChannelHandler
import io.flutter.plugin.common.BinaryMessenger

class CampusHubApplication : Application(), CampusEngineChannelsPlugin.Host {
    override fun attachCampusChannels(messenger: BinaryMessenger): Runnable {
        val transport = CampusDirectTransportChannelHandler.get(this)
        transport.register(messenger)
        val cookies = WebViewCookieChannelHandler().register(messenger)
        val authStore = SharedAuthStoreChannelHandler(this).register(messenger)
        return Runnable {
            authStore.setMethodCallHandler(null)
            cookies.setMethodCallHandler(null)
            transport.unregister(messenger)
        }
    }
}
