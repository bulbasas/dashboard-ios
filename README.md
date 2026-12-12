# Dashboard iOS

A native iPhone client for a self-hosted personal dashboard: tasks, diary, health metrics and time tracking, with offline work and sync.

iOS 26, SwiftUI. The server address and the device token are entered in the app; nothing about a particular server is stored in this repository.

Status: project skeleton. No app code yet.

## Rules for this repository

It is public. Before every push run `bash scripts/public-check.sh`.

- No server addresses, names, e-mail addresses, local paths, keys or certificates.
- Test data, previews and screenshots are invented.
- Signing secrets live only in the GitHub environment `testflight`.
