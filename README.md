# Raincity Transit

Open it and see when the next bus, SkyTrain, SeaBus or West Coast Express leaves from the stops around you in Metro Vancouver. Live at https://raincitytransit.com.

- `server/`: Rust backend. Loads TransLink's static GTFS into memory (refreshed when the feed's Last-Modified changes, checked every 3 h) and polls GTFS-realtime trip updates while people are using the app, spread over TransLink's 1,000 requests/day quota. Serves the API and `web/`. Tests: `cargo test`.
- `web/`: the web app, plain HTML/CSS/JS with no build step.
- `ios/`, `android/`: native apps. The Android app is on [Google Play](https://play.google.com/store/apps/details?id=com.borodutch.raincity), with APKs on the [releases page](https://git.borodutch.com/backmeupplz/raincity/releases) too, and the iOS app is on the [App Store](https://apps.apple.com/app/id6848893265).
- `SPEC.md`: the API, screens and design all clients follow.

Run locally: `cd server && TRANSLINK_API_KEY=... cargo run --release` (the key is optional; without it you get scheduled times only), then open http://localhost:8080. Add `?at=49.2827,-123.1207` to pin a location.

Deploys: Tugport service `raincity.app` on hetzner-main rebuilds from `Dockerfile` on every push to `main` that touches `server/`, `web/` or the Dockerfile.

Route and arrival data used in this product or service is provided by permission of TransLink. Raincity Transit is independent and not affiliated with TransLink.

## License

Open source under the [MIT License](LICENSE). The source lives at https://git.borodutch.com/backmeupplz/raincity, mirrored to https://github.com/backmeupplz/raincity. Transit data stays under TransLink's open data terms, and the bundled Atkinson Hyperlegible Next font under the SIL Open Font License.
