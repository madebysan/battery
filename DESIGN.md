# Design: Glow

Battery has one look, called Glow. It is defined in code in `Battery/Design`: `Glow.swift` (colours, type, motion), `GlowScreen.swift`, `GlowComponents.swift`, `DaySwitcher.swift`, `HeroArt.swift` and the chart files; this file describes the rules those files implement. It describes the app as it is. What was tried and dropped is at the end.

## Principles

1. **One answer per screen.** Each page opens with one large number and a short reading of it in plain sentences. Everything else is below.
2. **Colour is the status.** A soft glow behind the number carries the state. There are no status badges or icons doing that job.
3. **Segmented, not smooth.** Levels and shares are drawn as rows of small pills, never as continuous progress bars or rings.
4. **Today against your usual.** Where a personal baseline exists, show it as a range next to the value or as a band behind the chart.
5. **Every "now" has a time.** Readings arrive from the watch with a delay, so a current value states when it was taken.
6. **Quiet cards.** White cards on warm paper, hairlines between rows, no borders, one soft shadow.
7. **No data is quiet.** A page with nothing to show takes a calm colour, never a warning one, says why in words, and draws no chart of a guess.

## Colour

| Role | Value |
|---|---|
| Paper (background) | `#FBF8F4` |
| Ink (text, filled pills, primary buttons) | `#1D1A17` |
| Mute (secondary text) | `#746B62` (4.9:1 on paper, 5.2:1 on white) |
| Hairline | `#F0EBE4` |
| Track (empty pills in cards, usual band) | `#EFE9E2` |
| Card | white |
| Sleep | `#5B66C9` |
| Steps | `#3AA76D` |
| Heart | `#E5484D` |
| Weight | `#B9A892` |
| Stress low, medium, high | teal, amber, red-orange |
| Sleep stages: awake, REM, core, deep | `#F0A86B`, `#8FB4F2`, `#5B7FE0`, `#3A3F9E` |
| Words that grade something (`Glow.gradeColor`) | green Excellent, blue Good, orange Fair, red Poor |

The glow is three blurred circles of one hue. The hue comes from the page's state:

- **Battery:** from red-orange when empty, through amber, to yellow-green when full.
- **Stress:** teal for low, amber for medium, red-orange for high.
- **Every other page** uses a fixed hue in the calm tone: less saturated and lighter, because its colour names the measure, not a state. Full strength is reserved for battery and stress. Blood pressure's purple runs at about two thirds strength, because it reads heavier than the other hues.

Text over the glow is always ink, never white, so it stays readable at every hue. The app is light-only.

## Type

