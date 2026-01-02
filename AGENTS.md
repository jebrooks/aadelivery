# Repository Guidelines

## Project Structure & Module Organization
- `aadelivery/` holds the app source: view controllers (`*ViewController.swift`), models like `CustomerItem.swift`, and app entry points (`AppDelegate.swift`, `SceneDelegate.swift`).
- UI resources live in `aadelivery/Base.lproj/` (storyboards) and `aadelivery/Assets.xcassets/` (icons/colors).
- The Xcode project is `aadelivery.xcodeproj/`.
- No dedicated test target is present yet.

## Build, Test, and Development Commands
- Open the project: `open aadelivery.xcodeproj` (recommended for running on device/simulator).
- Build from CLI: `xcodebuild -scheme aadelivery -destination 'platform=iOS Simulator,name=iPhone 15' build`.
- Run from CLI (if needed): `xcodebuild -scheme aadelivery -destination 'platform=iOS Simulator,name=iPhone 15' test` (will currently skip due to no tests).
- Use Xcode 26.2 for this repository to align with current Swift language features.
- Xcode 26.2 UI: select a run destination via `Product` → `Destination`, then run with `Product` → `Run`.
- All Xcode UI guidance in this repo should reference Xcode 26.2 menus and layouts.

## Coding Style & Naming Conventions
- Swift files use 2-space indentation and `final class` where appropriate.
- Type names are `UpperCamelCase`; methods/vars are `lowerCamelCase`.
- Prefer UIKit patterns consistent with existing controllers (e.g., `viewDidLoad`, `tableView(_:cellForRowAt:)`).
- No formatter or linter is configured; keep changes consistent with nearby files.

## Testing Guidelines
- No test framework or coverage rules are defined yet.
- If adding tests, use XCTest with a new `aadeliveryTests/` target and name files `*Tests.swift`.

## Commit & Pull Request Guidelines
- Git history only contains `Initial Commit`; no established commit message convention yet.
- Keep commits focused and describe the change clearly; adopt a consistent pattern once multiple contributors are active.
- PRs should include a short summary, testing notes (or “not tested”), and UI screenshots if behavior changes.

## Configuration & Secrets
- A Google Navigation API key is currently hardcoded in `aadelivery/AppDelegate.swift`.
- If you change credentials or endpoints, document the new setup steps in this file.
