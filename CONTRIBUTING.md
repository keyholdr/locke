# Contributing to Locke

Start with [the build instructions](README.md) and [the product brief](PRODUCT.md).
A useful first contribution is a small, reproducible improvement to a real project workflow.

1. Fork the repository. Create a branch from `main` for one change.
2. Keep conversation behavior in LockeCore. Put process and model integration in LockeRuntime or Runtime. Keep SwiftUI independent of provider details.
3. Add a test for the behavior you change. Run `make test` and `make app`. Run `node --test Runtime/gateway.test.mjs` after a runtime change. Test model changes with `make smoke` as described in [the verification guide](docs/development.md). See [the catalog checklist](docs/third-party.md#updating-the-catalog) for changes to model files or recommendations.
4. Check that a second project remains isolated. Test stopping an active request, closing the window and quitting. For UI work, check light and dark mode, keyboard access and the smallest window size.
5. Open a focused pull request. Include the motivation, what you tested and any remaining risks. Redact credentials, usernames, file paths and private conversations from logs and screenshots.

Use fictional project data. Never commit weights, provider sessions, signed builds, downloaded engines, personal databases or secrets. Keep dependency pins and checksums in sync. Explain any new runtime permission and how a user can revoke it.

Report security issues [privately](SECURITY.md). For other bugs, include the app revision, macOS version, chip, memory, model and steps to reproduce. Check screenshots for identifying details. A short description of the behavior is usually enough. Keep benchmark archives, real chats and logs with file paths off public issues.

Contributions are accepted under the [MIT license](LICENSE). Include attribution for any third-party material you add.
