# Raincity for Android

Kotlin + Jetpack Compose, minSdk 26. SPEC.md at the repo root is the contract.

- Build: `JAVA_HOME=/opt/homebrew/opt/openjdk@21 ANDROID_HOME=/opt/homebrew/share/android-commandlinetools ./gradlew testDebugUnitTest assembleDebug`
- Installable release (R8, debug key): `./gradlew -PdebugSign assembleRelease` → `app/build/outputs/apk/release/app-arm64-v8a-release.apk` (per-ABI APKs plus a universal one).
- Other backend: `-Papi=https://host` (default https://raincitytransit.com).
- No Play Services: location comes from `LocationManager`, maps from MapLibre Native with OpenFreeMap styles.
- Font: Atkinson Hyperlegible Next (`res/font`, OFL license shipped as `assets/font-license-OFL.txt`).
- Code: `Api.kt` (HTTP + JSON + text rules), `Model.kt` (state, location, refresh), `Ui.kt` (screens, one pane < 600 dp, two panes from 600 dp), `Map.kt` (stops map), `Theme.kt` (SPEC tokens).
