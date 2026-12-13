# iOS 安装与续签

CampusHub 支持 iOS 15.5 及以上版本。iOS 版本没有 App Store 分发，需要使用免费 Apple ID 侧载 IPA。

免费 Apple ID 不需要 Apple Developer Program 账号，也不需要付费开发者账号。免费签名通常需要每 7 天重新签名。

## 准备工作

- iPhone 或 iPad 使用 iOS 15.5 及以上版本。
- 一个 Apple ID。
- CampusHub IPA。
- Windows 或 macOS 电脑。
- Windows 安装方式需要带数据传输功能的 MFi 线缆。
- Windows 需要安装 Apple 官方 iTunes 桌面版。不要使用 Microsoft Store 版本。

从[下载入口](../)获取最新 IPA。不要从第三方 IPA 站获取安装包。

## 方式一：使用 Sideloadly

[Sideloadly 官方网站](https://sideloadly.io/)提供 Windows 和 macOS 版本。

### Windows 准备

1. 卸载或退出 Microsoft Store 版 iTunes。
2. 从 Apple 官方渠道安装非 Microsoft Store 版 iTunes。
3. 使用 MFi 线缆连接 iPhone。
4. 解锁 iPhone。
5. 手机上出现“信任此电脑”时选择“信任”，输入设备密码。
6. 确认 iTunes 可以识别设备。
7. 下载并打开 Sideloadly。

如果电脑无法识别 iPhone，先更换数据线或 USB 接口，再确认 iTunes 版本和“信任此电脑”状态。

### 安装 IPA

1. 打开 Sideloadly。
2. 将 CampusHub IPA 拖入 IPA 区域。
3. 在设备列表中选择 iPhone。
4. 输入 Apple ID。
5. 点击 `Start`。
6. 按提示完成 Apple ID 验证。
7. 等待安装完成。

Apple ID 密码由 Sideloadly 用于签名流程。建议使用 Apple ID 专用密码或在完成侧载后检查 Apple ID 的登录设备和安全设置。

### 信任开发者证书

安装完成后，在 iPhone 上打开：

```text
设置 → 通用 → VPN 与设备管理
```

在“开发者 App”中选择与侧载使用的 Apple ID 对应的条目，点击“信任”，再次确认。

### 开启开发者模式

iOS 16 及以上版本可能需要开启开发者模式：

```text
设置 → 隐私与安全性 → 开发者模式
```

1. 开启“开发者模式”。
2. 按提示重启设备。
3. 重启后确认开启。
4. 再次打开 CampusHub。

如果“开发者模式”没有显示，先完成一次侧载并重新打开设置页面。

### 7 天重新签名

免费 Apple ID 的签名通常有效期为 7 天。

在到期前：

1. 使用同一个 Apple ID。
2. 连接 iPhone 与电脑。
3. 打开 Sideloadly。
4. 重新选择同一个 IPA。
5. 点击 `Start` 覆盖安装。
6. 如有提示，再次信任证书。

重新签名时不要先删除 CampusHub。使用同一个 Apple ID 和相同应用标识覆盖安装，可以保留本地数据。删除应用会删除应用沙盒中的本地数据。

## Sideloadly 免费账号与小组件

Sideloadly 使用免费 Apple ID 签名时会移除 App Groups 能力。

因此：

- CampusHub 主应用可以使用。
- WidgetKit 桌面小组件不能正常共享主应用数据。
- App 内课表、成绩等功能不受此限制。
- 需要小组件时，使用 SideStore、AltStore 或支持 App Groups 的付费签名证书。

## 方式二：使用 SideStore

SideStore 支持通过 Wi-Fi 进行 7 天无线刷新，并且支持免费的 App Group。使用 SideStore 安装 CampusHub（并选择保留应用扩展）后，可以使用 WidgetKit 桌面小组件。

::: tip 推荐使用 iloader 一键部署
Windows / macOS / Linux 可直接使用开源工具 [iloader](https://github.com/nab138/iloader/releases/latest) 自动完成 SideStore 下载、签名安装与设备配对文件写入，无需手动配置配对文件。如遇到登录异常，先在 iloader 中执行 `Reset Anisette State`。也可参考 [SideStore 官方安装文档](https://docs.sidestore.io/docs/installation/install)。
:::

### 首次使用 SideStore（WireGuard 本地隧道）

> **关于 LocalDevVPN / StosVPN**：苹果已从全球 App Store 下架 `LocalDevVPN` 与 `StosVPN`，新装用户请直接使用 App Store 官方免费的 **WireGuard** 配合 `SideStore.conf`（国区 App Store 搜不到 WireGuard 时，请临时在 App Store 切换外区 Apple ID 下载）。

1. USB 连接 iPhone 并信任电脑，用 [iloader](https://github.com/nab138/iloader/releases/latest) 登录 Apple ID，点击安装 `SideStore (Stable)`（会自动写入配对文件）。
2. 在 iPhone「设置 → 通用 → VPN 与设备管理」中信任 SideStore 的开发者证书，并确保「隐私与安全性 → 开发者模式」已开启。
3. 在 App Store 下载官方免费的 **WireGuard**。
4. 打开 SideStore，登录同一个 Apple ID，进入 **Settings → User Customizations**：
   - 打开 **EMProxy (WireGuard) Server** 开关；
   - 点击 **Export WireGuard Config** 保存 `SideStore.conf`（若菜单无此项，可直接下载官方 [SideStore.conf](https://github.com/SideStore/SideStore/releases/download/0.1.1/SideStore.conf)）。
5. 打开 **WireGuard**，点击右上角 `+` → `Create from file or archive`，导入 `SideStore.conf`，允许添加 VPN 配置。
6. 确认 iPhone 已连接 **Wi-Fi**，在 WireGuard 中打开隧道开关。
7. 切回 SideStore，进入 `My Apps`，点击 SideStore 右侧的 `7 DAYS` 完成首次刷新激活。

SideStore 的无线刷新依赖 Wi-Fi 与 WireGuard 本地回环隧道。首次安装或配对文件失效时，重新用 iloader 写入配对文件即可。

### 添加 CampusHub 软件源

1. 保持 Wi-Fi 与 WireGuard 本地隧道开启。
2. 用 Safari 打开 CampusHub 下载入口，点击“SideStore 源”。
3. 系统询问是否使用 SideStore 打开时，确认打开并添加软件源。
4. 找到 CampusHub，点击安装或更新。
5. 弹出扩展提示时，务必选择 **Keep App Extensions（保留应用扩展）**，否则无法使用桌面小组件。

也可以在 SideStore 中手动粘贴软件源地址添加，以下载入口当前显示的地址为准。

### 无线续签

1. 在签名到期前连接 **Wi-Fi**。
2. 打开 **WireGuard**，开启 SideStore 本地隧道开关。
3. 打开 SideStore，进入 `My Apps`（确认 `EMProxy` 已开启）。
4. 点击 CampusHub 或 SideStore 右侧显示的剩余天数。
5. 等待刷新完成，确认剩余有效期重新变为 7 天左右。

不要等到应用已经无法打开后才首次刷新。SideStore 官方文档会随系统版本调整具体步骤。

## 添加 CampusHub 小组件

使用 SideStore 或支持 App Groups 的签名方式安装后：

1. 打开 CampusHub。
2. 完成教务登录和课表同步。
3. 返回 iPhone 主屏幕。
4. 长按桌面空白处，点击左上角“添加”。
5. 搜索 CampusHub。
6. 选择小、中或大尺寸。
7. 点击“添加小组件”。
8. 点击“完成”。

小组件需要主应用已经写入课表数据。首次添加后如果为空，打开 CampusHub 刷新课表，再等待系统刷新小组件。

## 常见问题

### 应用显示“无法验证”

打开：

```text
设置 → 通用 → VPN 与设备管理
```

信任对应 Apple ID 的开发者证书。iOS 16 及以上再检查开发者模式。

### 7 天后无法打开

重新用同一个 Apple ID 签名。不要先删除旧应用。Sideloadly 使用电脑重新覆盖安装，SideStore 使用 Wi-Fi 刷新。

### 重新签名后数据还在吗

使用同一个 Apple ID、相同应用标识覆盖安装时，应用数据通常会保留。删除应用、修改应用标识或使用不同签名方式可能导致数据无法继续使用。

重要数据应自行备份。不要把 Apple ID、密码、配对文件或私有签名材料发给他人。

### 小组件没有显示

确认：

1. 使用的是 SideStore、AltStore 或支持 App Groups 的签名方式。
2. CampusHub 已完成课表同步。
3. 已从主屏幕重新添加小组件。
4. iOS 已允许 CampusHub 刷新。
5. 没有使用 Sideloadly 免费 Apple ID 签名。

Sideloadly 免费 Apple ID 会移除 App Groups，因此不能用于 CampusHub WidgetKit 小组件。
