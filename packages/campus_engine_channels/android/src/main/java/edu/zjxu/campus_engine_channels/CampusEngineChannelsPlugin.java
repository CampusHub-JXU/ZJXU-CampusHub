package edu.zjxu.campus_engine_channels;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;

/** Installs application channels through the generated registrant, including in WorkManager. */
public final class CampusEngineChannelsPlugin implements FlutterPlugin {
    public interface Host {
        Runnable attachCampusChannels(BinaryMessenger messenger);
    }

    private Runnable detach;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        Host host = (Host) binding.getApplicationContext();
        detach = attachHost(host, binding.getBinaryMessenger());
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        final Runnable pending = detach;
        detach = null;
        if (pending != null) pending.run();
    }

    /** Attaches the app-owned channels for exactly one engine. */
    public static Runnable attachHost(Host host, BinaryMessenger messenger) {
        return host.attachCampusChannels(messenger);
    }
}
