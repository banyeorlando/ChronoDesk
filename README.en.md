<p align="center">
  <img src="docs/images/app-icon.png" width="112" height="112" alt="ChronoDesk icon">
</p>

<h1 align="center">ChronoDesk</h1>

<p align="center">A native macOS menu bar app that tracks work hours from screen unlock and lock events.</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="docs/guide.md">User guide (中文)</a> ·
  <a href="CHANGELOG.md">Changelog (中文)</a>
</p>

![ChronoDesk v1.1.6 work history showing weekly totals and daily averages with sample data](docs/images/work-history.png)

## Features

- See today's work hours and your weekly and rolling seven-day averages in the menu bar.
- Browse past hours by calendar, chart, or daily timeline. Adjust times, confirm weekend work, and export CSV.
- Set daily and seven-day average goals, see when you're likely to reach them, and turn on optional clock-in or goal reminders.
- Keep records and settings on your Mac, with backup and restore.

## Quick start

ChronoDesk supports macOS 13 or later on Apple silicon and Intel Macs.

### Install

Download the DMG from [GitHub Releases](https://github.com/banyeorlando/ChronoDesk/releases), open it, and drag ChronoDesk to Applications.

After launch, click the hourglass or the time in the menu bar to see today's overview. Choose **打开工时记录** (Open Work History) to browse past records.

### Build from source

Use Xcode or the Command Line Tools with Swift 6 support.

```bash
git clone https://github.com/banyeorlando/ChronoDesk.git
cd ChronoDesk
./scripts/build-native-app.sh
open release-native/ChronoDesk.app
```

## How hours are counted

Daily hours run from your first unlock to your last lock, including time when the screen is locked in between. Weekend hours count after you confirm the workday. See the [calculation rules (中文)](docs/guide.md#工时口径) for details.

## Development and packaging

```bash
swift test
./scripts/build-native-app.sh --dmg
```

Find the DMG in `release-native/`. [GitHub Actions](https://github.com/banyeorlando/ChronoDesk/actions/workflows/native.yml) runs the tests and builds the installer. See the [build guide (中文)](docs/guide.md#原生开发与打包) for more commands.
