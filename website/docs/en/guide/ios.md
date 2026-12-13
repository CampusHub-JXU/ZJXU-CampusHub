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

It also supports free App Groups, so CampusHub WidgetKit widgets work when installed through SideStore.

Complete the initial SideStore setup according to the official SideStore instructions. After setup, install or update CampusHub from the SideStore source and refresh the signature over Wi-Fi before it expires.
