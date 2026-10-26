# UI tests and screenshots

UI tests live in `App/ReaderUITests` (target `ReaderUITests`, part of the `Reader` scheme, so CI runs them too).

## Run

```
scripts/ui-screenshots.sh <UDID> <outdir> [-only-testing:ReaderUITests/SmokeTests]
```

It regenerates the project, runs the UI tests, and exports every screenshot attachment to `<outdir>/<name>.png`.
Use your own simulator when other agents share the Mac (`xcrun simctl create my-sim <device type> <runtime>`).
`simctl` and `xcodebuild test` need to run outside the Bash sandbox. Results go to `build/ui-tests.xcresult`.

## Test data

The app (DEBUG only, `App/Reader/UITestSeed.swift`) reads launch arguments:
`-UITestReset` gives an empty library; `-UITestSeedLibrary` gives three generated comics
(RTL manga with 8 pages, tall-page webtoon, long title). In a test, call `launch(.empty)` or `launch(.seeded)`.

## Add a screenshot

Subclass `ReaderUITestCase` and call `snap("14-my-screen")` where you want the capture. The name becomes the PNG filename,
so use a numeric prefix to keep ordering stable. Add `accessibilityIdentifier`s to views only when label queries are not stable.
Run with `-only-testing:ReaderUITests/YourTests` for a quick before/after.
