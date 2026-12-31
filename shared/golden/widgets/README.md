# The widgets' rules

`widgets.json` holds the Home screen widgets on Android and on iPhone, iPad and
Mac to the same answers for the same reading data.

| Section | What it holds |
|---|---|
| `churchYear` | Every day of 2024, 2026 and 2027: its season, the countdown, the line under it, the colour, and Advent's candles |
| `logs` | A log of days read, and what the reading tracker says of it: the run, the longest, the week's dots, the season's grid |
| `plans` | A plan on a day: which day, what to read, whether it is done, what comes next |
| `marks` | What *Mark today read* writes, or `null` where it must write nothing (by the date, drawn yesterday; or drawn before the plan was begun again) |
| `words` | The day's verse, catechism question, devotional and quotation |
| `times` | When the widgets change by themselves: midnight, 5 AM and 5 PM, across clock changes too |
| `links` | Where each tap opens the app |
| `reminders` | What a day's reading-plan reminder says, which plans it names and what it opens, or `null` where nothing is left to read, and whether one already shown stays |

`books` (the King James Version's chapters) and `churchYears` are what the
cases are worked out from. In each case everything but `expect` is the input.

## Who checks it

- **Android** draws its widgets in Kotlin, without Dart running, so its rules
  are Kotlin: `android/app/src/test/.../widgets/WidgetGoldenTest.kt` checks
  every section, and is what writes the file.
- **Apple**: `apple/CouncilCore/Tests/CouncilSharedTests/WidgetGoldenTests.swift`
  checks every section but `reminders`. The Apple app's reminders are in
  `CouncilCore`, where `ReadingReminderTests.swift` checks them; its widgets
  don't touch them.
- **Dart** has only what the app does as well as its widgets (the plan's day,
  marking it, the day's words, reading a link, a day's reminder):
  `test/widgets_golden_test.dart` checks those.

## Changing it

Never edit an `expect` by hand. To add a case, write its input; then, or after
an intended change to a rule, regenerate from the Android side and make the
others match:

```bash
flutter build apk --debug      # once, for the Gradle wrapper
cd android && ./gradlew :app:testDebugUnitTest --tests '*WidgetGoldenTest*' -PupdateGoldens
```
