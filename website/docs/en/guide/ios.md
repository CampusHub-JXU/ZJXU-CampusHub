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

## AltStore (Recommended for Widgets)

AltStore requires no local VPN or pairing files and natively supports free App Groups (`ALTAppGroups`) and **Keep App Extensions**, so CampusHub WidgetKit widgets work out of the box.

### Setup & Installation

1. On Windows, install the non-Microsoft-Store versions of **iTunes** and **iCloud** from Apple (direct links are on [altstore.io](https://altstore.io/)). In iTunes, enable **Sync with this iPhone over Wi-Fi** for wireless refreshing.
2. Install [AltServer](https://altstore.io/), connect your iPhone via USB, click the AltServer tray icon > **Install AltStore** > select your iPhone, and sign in with your Apple ID.
3. On your iPhone, trust the developer profile in **Settings > General > VPN & Device Management** and enable **Developer Mode** under **Privacy & Security** (iOS 16+).
4. Open the CampusHub download portal in Safari, tap **AltStore source**, add the source, and install CampusHub — choose **Keep App Extensions** when prompted.

Refresh apps in AltStore (**My Apps > Refresh All**) within 7 days while your computer running AltServer is on the same Wi-Fi (or connected via USB).

> **Note on SideStore:** SideStore 0.6.x relies on `LocalDevVPN` / `StosVPN`, which Apple has removed from the App Store. If you already have a working SideStore setup, you can still use the **SideStore source** link and choose **Keep App Extensions**.
