# iOS Guide

## Requirements

- iOS 15.5 or later
- A free Apple ID
- Sideloadly or SideStore

## Sideloadly

Sideloadly installs CampusHub with a computer.

### Windows requirements

- Download iTunes from Apple's official website.
- Do not use the Microsoft Store version of iTunes.
- Use an MFi-certified cable to connect the iPhone.

### Installation

1. Install the official Sideloadly client.
2. Connect the iPhone and install the CampusHub IPA.
3. On the iPhone, open **Settings > General > VPN & Device Management**.
4. Trust the developer profile.
5. On iOS 16 and later, enable **Settings > Privacy & Security > Developer Mode** when prompted.

A free Apple ID signature expires after 7 days. Re-sign CampusHub with the same Apple ID before it expires. Re-signing keeps local app data. Do not delete the existing app first.

Sideloadly with a free Apple ID does not include App Groups. CampusHub WidgetKit widgets therefore do not work with this installation method.

## SideStore

SideStore supports wireless refreshing over Wi-Fi every 7 days after the initial setup.

It also supports free App Groups, so CampusHub WidgetKit widgets work when installed through SideStore with **Keep App Extensions** selected.

> **Note on LocalDevVPN / StosVPN:** Apple has removed `LocalDevVPN` and `StosVPN` from the App Store. Use the official **WireGuard** app from the App Store with `SideStore.conf` instead.

### Setup & Installation

1. Connect your iPhone via USB and install SideStore (along with its pairing file) using [iloader](https://github.com/nab138/iloader/releases/latest) or the [official SideStore guide](https://docs.sidestore.io/docs/installation/install).
2. Trust the developer profile in **Settings > General > VPN & Device Management** and ensure **Developer Mode** is enabled.
3. Install **WireGuard** from the App Store.
4. Open SideStore, sign in with the same Apple ID, and go to **Settings > User Customizations**:
   - Enable **EMProxy (WireGuard) Server**;
   - Tap **Export WireGuard Config** to save `SideStore.conf` (or download [SideStore.conf](https://github.com/SideStore/SideStore/releases/download/0.1.1/SideStore.conf)).
5. Import `SideStore.conf` into **WireGuard**, connect to **Wi-Fi**, and turn the tunnel on.
6. Return to SideStore > **My Apps** and tap `7 DAYS` next to SideStore to complete the initial refresh.
7. Add the CampusHub SideStore source from the download portal and install CampusHub, choosing **Keep App Extensions** when prompted.

Refresh both SideStore and CampusHub over Wi-Fi (with the WireGuard tunnel enabled) before the 7-day signature expires.
