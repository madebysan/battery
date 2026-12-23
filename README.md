<p><img src="docs/icon.png" width="128" height="128" alt="Battery app icon"></p>

<h1>Battery</h1>

<p>An iPhone app that turns Apple Watch data into an energy level, a stress score and a sleep score.<br>
Everything is worked out on the phone from Apple Health.</p>

<p><strong>Version 0.4.0</strong> · iOS 26 · iPhone</p>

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
- Blood pressure by day, week, month or year, from Apple Health or a CSV file you import.
- Your iPhone calculates the scores. You choose what to share.

## How it works

The app opens on Today: one headline for the day and six tiles for battery, stress, sleep, steps, heart rate and weight. Swipe between pages, or use the round button at the bottom right. Each page leads with one number, a short reading written by fixed rules, and charts you can press and hold.

Stress is scored only while you are awake and still, from heart rate and heart rate variability against your own usual levels. The battery charges in sleep and calm rest, drains with stress and movement, and carries over from one day to the next. The sleep score comes from duration, bedtime consistency, interruptions and how restoring the night was.

Those three are the app's own formulas, and a Tuning screen in Settings changes their constants live. There are seven widgets and four optional notifications, all made on the phone. The pages, formulas and tests are described in [docs/how-it-works.md](docs/how-it-works.md).

## Privacy

Battery has no account, server or analytics. It asks to read a broad range of Apple Health data up front, including measures the screens don't use. You choose which types to allow. Battery writes back only the weight and blood pressure readings you enter or import.

Battery saves daily results and widget data in two files on your iPhone. It asks iOS to exclude both from backups.

- **Daily summaries** include your baselines and 62 days of results for battery, stress, sleep and steps.
- **The widget snapshot** can include your latest heart rate and weight, today's battery curve, and last night's sleep times and stages. Battery replaces the previous snapshot when it updates, even if you haven't added a widget.

**Settings › Export your data** creates a temporary JSON file. **Settings › Diagnostics › Export this day** shares one day as text. Both open the share sheet so you can choose a destination or cancel. [See what each export includes](docs/how-it-works.md#exports).

## Limits

The scores have not been validated, and Battery is not a medical device. It needs a watch or ring that writes heart rate and sleep to Apple Health; with a phone alone, only steps and weight have anything to show. iOS wakes the app about once an hour, so widgets and the high-stress notification can run late. Found a problem? [Open an issue](https://github.com/madebysan/battery/issues).

## Install

To try Battery with demo data, open `battery.xcodeproj` in Xcode, choose an iPhone simulator running iOS 26 or later and press Run. The generated project is included.

For your own iPhone, use Xcode with the iOS 26 SDK or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Battery was built with Xcode 27.3.

1. Edit `project.yml` before generating. Set `DEVELOPMENT_TEAM` to your Apple Developer team ID and `BATTERY_BUNDLE_ID` to a unique app identifier such as `com.example.battery`. The widget and test identifiers follow it automatically.
2. The app and widget share `BATTERY_APP_GROUP`, which defaults to `group.` followed by your app identifier. If you already have a registered group, set this value to its exact identifier. For an update, keep the same team, app identifier and group as your previous installation.
3. Run the following command in the repository folder after any change to `project.yml`.

```bash
xcodegen generate
```

Open `battery.xcodeproj` and check that both targets use the same App Group under Signing & Capabilities. Choose your iPhone and press Run. The first launch asks for Apple Health access and works through two months of history. Add a Battery widget to the Home Screen to check that it shows the app's numbers.

---

[MIT](LICENSE).

Made by [santiagoalonso.com](https://santiagoalonso.com)
