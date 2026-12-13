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

## 方式一：使用爱思助手（国内最省事，推荐）

对于 Windows 用户，[爱思助手](https://www.i4.cn/)自带 Apple 驱动一键修复，无需单独寻找非微软商店版 iTunes / iCloud，也不用折腾本地 VPN。详细图文操作也可直接参考 [爱思助手官方 IPA 签名教程](https://www.i4.cn/news_detail_38195.html)。

### 安装步骤

1. 在电脑下载并安装 [爱思助手](https://www.i4.cn/)，用支持数据传输的线连接 iPhone，解锁手机并点「信任此电脑」，等待爱思助手识别设备。
2. 从 CampusHub 下载入口下载最新 `.ipa` 文件。
3. 在爱思助手顶部点 **「工具箱」→「IPA 签名」**。
4. 切换到 **「使用 Apple ID 签名」**，点击 **「添加 Apple ID」**，输入你的 Apple ID 与密码（手机号账号请加区号，例如 `+86`），按提示完成双重认证。
5. 点击 **「添加 IPA 文件」** 导入 CampusHub 的 `.ipa`，同时勾选该 IPA 和你的 Apple ID，点击右下角 **「开始签名」**。
6. 签名成功后点击 **「打开已签名 IPA 位置」**，将生成的已签名 IPA 拖入爱思助手「应用游戏」界面安装到手机。

### 首次信任与 7 天续签

1. 打开手机 **「设置 → 通用 → VPN 与设备管理」**，找到对应 Apple ID 并点 **信任**。
2. iOS 16 及以上如提示开启开发者模式，在 **「设置 → 隐私与安全性 → 开发者模式」** 打开并重启。
3. 免费 Apple ID 签名有效期为 **7 天**，到期前用同一个 Apple ID 重新签名覆盖安装即可保留数据，**不要先卸载旧应用**。

::: info 小组件说明
爱思助手与 Sideloadly 免费 Apple ID 签名均不包含 App Groups，主应用功能全部可用，但 WidgetKit 桌面小组件无法共享主应用数据。如需桌面小组件，请使用下方的 **AltStore**。
:::

## 方式二：使用 Sideloadly（简洁无广告，支持 macOS / Windows）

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

## 方式三：使用 AltStore（可选，支持桌面小组件）

AltStore 不需要任何本地 VPN 或配对文件，原生支持免费的 App Groups（`ALTAppGroups`）与 **Keep App Extensions**，安装 CampusHub 后可直接使用 WidgetKit 桌面小组件，且与电脑处于同一 Wi-Fi 时支持无线续签。

### Windows 前置准备

1. 安装 Apple 官网的**非 Microsoft Store 版** iTunes 与 iCloud（在 [altstore.io](https://altstore.io/) 底部有官方直链）。
2. 打开 iTunes，使用 MFi 数据线连接 iPhone，在 iPhone 摘要页勾选 **“通过 Wi-Fi 与此 iPhone 同步”** 并点右下角应用（这样后续即可无线续签）。
3. 下载并安装 [AltServer](https://altstore.io/)。

### 安装 AltStore 与 CampusHub

1. 启动 AltServer，右键点击电脑右下角任务栏托盘的菱形图标 → **Install AltStore** → 选择你的 iPhone。
2. 输入 Apple ID 和密码（仅发送给 Apple 用于免费签名）。
3. 在 iPhone「设置 → 通用 → VPN 与设备管理」中信任开发者证书；iOS 16 及以上在「隐私与安全性」中开启 **开发者模式**。
4. 用 iPhone Safari 打开 CampusHub 下载入口，点击 **“AltStore 源”**，确认用 AltStore 打开并添加软件源。
5. 在 AltStore 中找到 CampusHub 并安装；弹出提示时务必选择 **Keep App Extensions（保留应用扩展）** 以启用桌面小组件。

### 无线续签

1. 保持电脑上的 AltServer 在后台运行，且 iPhone 与电脑连接**同一个 Wi-Fi**（或直接插数据线）。
2. 在 7 天到期前打开 AltStore → `My Apps` → 点击 **Refresh All**。
3. 确认剩余有效期重新变为 7 天左右。

::: warning 关于 SideStore
SideStore 0.6.x 依赖 `LocalDevVPN` / `StosVPN` 本地回环 VPN，但苹果已将这些辅助 App 从 App Store 下架，目前新装用户配置门槛较高。如果你的设备之前已安装并保留了 `LocalDevVPN`，仍可通过下载入口的 **SideStore 源** 使用（安装时同样需选择 **Keep App Extensions**）。
:::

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
