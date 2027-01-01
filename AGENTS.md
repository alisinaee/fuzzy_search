# Notes for AI agents working on this repo

- Read `doc/how-it-works.md` first.
- Never let `hook/build.dart` fail a build, and never let Rust and Dart results differ.
- Check work with `dart format`, `dart analyze`, `dart test` and `cargo test --manifest-path native/Cargo.toml`.
- Add a line under `## Unreleased` in `CHANGELOG.md`.
