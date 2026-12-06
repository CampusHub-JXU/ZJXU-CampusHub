#!/usr/bin/env pwsh
#requires -Version 5.1
<#
.SYNOPSIS
    启动 Android 模拟器并设置为东八区时区（SDK/AVD 自动探测，跨机器可移植）

.DESCRIPTION
    与旧版不同，不再硬编码 %LOCALAPPDATA%\Android\Sdk，SDK 根目录按以下顺序探测：
      1. android/local.properties 的 sdk.dir（Flutter 工程标准做法，随仓库各机器各配）
      2. ANDROID_HOME / ANDROID_SDK_ROOT 环境变量
      3. %LOCALAPPDATA%\Android\Sdk 等常见默认位置
    AVD 名称按以下顺序解析：
      1. -EmulatorName 参数
      2. ANDROID_AVD_HOME（或 ~/.android/avd）下唯一可用的 .ini

    启动前会做预检（WHPX 加速、ADB 服务、AVD 内存/CPU/GPU 配置），启动后会校验
    实际渲染后端（宿主 dGPU / ANGLE / SwiftShader）并给出异常提示。旧的 ADB 服务
    进程会让 `emulator-5554` 长期停在 offline，脚本检测到“无 qemu 进程却残留
    offline 条目”时会自动重启 ADB 服务。

.PARAMETER EmulatorName
    模拟器名称；缺省时自动探测本机唯一的 AVD

.PARAMETER ColdBoot
    不加载 Quick Boot 快照，执行一次完整冷启动（不清除应用数据）

.PARAMETER GpuMode
    覆盖 AVD 的 GPU 后端：auto（跟随 AVD 配置）/ host（宿主 OpenGL，默认推荐）/
    angle_indirect（宿主 ANGLE+D3D11）/ swiftshader_indirect（纯软件，仅排障用）

.PARAMETER Mode
    Default：按 AVD 现有配置启动；
    Performance：显式使用 host GPU、-memory 6144 -cores 6（可用 -MemoryMb/-Cores 覆盖），
                 并在需要时把 AVD 配置校正为同一组数值（-ApplyAvdTuning）；
    Compatibility：软件渲染兜底（swiftshader_indirect），仅当宿主 GPU 驱动异常时使用，
                 帧率会明显下降。
    注意：emulator 36.x 会将 x86_64 客户机 vCPU 上限裁剪到 6，请求更高值只会多一条警告。

.PARAMETER ApplyAvdTuning
    仅与 -Mode Performance 配合：把 AVD 的 hw.ramSize / hw.cpu.ncore / vm.heapSize
    写成本次运行采用的数值，并先备份 config.ini（config.ini.bak-<时间戳>）。

.PARAMETER NoVulkan
    关闭模拟器 Vulkan 特性（-feature -Vulkan），API 36 镜像上用于排除 Guest ANGLE /
    Vulkan 路径的渲染异常。

.PARAMETER BootTimeoutSec
    等待 sys.boot_completed 的最长秒数，默认 300。

.EXAMPLE
    .\emulator_zh.ps1
    有真机在线时跳过；模拟器在线时唤醒后跳过；否则按 AVD 配置启动并设置时区

.EXAMPLE
    .\emulator_zh.ps1 -Mode Performance
    以 6GB 内存 / 6 vCPU / host GPU 的调优参数启动

.EXAMPLE
    .\emulator_zh.ps1 -ColdBoot -GpuMode angle_indirect
    冷启动并强制走宿主 ANGLE 后端

.NOTES
    需要 PowerShell 7（pwsh）。被 .vscode F5 的 preLaunchTask 复用，非交互安全。
    本脚本只启动/唤醒模拟器，绝不执行 -wipe-data、不删除 AVD、不清除应用数据。
#>

