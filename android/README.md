# Raincity for Android

Kotlin + Jetpack Compose, minSdk 26. SPEC.md at the repo root is the contract.

- Build: `JAVA_HOME=/opt/homebrew/opt/openjdk@21 ANDROID_HOME=/opt/homebrew/share/android-commandlinetools ./gradlew testDebugUnitTest assembleDebug`
- Installable release (R8, debug key): `./gradlew -PdebugSign assembleRelease` → `app/build/outputs/apk/release/app-arm64-v8a-release.apk` (per-ABI APKs plus a universal one).
- Other backend: `-Papi=https://host` (default https://raincitytransit.com).
- No Play Services: location comes from `LocationManager`, maps from MapLibre Native with OpenFreeMap styles.
- Font: Atkinson Hyperlegible Next (`res/font`, OFL license shipped as `assets/font-license-OFL.txt`).
- Code: `Api.kt` (HTTP + JSON + text rules), `Model.kt` (state, location, refresh), `Ui.kt` (screens, one pane < 600 dp, two panes from 600 dp), `Map.kt` (stops map), `Theme.kt` (SPEC tokens).
- Window widths (checked on API 34 emulators): Pixel 8 411 dp portrait (one pane), 864 × 359 dp landscape (two panes, no wordmark under 480 dp tall); Pixel Fold 411 dp folded, 841 dp unfolded, 701 dp unfolded portrait; Pixel Tablet 1280 dp landscape, 800 dp portrait (both two panes); Nexus 7 600 dp portrait (two panes, 220 dp map), 960 dp landscape. A tablet that drops to one pane in portrait usually has a larger Display size (`adb shell wm density`): at 440 dpi the Pixel Tablet is 582 dp wide in portrait, which is compact on purpose; `adb shell wm density reset` restores it.
- Play screenshots (`fastlane/metadata/android/en-US/images`): phone `wm size 1080x2160` on a Pixel 8 AVD; 7" Nexus 7 2013 landscape with `wm density 340`, 10" Pixel Tablet landscape with `wm density 440` (below 600 dp smallest width, so there is a gesture pill instead of the taskbar). Status bar via demo mode at 9:41.