- **Numbers and headings:** the system serif (New York), regular weight. Hero numbers are 108 points on every page and shrink to fit; row values are 28 to 30; page headings (the summary's headline, Settings, Export) are 30. Page headings grow with the text size setting (`Glow.heading`) and are marked as headings for VoiceOver.
- **Everything else:** the system sans at standard text styles, so it follows the reader's text size.
- **Labels above a hero or card:** small, semibold, uppercase, widely spaced.

## Pages and navigation

Seven pages sit side by side (`PagerView`): summary, battery, stress, sleep, steps, heart, weight. Blood pressure is a pushed page that opens from its own card under the heart page's hero and from the speed dial. The app opens on the summary. Swiping carries the page across, and pulling past either end loops round to the other.

- **Navigation is one button.** A round glass button at the bottom right shows the page in view, filled, in that page's colour. Tapping it opens a speed dial: the page behind blurs, and the other pages rise above the button, each a white round button with its icon in the page's colour and its name beside it, with Settings at the top. The button becomes a close mark. Choosing a page, tapping the blurred page, or swiping to another page closes it.
- **The top bar holds one thing, the date.** It is plain text between two small arrows, in soft ink, in the middle ("Today · Dec 19", "Yesterday · Dec 18", then "Wed, Dec 16"). With Week or Month chosen it names the stretch instead: "Last 7 days" when it ends today, its dates ("Dec 10 – Dec 16") further back. Swiping across it or tapping an arrow moves by what is on show, a day, a week or a month; tapping it opens the day sheet. It sits above the row of pages, so its swipe never reaches them. It fades out while the dial is open and once the page has scrolled, since plain text has nothing behind it. Weight and blood pressure work the same way with their own stretches.
- **The day sheet** is a ruler in the style of the weight entry (`DayPickerSheet`, `DayRuler`): the date in one small line, one tick a day with today at the right end and each week's first day dated, and the page behind following as the ruler moves. It also holds a Today button once you have moved back, and Done. With Week or Month chosen, the day picked is the last one on show.
- **The time frame** is chosen from one row of buttons under the hero, the same on every page that has one (`TimeFramePicker`): Day, Week and Month on battery, stress, sleep, steps and heart (shared between them); Day, Week, Month and Year on blood pressure; Week, Month and Year on weight, which holds one entry a day at most. Week and Month are the 7 and 30 days ending on the day chosen. Today has no row: it is always one day. The row changes only what is under it: the hero above it never changes with it (on weight its words and strip cover the last 30 days), while the arrows in the top bar move the hero along with everything else.
- **Between pages** the content pushes sideways while each page's glow and art are held still on screen and fade by how far the page has gone (`HeldGlow`). The backgrounds blend in place, so two colours never meet in a line.
- **Rows are the way in.** Where a row on a page has a secondary page behind it, the row itself opens it (`RowLink`); there are no separate link cards. A row that names one of the main pages slides the pager to it. Rows carry no chevron, because nearly every row opens something.
- **Adding a reading** is a quiet full-width capsule under the hero, or under the first chart on blood pressure (`AddButton`: "Log weight", "Log a reading"), not a + in the top bar.

## The summary page

For a ten-second look (`TodayView`, rules in `Summary`). A serif headline names the battery's state and the one thing that best explains it ("Draining fast on a short night."). One line under it is led by whichever measure is furthest off. The two sit centred in a fixed block, so a short day does not leave gaps and the tiles never move between days.

Below are six tiles in two columns: name, a coloured word, the number, a short strip and one line. The word is green, blue, orange or red as on the sleep score, or grey when there is nothing to judge. Each tile opens its page. The three rows share the height left on the screen, so the page fills the phone. At the accessibility text sizes the tiles become one column and grow with their words, as does the headline block. The summary is always one day; on an earlier day the same layout reads in the past tense as that day's record.

## Heroes

Every hero is the same height with the same number size, so what follows starts at the same place on every page. A hero has three text styles and no more: the small capital label, the serif number, and the reading.

- **The reading** is two or three sentences under the number: the fact, then one or two insights (a comparison with your usual, the week before or the last 7 days, a range, or where it is heading). Four lines are always reserved (six at the two largest ordinary text sizes); at the accessibility sizes there is no limit and the hero grows. It is written by rules from numbers the app already has (`Reading`, plus the steps, heart and measure pages' own lines), appears at once and follows the numbers. There is no verdict word in front, no source label and no disclaimer. Each reading stays on its own page's subject. A new sentence must be checked against the four lines on demo data.
- **The strip** is one row of 34 tall pills under the reading (`HeroGauge`; sleep draws its night with `SleepStrip`), with a small label under each end saying what the ends are: Empty and Full, Calm and High stress, bedtime and waking, 0 and a usual day, today's low and high, the 30-day or period lowest and highest. Battery and stress fill toward 100, steps toward the top of a usual day. Heart, blood pressure and weight show where the number sits between a low and a high. Unlit pills are a 14% wash of the strip's own colour (`Glow.track`), so they sit in the glow and still show on paper. A value at the bottom of its range lights one pill. With no range to place the number in, there is no strip. A hero with no strip (the history and measure pages, a day with nothing to place) has no slot either: its first card sits close under the words. The labels sit side by side, or one under the other when large text would cut them.
- **Hero labels** do not say "right now" or "since midnight".

Each main page also has its own picture behind the number, built from the measure's own shape (`HeroArt.swift`):

- **Battery, a level:** the glow fills from the bottom to the battery level and replaces the ordinary glow. It breathes slowly, more when full.
- **Stress, a band:** the zone's soft colour in the shape of the day's stress, with no line. It breathes faster and deeper as stress rises.
- **Heart, a beat:** today's number swells at the latest rate with a faint ring spreading behind it. Still under Reduce Motion and on past days.

**Hero backgrounds stay quiet.** The number is the hero; the background's only jobs are to carry the state in its colour and to give the page a shape of its own. So: paper, one soft colour, ink text at every level. A background never needs enough contrast to be noticed, never changes the colour of the text, and never shows objects.

## Components

- **Card:** white, 8-point continuous corners (`Glow.cardRadius`), 20-point padding, optional uppercase title with a trailing note.
- **Dot strip:** a row of pills filled from the left. 34 tall pills for a hero strip, shorter rows for zone and stage breakdowns and summary tiles.
- **Stat row:** title and detail on the left, serif value and unit on the right, hairlines between.
- **Zone row and points row:** a name, a short strip and its share; the sleep score's parts show a coloured word (Excellent, Good, Fair, Poor), not points out of a maximum.
- **How-it-works card (`HowCard`):** at the foot of the battery and stress pages, six short named points on how the number is worked out, with figures taken from the live baselines and settings.
- **Primary button:** a full-width ink capsule with white text, at least 52 points tall. There is one per screen at most.
- **Quiet button:** the same capsule in a 7% ink wash with ink text (`AddButton`, Cancel, Reset to defaults).
- **Ruler:** a horizontal row of ticks that scrolls under a fixed marker and settles on a tick, with a tick of haptic feedback. Used to enter a weight and to choose a day.
- **Entry sheets fit their content** (`fittedSheet()`): as tall as their controls plus 20 points, never a fixed height.
- **Widgets:** each is a piece of the app, on paper with a soft glow: the small capital label with the coloured word across from it, the serif number or the summary's headline, and a labelled strip. Seven (`WidgetDesign`): Headline (small, medium), Six tiles (large; four in medium), Where it is heading (the day's curve and forecast; small, medium), Battery and stress (medium), Through the day (medium; last night until 11 AM, the battery until 6 PM, the day and one suggestion after), and two for the Lock Screen (battery above the clock, as a ring or with its strip; stress as a ring). Lock Screen widgets are one colour by the system's rule, so the word carries the state. When the numbers are not today's, the label says the day they are from. The app writes the words (`WidgetSnapshot`, `WidgetWords`); the widget only draws them.

## Secondary pages

**History pages** (`HistoryViews.swift`, `HistoryCharts.swift`) are pushed pages that show a measure over the last 30 or 60 days: one each for sleeping heart rate, resting heart rate, HRV overnight, breathing, blood oxygen and wrist temperature, and one each for sleep, battery and stress. Their period (30 or 60 days) is plain text in the top bar, like the date on the main pages. A night measure is drawn as soft dots for each night, an ink line for the 7-night average and a pale band for the usual range. Every chart there uses the `DayChart` frame: readout line on top, dates along the bottom, scale on the right, press and hold to read a day.

- Every secondary page says what it is: one short paragraph under the first chart, in the note style.
- A history page does not list its recent nights or days under a chart that already shows them.
- **Sleep page order:** how the score adds up, last night, stages, bedtime, through the night. Through the night shows its four readings as four charts one under another; nothing sits behind a tab control.
- **Blood pressure** shows a day, a week, a month or a year, and opens on the last 7 days. The period is chosen from the time frame row under the hero; the arrows in the top bar step back by one period. The chart and every card follow it; the hero above the row does not, and always shows the last day on show. Day is a line, Week draws every reading, Month and Year draw a bar from lowest to highest with a mark at the average; tapping one opens that day or week, and holding reads it. Week also has a grid, Hour by hour: a row a day, newest first, a square for every two hours, darker where the top number was higher, on a fixed scale so weeks compare. Tap a square to read it, a day to open it. Higher readings uses 130/80 as a line to point at readings, and says it is not a diagnosis. Log a reading sits under the chart.
- **Weight** shows a week, a month or a year (opening on a month), steps back by one with the arrows, and keeps its Entries list with every entry in the stretch.

## Settings and its pages

Settings, Export, Notifications, Widget preview, Diagnostics and Tuning are the app's own pages (`SettingsPage`): paper and a quiet glow, a serif heading with one line under it, then white cards with hairline rows. There are no system grey lists.

- A Settings row has a semibold title, a quieter line under it, and on the right either a plain value or a small arrow. The arrow is the one exception to "rows carry no chevron": Settings mixes rows that open a page with rows that only state something.
- Switches and sliders are tinted ink.
- **Export** asks what the file should hold, with three choices, a panel saying what the chosen file contains, and one ink Export button. While it runs the choices dim, a strip fills with the measure being read named under it, and the button becomes Cancel.
- **Notifications** has one switch over all of them, a switch for each kind, the evening time, the high-stress threshold, and a card with a way into iPhone Settings when the system has them switched off.

## Glass

Controls that float over the page use iOS 26 system glass (`glassEffect`): the navigation button and the back button. Glass is for controls and navigation only. Cards, heroes and charts stay on paper and white; do not put glass on content.

## Charts

- Every chart has a key row above it: its legend, or a short caption. Touch or drag on the chart and that row becomes the reading at that moment, with a marker on the chart.
- Gridlines are dashed hairlines. Value labels sit on the trailing edge.
- Time runs left to right across the full day, with a label every six hours.
- Sleep is a pale violet band behind the data; activity is a pale green band. Both are states of their own, never drawn as stress.
- **Day charts are capsules.** Battery and stress through the day are drawn as one rounded bar per half hour (`HalfHour`, `capsule`), the same shape as the hero strips and the heart page's range by hour. Stress capsules take their zone's colour; time that was not scored (asleep, moving, no reading) is a short pale capsule, with no coloured wash behind. The peak half hour carries its number in serif. Every other bar in the app has capsule ends too (steps by hour, history bars, hours asleep); only stacked bars and sleep stage blocks are square. Sleep is never a wash behind a chart: sleeping hours are capsules in the sleep colour, and a blood pressure reading taken asleep takes that colour. Holding any chart does the same four things: the key row becomes the reading for the bar or point under the finger, the rest dim, a thin line passes through it, and there is one tick per bar.
- The battery chart's capsules are as tall as the level: indigo while sleep charged it, the level's own colour while it drained, paler where there was no reading, and pale and empty for the forecast. The waking level and the level now are written over their capsules. It no longer carries a strip for charging and draining or a second stress chart: the cards under it and the stress page say those. Press and hold still reads the 5-minute block under the finger.
- Sleep stages are rounded blocks in the stage colours joined by thin risers. Overnight readings are dots with an ink trend line.
- Blood pressure uses ink circles for systolic and plum diamonds for diastolic, with dashed reference lines at 120 and 80 on the day chart. Its charts are in `PressureCharts.swift`.
- History is one bar per day. The selected day is solid and the others are half strength; the usual range is a band behind them.

## Motion

Every animation uses a named one from `Motion` in `Glow.swift`; do not add loose durations in views. Most are springs, so a change can be interrupted and carries on from where it was.

- **Press:** rows and buttons dim the moment a finger lands.
- **Strips:** pills fill from the left when a strip appears and glide when its value changes.
- **Cards:** on arriving at a page, cards rise 16 points and fade in, each a moment after the one above.
- **Speed dial:** opens in about 0.3 seconds, rows rising one after another from the one nearest the thumb, and closes in about 0.2, so it is gone before the chosen page arrives (`Motion.menuOpen`, `Motion.menuClose`).
- **Between pages:** content moves; glows blend in place (see Pages and navigation).
- **Loading:** no spinner and no words. The glow drifts through the pages' colours, one every 1.25 seconds, while a short band of light runs along a strip of 18 pills (`LoadingView`, `Motion.loaderBeat`).
- **Numbers:** hero numbers roll to their new value.
- **Glow:** its colour eases when the state changes.
- **Scrolling:** once a page has scrolled, the date fades out and a short fade to paper keeps the status bar readable. The foot of every main page fades to paper under the navigation button, so a row passing there dissolves and is never half covered.
- **Off screen:** anything that keeps moving (the breathing backgrounds, the heart beat) stops while its page is not showing.
- **Reduce Motion:** movement and scaling are replaced by a short fade; strips appear already filled; the loader's strip breathes in place.

## Accessibility

- Sans text follows Dynamic Type; hero numbers shrink to fit instead of clipping. Nothing a person needs to read is cut at the largest sizes: readings, tiles and strip labels grow or stack.
- Secondary text is at least 4.5:1 against its background; the grading words are checked the same way.
- With the speed dial open, VoiceOver stays inside it, and the navigation button is read after the page's content.
- Each hero, row and tile reads as one element to VoiceOver.
- Charts carry a text label, and the same facts appear in the rows beneath them.
- The rulers are adjustable elements: swipe up or down to change the value. The date has a button for the day before and the day after.
- Interactive targets are at least 44 points.

## One system

Ideas can come from anywhere, but they are redrawn in this vocabulary before they ship. A new chart or control does not bring its own colours, icons or shapes.

- A level or a share is pills.
- A state is the glow and the colour of the line or bar that carries it. Nothing else changes colour to signal state.
- Sleep is always the same colour: capsules, bars and points that happened asleep are drawn in it, never a band behind the data.
- A new screen is prototyped in HTML first unless it follows an existing page.

## Tried and dropped

Do not bring these back without being asked.

- **A weather sky for stress** (clouds, lightning, a storm). Recognisable shapes need contrast to read, so they competed with the number and muddied the page's colour.
- **A bar of icons at the bottom.** Four, then six, then seven icons; it became too much, and one button with a speed dial replaced it.
- **A glass pill for the date,** with a menu of Previous day and Next day. The plain date and the ruler sheet replaced it.
- **Pages meeting side by side** on a swipe, and then a cross-fade in place. The first showed a hard line between two glows; the second felt abrupt and overlapped text.
- **White unlit pills** on hero strips. They stood out against the glow and vanished below it.
- **Bare strips with no labels.** Outside battery and sleep it was not clear what they measured.
- **A one-sentence hero description,** and before it a verdict word in front ("Steady."). One sentence read as too short.
- **A separate "reading" card,** and a language model to write it. Apple's on-device model miscompared numbers; the rules replaced it.
- **A dark marker pill for the waking level** in the battery gauge. One dark pill among pale ones read as a fault.
- **Link cards** to secondary pages, and chevrons on rows.
- **A segmented control** over the four night charts, and points out of a maximum on the sleep score.
- **A spinner** on the loading screen, with or without words.
- **System grey lists** for Settings and its pages.
- **An eyebrow** ("Saturday so far") over the summary's headline.
