<p align="center">
  <img src="docs/images/app-icon.png" width="112" height="112" alt="ChronoDesk 图标">
</p>

<h1 align="center">ChronoDesk</h1>

<p align="center">通过解锁与锁屏自动记录工时的 macOS 原生菜单栏应用。</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="#快速开始">快速开始</a> ·
  <a href="docs/guide.md">使用指南</a> ·
  <a href="CHANGELOG.md">更新记录</a>
</p>

![ChronoDesk v1.1.6 工时记录界面，使用示例数据展示周工时和日均](docs/images/work-history.png)

## 功能

- 在菜单栏查看今日工时、本周和近 7 天日均。
- 用日历、工时走势或每日时段回看记录，支持手动调整、确认周末工时和导出 CSV。
- 设置每日与近 7 天日均目标，查看预计达标时间，按需开启打卡或达标提醒。
- 工时和设置保存在本机，支持备份与恢复。

## 快速开始

支持 macOS 13 及以上的 Apple 芯片与 Intel Mac。

### 下载安装

从 [GitHub Releases](https://github.com/banyeorlando/ChronoDesk/releases) 下载 DMG，打开后将 ChronoDesk 拖入「应用程序」。

启动后，点击菜单栏里的沙漏或工时数字查看今日概览。选择「打开工时记录」即可查看历史。

### 从源码构建

需要支持 Swift 6 的 Xcode 或 Command Line Tools。

```bash
git clone https://github.com/banyeorlando/ChronoDesk.git
cd ChronoDesk
./scripts/build-native-app.sh
open release-native/ChronoDesk.app
```

## 工时怎么算

每日工时按首次解锁到最后锁屏的跨度计算，中途锁屏休息也计入。周末记录在确认工作后纳入统计。详细规则见[工时口径](docs/guide.md#工时口径)。

## 开发与打包

```bash
swift test
./scripts/build-native-app.sh --dmg
```

DMG 会生成到 `release-native/`。可在 [GitHub Actions](https://github.com/banyeorlando/ChronoDesk/actions/workflows/native.yml) 查看自动测试和打包记录，更多命令见[开发与打包指南](docs/guide.md#原生开发与打包)。
