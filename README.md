<p><img src="docs/icon.png" width="128" height="128" alt="Battery app icon"></p>

<h1>Battery</h1>

<p>An iPhone app that turns Apple Watch data into an energy level, a stress score and a sleep score.<br>
Everything is worked out on the phone from Apple Health.</p>

<p><strong>Version 0.1.1</strong> · iOS 26 · iPhone</p>

<p>
  <img src="https://img.shields.io/badge/Swift-f05138" alt="Swift">
  <img src="https://img.shields.io/badge/SwiftUI-0066cc" alt="SwiftUI">
  <img src="https://img.shields.io/badge/HealthKit-fc3158" alt="HealthKit">
  <img src="https://img.shields.io/badge/WidgetKit-0066cc" alt="WidgetKit">
</p>

![Three iPhones on a grey pegboard showing Battery on demo data: the Today page with a headline and six tiles, the heart page at 63 bpm, and the stress page for a day that averaged 38](docs/screenshot.jpg)

Battery reads what an Apple Watch writes to Apple Health and shows how much energy you have left, how hard your body has been working, and how you slept. It is built for one person and one phone, so it is not on the App Store; you build it yourself with Xcode.

- A 0 to 100 battery that sleep charges and stress and activity drain, with a forecast for bedtime.
- Every page says what its number means today in two or three plain sentences.
- Nothing leaves the phone unless you export it yourself.

## How it works

The app opens on Today: one headline for the day and six tiles for battery, stress, sleep, steps, heart rate and weight. Swipe between pages, or use the round button at the bottom right. Each page leads with one number, a short reading written by fixed rules, and charts you can press and hold.

Stress is scored only while you are awake and still, from heart rate and heart rate variability against your own usual levels. The battery charges in sleep and calm rest, drains with stress and movement, and carries over from one day to the next. The sleep score comes from duration, bedtime consistency and interruptions.

Those three are the app's own formulas, and a Tuning screen in Settings changes their constants live. There are seven widgets and four optional notifications, all made on the phone. The pages, formulas and tests are described in [docs/how-it-works.md](docs/how-it-works.md).

## Privacy

There is no account, no server and no analytics. The app asks once to read all Apple Health data, so a new measure can be added later without another prompt. It writes back only a weight or blood pressure reading you enter. Between launches it keeps a small file of computed daily results, not raw readings.

Settings › Export your data builds one JSON file on demand and hands it to the share sheet. You choose what it holds: Battery's own data, a year of Apple Health, or everything. The app keeps no copy.

## Limits

The scores have not been validated, and Battery is not a medical device. It needs a watch or ring that writes heart rate and sleep to Apple Health; with a phone alone, only steps and weight have anything to show. iOS wakes the app about once an hour, so widgets and the high-stress notification can run late. Found a problem? [Open an issue](https://github.com/madebysan/battery/issues).

## Install

You need a Mac with Xcode and the iOS 26 SDK (built with Xcode 27.3, December 2026), an iPhone on iOS 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen), which generates the Xcode project from `project.yml`:

```bash
xcodegen generate
```

Before building, change the development team, bundle identifier prefix and app group in `project.yml` to your own; the widgets read the app's numbers through that group. Then open `battery.xcodeproj`, choose your iPhone and press Run. The first launch asks for Apple Health access and works through two months of history.

The Simulator has no Apple Health data, so there the app runs on a demo person.

---

[MIT](LICENSE).

Made by [santiagoalonso.com](https://santiagoalonso.com)
