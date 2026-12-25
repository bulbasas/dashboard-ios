# Dashboard iOS

A native iPhone client for a self-hosted personal dashboard: tasks, diary, health metrics and time tracking, with offline work and sync.

iOS 26, SwiftUI. The server address and the password are entered in the app; nothing about a particular server is stored in this repository.

Status: first build. Sign-in with the server address and the password, four tabs (today, tasks, diary, health) that read the server and keep the last answers for work without a connection, adding and completing tasks, adding diary entries. Projects and a board by status: `docs/PROJECTS-APP.md`.

## Layout

- `App/` – the SwiftUI app.
- `DashKit/` – logic that needs no iPhone, tested on Linux with `swift test`.
- `project.yml` – XcodeGen spec; the Xcode project is generated.
- `fastlane/`, `.github/workflows/` – checks on every push, TestFlight by hand from `main`.

## Rules for this repository

It is public. Before every push run `bash scripts/public-check.sh`.

- No server addresses, names, e-mail addresses, local paths, keys or certificates.
- Test data, previews and screenshots are invented.
- Signing secrets live only in the GitHub environment `testflight`.
