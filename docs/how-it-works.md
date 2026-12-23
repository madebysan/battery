# How Battery works

This guide covers Battery's pages, formulas, notifications, widgets, exports and tests. See the [README](../README.md) for setup and privacy.

## Pages

- **Today:** the page the app opens on. One headline for the day, one line on what stands out, and six tiles that each open their page.
- **Battery:** a 0 to 100 energy level through the day, one bar per half hour, with what charged it and what drained it.
- **Stress:** a 0 to 100 score with low, medium and high zones, a bar per half hour, and the time spent in each zone.
- **Sleep:** a 0 to 100 score, the night's stages and the overnight vitals.
- **Steps, heart and weight:** the day's values with history, and a ruler for quick weight entry that writes to Apple Health.
- **Blood pressure:** opened from the heart page or the round button. A day, week, month or year at a time, up to a year back, with a two-hour grid for the week, averages by time of day, awake and asleep, and manual entry that writes to Apple Health. **Settings › Import blood pressure** saves averages from a CSV file, shows what it would add first, skips what is already there, and can remove everything it added. The file needs `start`, `end`, `systolic_avg` and `diastolic_avg` columns, with a UTC offset on each time; `measurements` is optional. On a day with imported detail, Battery leaves out Hilo's own daily average.

Rows open history pages for the last 30 or 60 days. A row of buttons under each number picks Day, Week or Month (weight and blood pressure add Year); the arrows beside the date step by that time frame, and tapping the date opens a ruler of days.

## The formulas

All three are the app's own and untested. Every constant is in `Battery/Model/Tuning.swift` and can be changed live on the Tuning screen; the formulas are in `Battery/Engine/Engine.swift`.

- **Stress** is scored for 5-minute blocks in which you are awake and still. A heart-rate score runs from 0 at your sleeping heart rate, through your usual still level, to 100 well above it. When the watch has just taken an HRV reading, a second score from HRV against your usual waking HRV takes a share, fading over half an hour. Sleep, movement and the minutes after a workout are not scored.
- **Battery** charges during sleep, fastest when it is low and in deep sleep, and less after a night that restored less. Fifteen minutes or more of calm, still rest also recharges it, about 5 points for 20 minutes; rests are shown in teal on the day chart and named in the reading. It drains with every waking block, more with stress and with active energy burned. The drain is scaled so a typical day of yours takes off about 70 points, so a stressful day falls faster and a calm one slower.
- **Sleep score** is up to 40 points for time asleep against a goal, 25 for going to bed near your usual time, 15 for few interruptions, and 20 for how restoring the night was: deep sleep, overnight HRV and sleeping heart rate against your own usual. A less restoring night also charges the battery less, down to 70% of a full charge.

Baselines (sleeping and still heart rate, waking HRV, usual bedtime) are learned from the two months of history the app loads. The Diagnostics screen shows what the watch actually delivered.

## Notifications

Four, all optional and made on the phone: a morning note on your night and where your battery starts, an evening note on the day, a late-afternoon battery tip, and one when stress has been high for a while.

## Widgets

Seven: Headline, Six tiles, Where it is heading, Battery and stress, Through the day (which changes at 11 AM and 6 PM), and two for the Lock Screen. Settings › Widget preview shows each with the current numbers.

## What Battery saves on your iPhone

Battery writes one file for its widgets in a folder shared by the app and its widget extension. It includes the headline, the six Today tiles, the battery curve and forecast, and any available sleep times and stages. The file can contain more than the widget you choose to display. Removing a widget from the Home Screen doesn't stop Battery from updating this file.

The app keeps a separate file with your baselines and daily summaries of battery, stress, sleep and steps. It reads detailed samples from Apple Health when it refreshes. It also remembers your settings, when it first received the night's sleep data and when it last sent certain notifications.

## Exports

**Settings › Export your data** offers three choices. Each creates one JSON file.

| Choice | What's in the file |
| --- | --- |
| Battery's data | Scores, readings and daily results for the 62 days Battery loads, plus your baselines and tuning settings. Weight entries and the weights shown in daily results stay within those dates. |
| Apple Health, a year | Battery's data plus a year of daily Health summaries, sleep segments and workout records. This file can also include up to a year of individual weight entries. |
| Apple Health, everything | The daily Health summaries, sleep segments and workout records go back as far as Battery can read. The file still includes 62 days of Battery results and up to a year of individual weight entries. |

“Everything” refers to the date range. Both wider exports summarize measurements by day and report daily counts and durations for events. They omit some Health data, such as ECG recordings and workout routes. The `skipped` list names measures Battery couldn't process. A missing entry can also mean Battery had no readings it could access.

Battery removes the temporary file when you dismiss the share sheet and checks for leftover exports the next time it starts. Any copy you save or send stays with the destination you chose.

**Settings › Diagnostics › Export this day** opens the share sheet with plain text for the selected day. Each five-minute block includes the time, activity label, heart rate, stress and battery level where available.

## Tests

```bash
xcodebuild -project battery.xcodeproj -scheme Battery -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' -parallel-testing-enabled NO test
```

The tests cover the formulas on synthetic days: a normal day, a workout, a calm rest that is not logged, a stressful afternoon, a night with no data, and a run of short nights. They also run every page's words against invented people whose data reaches Apple Health in different shapes (a ring, two sleep sources, a new watch, no wearable at all), and cover the rules behind the Today page, the notifications and the widgets.