param(
    [Parameter()]
    [string]$EmulatorName = "",

    [Parameter()]
    [switch]$ColdBoot,

    [Parameter()]
    [ValidateSet('auto', 'host', 'angle_indirect', 'swiftshader_indirect')]
    [string]$GpuMode = 'auto',

    [Parameter()]
    [ValidateSet('Default', 'Performance', 'Compatibility')]
    [string]$Mode = 'Default',

    [Parameter()]
    [switch]$ApplyAvdTuning,

    [Parameter()]
    [switch]$NoVulkan,

    [Parameter()]
    [int]$MemoryMb = 6144,

    [Parameter()]
    [int]$Cores = 6,

    [Parameter()]
    [int]$BootTimeoutSec = 300
)

$ErrorActionPreference = "Stop"

function Find-AndroidSdkRoot {
    $candidates = @()

    # 1. Flutter 工程 android/local.properties（路径形如 D:\\Android\\Sdk，需还原反斜杠）
    $localProps = Join-Path $PSScriptRoot "..\android\local.properties"
    if (Test-Path $localProps) {
        $sdkDir = (Select-String -Path $localProps -Pattern '^\s*sdk\.dir\s*=\s*(.+)$').Matches |
            ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -First 1
        if ($sdkDir) { $candidates += $sdkDir -replace '\\\\', '\' }
    }

    # 2. 环境变量
    if ($env:ANDROID_HOME) { $candidates += $env:ANDROID_HOME }
    if ($env:ANDROID_SDK_ROOT) { $candidates += $env:ANDROID_SDK_ROOT }

    # 3. 常见默认位置
    $candidates += @(
        "$env:LOCALAPPDATA\Android\Sdk",
        "$env:SystemDrive\Android\Sdk",
        "D:\Android\Sdk"
    )

    foreach ($c in $candidates | Select-Object -Unique) {
        if ($c -and (Test-Path (Join-Path $c "platform-tools\adb.exe"))) {
            return (Resolve-Path $c).Path
        }
    }
    return $null
}

function Find-AvdName {
    param([string]$Requested)

    if ($Requested) { return $Requested }

    $avdHome = $env:ANDROID_AVD_HOME
    if (-not $avdHome) { $avdHome = "$env:USERPROFILE\.android\avd" }
    $ini = Get-ChildItem -Path $avdHome -Filter *.ini -ErrorAction SilentlyContinue |
        Where-Object { (Select-String -Path $_.FullName -Pattern '^path=' -ErrorAction SilentlyContinue) } |
        Select-Object -First 1
    if ($ini) { return $ini.BaseName }
    return $null
}

function Get-AvdHome {
    if ($env:ANDROID_AVD_HOME) { return $env:ANDROID_AVD_HOME }
    return "$env:USERPROFILE\.android\avd"
}

function Get-AvdConfig {
    param([string]$Name)
    $ini = Join-Path (Get-AvdHome) "$Name.avd\config.ini"
    if (-not (Test-Path $ini)) { return $null }
    $map = [ordered]@{ Path = $ini }
    foreach ($line in Get-Content $ini) {
        if ($line -match '^\s*([^=#]+?)\s*=\s*(.*)$') { $map[$Matches[1]] = $Matches[2].Trim() }
    }
    return $map
}

function ConvertTo-MemoryMb {
    param([string]$Raw)
    if (-not $Raw) { return 0 }
    if ($Raw -match '^\s*(\d+)\s*([GgMm]?)') {
        $n = [int]$Matches[1]
        if ($Matches[2] -match '[Gg]') { return $n * 1024 }
        return $n
    }
    return 0
}

function Get-EmulatorSerial {
    param(
        [string]$AdbExe,
        [switch]$RequireDevice
    )
    $lines = & $AdbExe devices 2>$null |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -match '^emulator-\d+\s' }
    if (-not $lines) { return $null }
    if ($RequireDevice) {
        $lines = $lines | Where-Object { $_ -match '^emulator-\d+\s+device$' }
        if (-not $lines) { return $null }
    }
    return (($lines | Select-Object -First 1) -split '\s+')[0]
}

function Test-Hypervisor {
    param([string]$EmulatorExe)
    $output = (& $EmulatorExe -accel-check 2>&1) -join "`n"
    return @{
        Ok      = ($output -match 'is installed and usable|accel:\s*\n?\s*0')
        Raw     = $output.Trim()
    }
}

