# Raincity for iOS and iPadOS

SwiftUI, iOS 17+, no dependencies. The product spec is `../SPEC.md`.

- Build: `xcodebuild -project ios/Raincity.xcodeproj -scheme Raincity -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build`
- Edit `project.yml`, then run `xcodegen` in `ios/` (the generated project is checked in).
- Tests: `xcodebuild … test -only-testing:RaincityTests` (formatting, clock offset, decoding).
- iPhone Duo fold check: `SIM=<Duo udid> DUO=<duo-fold-control checkout> ios/fold-test.sh` folds and unfolds the simulator while `RaincityUITests/Fold` runs (open stop, search text, map position, Nearby scroll).
- Screenshots: `SIM=<udid> ios/sim.sh <name> [-stop <id>] [-search <q>]`. See the script header for LOC, THEME, ORIENT, FRESH and the Debug-only `-api` and `-frameWidth` launch args.
- Icon: `ios/tools/icon.sh` renders `icon.svg` and `mark.svg` into the asset catalog.
- Font: Atkinson Hyperlegible Next (variable), SIL Open Font License, `Raincity/Fonts/OFL.txt`.
