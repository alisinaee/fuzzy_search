# Contributing

Thanks for helping.

## Set up

```bash
dart pub get
dart analyze
dart test
dart run example/example.dart
cargo test --manifest-path native/Cargo.toml
```

## Rules for every change

1. **The same result in Rust and Dart.** Change both scorers together. Unicode work stays in Dart.
2. **The build hook never fails a build.**
3. A change of the C interface raises the ABI version in `lib.rs` and `backend_ffi.dart`.
4. **Changelog in the same pull request**, under `## Unreleased`.
5. Every public symbol has a dartdoc comment.

## Release

Set `version:` in `pubspec.yaml` and `native/Cargo.toml`, date the changelog, and push a tag such as `v0.1.0`.