function Restart-AdbServer {
    param([string]$AdbExe)
    Write-Host "  重启 ADB 服务（清理失效的 offline 传输）..." -ForegroundColor Yellow
    & $AdbExe kill-server 2>$null | Out-Null
    Start-Sleep -Milliseconds 500
    & $AdbExe start-server 2>$null | Out-Null
    Start-Sleep -Seconds 1
}

function Test-StaleOfflineEmulator {
    param([string]$AdbExe)
    $devices = (& $AdbExe devices 2>$null) -join "`n"
    $offline = $devices -match 'emulator-\d+\s+offline'
    $qemu = Get-Process -Name qemu-system-x86_64 -ErrorAction SilentlyContinue
    return ($offline -and -not $qemu)
}

function Set-AvdTuning {
    param(
        [string]$ConfigPath,
        [int]$MemoryMb,
        [int]$Cores,
        [int]$HeapMb = 512
    )
    $backup = "$ConfigPath.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -Path $ConfigPath -Destination $backup -Force
    $content = @(Get-Content $ConfigPath)
    # emulator 的 AVD 解析器只认整数 MB；写 "6G" 会被静默忽略并回落到 2048MB。
    $content = $content -replace '^hw\.ramSize\s*=.*$', "hw.ramSize=$MemoryMb"
    $content = $content -replace '^hw\.cpu\.ncore\s*=.*$', "hw.cpu.ncore=$Cores"
    $content = $content -replace '^vm\.heapSize\s*=.*$', "vm.heapSize=${HeapMb}M"
    if (-not ($content -match '^hw\.ramSize\s*=')) { $content += "hw.ramSize=$MemoryMb" }
    if (-not ($content -match '^hw\.cpu\.ncore\s*=')) { $content += "hw.cpu.ncore=$Cores" }
    if (-not ($content -match '^vm\.heapSize\s*=')) { $content += "vm.heapSize=${HeapMb}M" }
    # 无 BOM 写入：BOM 会粘在第一行键名上，导致该行配置被忽略。
    [System.IO.File]::WriteAllLines($ConfigPath, $content)
    Write-Host "  AVD 配置已调整（备份: $backup）" -ForegroundColor Yellow
}

function Show-Preflight {
    param(
        [string]$AndroidSdk,
        [string]$AvdName,
        [hashtable]$Hypervisor,
        $AvdConfig
    )

    Write-Host ""
    Write-Host "环境预检:" -ForegroundColor Cyan

    # 硬件加速
    if ($Hypervisor.Ok) {
        Write-Host "  [OK] 硬件加速: WHPX 可用" -ForegroundColor Green
    } else {
        Write-Host "  [警告] 硬件加速不可用，模拟器会退化为 TCG 软件虚拟化（极慢）。" -ForegroundColor Yellow
        Write-Host "         $($Hypervisor.Raw -replace "`n", ' ')" -ForegroundColor DarkYellow
        Write-Host "         请确认“Windows 虚拟机监控程序平台”已启用且未被其他虚拟化软件独占。" -ForegroundColor DarkYellow
    }

    # AVD 资源
    if ($AvdConfig) {
        $ramMb = ConvertTo-MemoryMb $AvdConfig['hw.ramSize']
        $cores = [int]($AvdConfig['hw.cpu.ncore'])
        $heap = $AvdConfig['vm.heapSize']
        $gpuMode = $AvdConfig['hw.gpu.mode']

        $ramText = if ($ramMb -ge 1024) { "{0:N0} GB" -f ($ramMb / 1024) } else { "$ramMb MB" }
        Write-Host ("  [info] AVD {0}: 内存 {1} / vCPU {2} / heap {3} / GPU {4}" -f $AvdName, $ramText, $cores, $heap, $gpuMode) -ForegroundColor White

        if ($AvdConfig['hw.ramSize'] -and $AvdConfig['hw.ramSize'] -notmatch '^\d+$') {
            Write-Host "  [警告] hw.ramSize 不是整数 MB（当前 $($AvdConfig['hw.ramSize'])），emulator 会忽略并回落到 2048MB。" -ForegroundColor Yellow
            Write-Host "         建议：.\emulator_zh.ps1 -Mode Performance -ApplyAvdTuning" -ForegroundColor DarkYellow
        }
        if ($ramMb -lt 4096) {
            Write-Host "  [警告] 内存低于 4GB：Android 13+ 镜像在 2GB 下会频繁 LMK/换页，表现为整机卡顿、应用冷启动数十秒。" -ForegroundColor Yellow
            Write-Host "         建议：.\emulator_zh.ps1 -Mode Performance -ApplyAvdTuning" -ForegroundColor DarkYellow
        }
        if ($cores -lt 4) {
            Write-Host "  [警告] vCPU 少于 4，UI 线程与渲染线程会互相抢占。" -ForegroundColor Yellow
        }
        if ($gpuMode -eq 'swiftshader_indirect') {
            Write-Host "  [警告] AVD 配置为纯软件渲染（SwiftShader），帧率会显著低于宿主 GPU。" -ForegroundColor Yellow
        }
        $memTotalMb = [int]((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1MB)
        if ($ramMb -gt 0 -and $ramMb -gt ($memTotalMb * 0.5)) {
            Write-Host "  [警告] AVD 内存超过宿主物理内存的一半（宿主 ${memTotalMb}MB），可能触发宿主换页。" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  [警告] 未找到 AVD 配置文件，跳过资源检查。" -ForegroundColor Yellow
    }

    # 宿主 GPU
    $gpus = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch 'Virtual|Basic|Remote|Parsec|GameViewer|MuMu|SuperDisplay' }
    if ($gpus) {
        foreach ($g in $gpus) {
            Write-Host ("  [info] 宿主 GPU: {0} (驱动 {1})" -f $g.Name, $g.DriverVersion) -ForegroundColor White
        }
    }
}

function Get-RendererReport {
    param([string]$AdbExe, [string]$Serial)

    $sf = (& $AdbExe -s $Serial shell "dumpsys SurfaceFlinger | grep -m1 'Android Emulator OpenGL'") -join ""
    $sf = $sf.Trim()
    if (-not $sf) {
        # 部分版本把渲染器信息放在 RE GLES 段
        $sf = ((& $AdbExe -s $Serial shell "dumpsys SurfaceFlinger | grep -A2 'RE GLES'") -join " ").Trim()
    }
    return $sf
}

function Set-ChinaTimezone {
    param(
        [string]$AdbExe,
        [string]$Serial
    )

    Write-Host ""
    Write-Host "配置时区为东八区..." -ForegroundColor Green

    # 禁用自动时间和时区
    & $AdbExe -s $Serial shell settings put global auto_time 0 | Out-Null
    & $AdbExe -s $Serial shell settings put global auto_time_zone 0 | Out-Null

    # 设置时区为 GMT+8 (东八区)
    & $AdbExe -s $Serial shell settings put global time_zone GMT+8 | Out-Null

    # 设置24小时制
    & $AdbExe -s $Serial shell settings put system time_12_24 24 | Out-Null

    # 验证设置
    Write-Host ""
    Write-Host "验证时区配置:" -ForegroundColor Cyan
    $currentTimezone = & $AdbExe -s $Serial shell settings get global time_zone
    $currentTime = & $AdbExe -s $Serial shell date

    Write-Host "  时区设置: $currentTimezone" -ForegroundColor White
    Write-Host "  当前时间: $currentTime" -ForegroundColor White

    if ("$currentTimezone".Trim() -eq "GMT+8") {
        Write-Host ""
        Write-Host "==========================================" -ForegroundColor Green
        Write-Host "✓ 时区配置成功!" -ForegroundColor Green
        Write-Host "==========================================" -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "==========================================" -ForegroundColor Yellow
        Write-Host "⚠ 时区配置可能未生效，当前时区: $currentTimezone" -ForegroundColor Yellow
        Write-Host "==========================================" -ForegroundColor Yellow
    }
}

function Sync-DeviceClock {
    param(
        [string]$AdbExe,
        [string]$Serial
    )

    Write-Host ""
    Write-Host "校准模拟器时钟..." -ForegroundColor Green

    # Quick Boot 快照会恢复旧的 guest 时钟，而本脚本已关闭 auto_time，开发机也
    # 常常拿不到网络时间。时钟落后会让新签发的 *.zjxu.edu.cn 证书被判为
    # 「尚未生效」，统一认证 / 教务等所有 HTTPS 请求都会以 TLS 握手失败告终。
    $hostEpoch = [int64](
        (Get-Date).ToUniversalTime() - [datetime]'1970-01-01'
    ).TotalSeconds
    $deviceRaw = (& $AdbExe -s $Serial shell date +%s 2>$null | Select-Object -First 1)
    $deviceEpoch = [int64]0
    [void][int64]::TryParse("$deviceRaw".Trim(), [ref]$deviceEpoch)

    $skew = [int64]::MaxValue
    if ($deviceEpoch -gt 0) {
        $skew = $hostEpoch - $deviceEpoch
        if ($skew -lt 0) { $skew = -$skew }
    }

    if ($skew -le 120) {
        Write-Host "  时钟已对齐（偏差 ${skew}s），跳过。" -ForegroundColor White
        return
    }

    Write-Host "  检测到时钟偏差 ${skew}s，写入本机时间..." -ForegroundColor Yellow
    $cst = (Get-Date).ToUniversalTime().AddHours(8)
    $stamp = $cst.ToString('MMddHHmmyyyy.ss')

    # 修改系统时间需要 root；emulator 镜像一般可直接 adb root，失败也不阻断启动。
    & $AdbExe -s $Serial root 2>$null | Out-Null
    Start-Sleep -Seconds 2
    & $AdbExe -s $Serial shell date $stamp 2>$null | Out-Null
    Start-Sleep -Seconds 1

    $currentTime = & $AdbExe -s $Serial shell date
    Write-Host "  当前时间: $currentTime" -ForegroundColor White
}

function Add-NativeWindowControls {
    param(
        [int]$ProcessId
    )

    if (-not ('EmulatorWindowStyle' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;

public static class EmulatorWindowStyle {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern int GetWindowLong(IntPtr hWnd, int index);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern int SetWindowLong(IntPtr hWnd, int index, int value);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(
        IntPtr hWnd,
        IntPtr insertAfter,
        int x,
        int y,
        int width,
        int height,
        uint flags);
}
'@
    }

    $candidateProcessIds = @($ProcessId) + @(
        Get-CimInstance Win32_Process -Filter "ParentProcessId = $ProcessId" |
            Select-Object -ExpandProperty ProcessId
    )
    $window = $candidateProcessIds |
        ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } |
        Where-Object { $_.MainWindowHandle -ne 0 } |
        Select-Object -First 1
    if (-not $window) { return $false }

    $styleIndex = -16
    $style = [EmulatorWindowStyle]::GetWindowLong($window.MainWindowHandle, $styleIndex)
    # Restore the native system menu and the standard min/max buttons.
    $style = $style -bor 0x00080000 -bor 0x00020000 -bor 0x00010000
    [EmulatorWindowStyle]::SetWindowLong($window.MainWindowHandle, $styleIndex, $style) | Out-Null
    [EmulatorWindowStyle]::SetWindowPos(
        $window.MainWindowHandle,
        [IntPtr]::Zero,
        0,
        0,
        0,
        0,
        0x0027) | Out-Null
    return $true
}

$AndroidSdk = Find-AndroidSdkRoot
if (-not $AndroidSdk) {
    Write-Error "未找到 Android SDK：请检查 android/local.properties 的 sdk.dir、ANDROID_HOME 或默认安装位置"
    exit 1
}
$EmulatorPath = "$AndroidSdk\emulator\emulator.exe"
$AdbPath = "$AndroidSdk\platform-tools\adb.exe"

if (-not (Test-Path $EmulatorPath)) {
    Write-Error "找不到 emulator.exe（SDK: $AndroidSdk），请安装 emulator 组件"
    exit 1
}

$AvdName = Find-AvdName -Requested $EmulatorName
if (-not $AvdName) {
    Write-Error "未指定 -EmulatorName 且未在本机找到任何 AVD（已查找 ANDROID_AVD_HOME / ~\.android\avd）"
    exit 1
}

Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "Android 模拟器启动工具" -ForegroundColor Cyan
Write-Host "目标时区: 东八区 (Asia/Shanghai/GMT+8)" -ForegroundColor Yellow
Write-Host "SDK 根目录: $AndroidSdk" -ForegroundColor White
Write-Host "模拟器: $AvdName" -ForegroundColor White
Write-Host "运行模式: $Mode    GPU: $GpuMode" -ForegroundColor White
Write-Host "==========================================" -ForegroundColor Cyan

$hypervisor = Test-Hypervisor -EmulatorExe $EmulatorPath
$avdConfig = Get-AvdConfig -Name $AvdName
Show-Preflight -AndroidSdk $AndroidSdk -AvdName $AvdName -Hypervisor $hypervisor -AvdConfig $avdConfig

# -Mode Performance 会显式覆盖资源参数；-ApplyAvdTuning 才把数值写回 AVD。
if ($Mode -eq 'Performance' -and $ApplyAvdTuning -and $avdConfig) {
    # 必须比较原始字符串：6G 折算后等于 6144，但 emulator 只认整数 MB。
    $rawRam = "$($avdConfig['hw.ramSize'])"
    $rawCores = "$($avdConfig['hw.cpu.ncore'])"
    if ($rawRam -ne "$MemoryMb" -or $rawCores -ne "$Cores") {
        Set-AvdTuning -ConfigPath $avdConfig.Path -MemoryMb $MemoryMb -Cores $Cores
        $avdConfig = Get-AvdConfig -Name $AvdName
        Write-Host ("  [OK] AVD 已校正: hw.ramSize={0} / hw.cpu.ncore={1} / vm.heapSize=512M" -f $MemoryMb, $Cores) -ForegroundColor Green
    }
}

# 旧的 ADB 服务进程会让模拟器长期停在 offline：没有 qemu 进程却仍显示 offline 即为残留。
if (Test-StaleOfflineEmulator -AdbExe $AdbPath) {
    Restart-AdbServer -AdbExe $AdbPath
}

# 设备守卫（非交互，供手动运行与 .vscode preLaunchTask 复用）：
# 1. 有真机在线 -> 跳过，调试直接用真机；
# 2. 有任意模拟器在线 -> 唤醒屏幕（避免熄屏黑屏假死）后跳过，避免重复拉起。
# adb 在 Windows 输出带 \r，需 Trim 后再匹配。
$deviceLines = & $AdbPath devices |
    ForEach-Object { $_.Trim() } |
    Where-Object { $_ -match '\t\w+$' }

if ($deviceLines | Where-Object { $_ -notmatch '^emulator-' }) {
    Write-Host ""
    Write-Host "检测到真机，跳过模拟器启动。" -ForegroundColor Yellow
    exit 0
}

$existingEmulator = Get-EmulatorSerial -AdbExe $AdbPath -RequireDevice
if ($existingEmulator) {
    Write-Host ""
    Write-Host "检测到模拟器已在线（$existingEmulator），唤醒屏幕并校准时钟。" -ForegroundColor Yellow
    & $AdbPath -s $existingEmulator shell input keyevent KEYCODE_WAKEUP 2>$null
    Sync-DeviceClock -AdbExe $AdbPath -Serial $existingEmulator
    Get-Process -Name qemu-system-x86_64 -ErrorAction SilentlyContinue |
        Where-Object { $_.MainWindowHandle -ne 0 } |
        ForEach-Object { Add-NativeWindowControls -ProcessId $_.Id | Out-Null }
    exit 0
}

# 启动模拟器
Write-Host ""
Write-Host "启动模拟器: $AvdName ..." -ForegroundColor Green

$effectiveGpu = $GpuMode
if ($Mode -eq 'Compatibility') { $effectiveGpu = 'swiftshader_indirect' }
elseif ($Mode -eq 'Performance' -and $effectiveGpu -eq 'auto') { $effectiveGpu = 'host' }

$emulatorArguments = @(
    "-avd", $AvdName,
    "-timezone", "Asia/Shanghai",
    "-no-boot-anim"
)
if ($effectiveGpu -ne 'auto') { $emulatorArguments += @("-gpu", $effectiveGpu) }
if ($Mode -eq 'Performance') {
    $emulatorArguments += @("-memory", "$MemoryMb", "-cores", "$Cores")
}
if ($NoVulkan) { $emulatorArguments += @("-feature", "-Vulkan") }
# 内存/核心数只有在冷启动时才真正生效：Quick Boot 会用快照里的旧 RAM 映射，
# 表现为 -memory 6144 却只有 2GB。Performance 模式因此总是绕过快照（不清数据）。
$forceColdBoot = $ColdBoot -or ($Mode -eq 'Performance')
if ($ColdBoot) {
    Write-Host "使用完整冷启动，不加载 Quick Boot 快照。" -ForegroundColor Yellow
} elseif ($Mode -eq 'Performance') {
    Write-Host "Performance 模式使用冷启动，确保内存 / vCPU 设置生效。" -ForegroundColor Yellow
}
if ($forceColdBoot) { $emulatorArguments += "-no-snapshot-load" }

$launchArgs = $emulatorArguments
$emulatorProcess = Start-Process -FilePath $EmulatorPath -ArgumentList $launchArgs -WindowStyle Normal -PassThru

function Wait-EmulatorBoot {
    param(
        [int]$TimeoutSec,
        [System.Diagnostics.Process]$Process
    )

    $script:windowControlsAppliedLocal = $false
    $maxAttempts = [int][math]::Ceiling($TimeoutSec / 2)
    $attempt = 0
    $offlineStreak = 0
    $serial = $null

    while ($attempt -lt $maxAttempts) {
        Start-Sleep -Seconds 2
        $attempt++

        if (-not $script:windowControlsAppliedLocal) {
            $script:windowControlsAppliedLocal = Add-NativeWindowControls -ProcessId $Process.Id
        }

        if (-not $serial) {
            $serial = Get-EmulatorSerial -AdbExe $AdbPath
        }
        if (-not $serial) {
            $offlineStreak++
            if ($offlineStreak -eq 20) {
                Write-Host "  模拟器尚未出现在 ADB 设备列表（已 40s），继续等待..." -ForegroundColor DarkGray
            }
            continue
        }

        $state = (& $AdbPath -s $serial get-state 2>$null) -join ""
        if ($state -notmatch 'device') {
            $offlineStreak++
            if ($offlineStreak -eq 25) {
                Write-Host "  设备 $serial 持续 offline（50s），尝试重启 ADB 服务重新握手..." -ForegroundColor Yellow
                & $AdbPath disconnect $serial 2>$null | Out-Null
                Restart-AdbServer -AdbExe $AdbPath
                $serial = Get-EmulatorSerial -AdbExe $AdbPath
            }
            if ($offlineStreak -ge 60) {
                return @{ Ok = $false; Reason = 'offline'; Serial = $serial }
            }
            continue
        }

        $offlineStreak = 0
        $bootCompleted = (& $AdbPath -s $serial shell getprop sys.boot_completed 2>$null) -join ""
        if ($bootCompleted.Trim() -eq "1") {
            return @{ Ok = $true; Serial = $serial }
        }

        if ($attempt % 10 -eq 0) {
            Write-Host "  等待中... ($attempt/$maxAttempts)" -ForegroundColor Gray
        }
    }

    return @{ Ok = $false; Reason = 'timeout'; Serial = $serial }
}

$bootResult = Wait-EmulatorBoot -TimeoutSec $BootTimeoutSec -Process $emulatorProcess

# 快照与当前 GPU/内存配置不匹配时会卡在 offline 或长时间不完成启动：
# 自动回退到一次冷启动（不清数据），不删除任何快照。
if (-not $bootResult.Ok -and -not $forceColdBoot) {
    Write-Host ""
    Write-Host "启动未在预期时间内完成（$($bootResult.Reason)），回退为冷启动重试..." -ForegroundColor Yellow
    Get-Process -Id $emulatorProcess.Id -ErrorAction SilentlyContinue | Stop-Process -Force
    Get-Process -Name qemu-system-x86_64 -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 3
    Restart-AdbServer -AdbExe $AdbPath

    $retryArgs = $emulatorArguments + "-no-snapshot-load"
    $emulatorProcess = Start-Process -FilePath $EmulatorPath -ArgumentList $retryArgs -WindowStyle Normal -PassThru
    $bootResult = Wait-EmulatorBoot -TimeoutSec $BootTimeoutSec -Process $emulatorProcess
}

if (-not $bootResult.Ok) {
    Write-Error "等待设备启动失败（$($bootResult.Reason)）。可尝试：.\emulator_zh.ps1 -ColdBoot；若仍失败，检查 WHPX 与 GPU 驱动。"
    exit 1
}

$serial = $bootResult.Serial
Write-Host ""
Write-Host "设备已就绪: $serial" -ForegroundColor Green

Set-ChinaTimezone -AdbExe $AdbPath -Serial $serial
Sync-DeviceClock -AdbExe $AdbPath -Serial $serial

# 渲染后端校验：确认真在用宿主 GPU，而不是 SwiftShader/WARP 之类的软件路径。
$renderer = Get-RendererReport -AdbExe $AdbPath -Serial $serial
$ramLine = ((& $AdbPath -s $serial shell "grep MemTotal /proc/meminfo") -join "").Trim()
$cpuLine = ((& $AdbPath -s $serial shell "grep -c processor /proc/cpuinfo") -join "").Trim()

Write-Host ""
Write-Host "运行状态:" -ForegroundColor Cyan
if ($renderer) {
    Write-Host "  [info] 渲染后端: $renderer" -ForegroundColor White
    if ($renderer -match 'SwiftShader|Basic Render|llvmpipe|software') {
        Write-Host "  [警告] 当前是软件渲染，帧率会明显偏低。请用 -GpuMode host 重启，并确认宿主 GPU 驱动正常。" -ForegroundColor Yellow
    }
} else {
    Write-Host "  [警告] 未取到 SurfaceFlinger 渲染器信息，无法确认 GPU 后端。" -ForegroundColor Yellow
}
if ($ramLine) { Write-Host "  [info] 客户机内存: $ramLine" -ForegroundColor White }
if ($cpuLine) { Write-Host "  [info] 客户机 vCPU: $cpuLine" -ForegroundColor White }

# 客户机资源与请求值对不上时明确报警，避免"以为调了 6GB 实际还是 2GB"。
if ($Mode -eq 'Performance') {
    $guestMemKb = 0
    if ($ramLine -match 'MemTotal:\s*(\d+)\s*kB') { $guestMemKb = [int64]$Matches[1] }
    $guestCores = 0
    [void][int]::TryParse($cpuLine, [ref]$guestCores)
    if ($guestMemKb -gt 0 -and $guestMemKb -lt ($MemoryMb * 1024 * 0.9)) {
        Write-Host ("  [警告] 请求内存 {0}MB，客户机实际仅 {1}MB。请执行 -ColdBoot 并检查 hw.ramSize 是否为整数 MB。" -f $MemoryMb, [int]($guestMemKb / 1024)) -ForegroundColor Yellow
    }
    if ($guestCores -gt 0 -and $guestCores -lt $Cores) {
        Write-Host ("  [警告] 请求 vCPU {0}，客户机实际 {1}（emulator 可能按镜像限制做了裁剪）。" -f $Cores, $guestCores) -ForegroundColor Yellow
    }
}

Write-Host ""
Write-Host "模拟器已就绪，可以开始 Flutter 开发了!" -ForegroundColor Cyan
