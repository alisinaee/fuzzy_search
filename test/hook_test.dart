import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:test/test.dart';

import '../hook/build.dart';

/// Runs the hook and returns the library files it added.
Future<List<CodeAsset>> _run({
  String cargo = 'cargo',
  OS? os,
  Architecture? arch,
  LinkModePreference preference = LinkModePreference.dynamic,
}) async {
  late List<CodeAsset> assets;
  await testCodeBuildHook(
    mainMethod: (args) => build(args, (input, output) {
      return buildLibrary(input, output, cargo: cargo);
    }),
    targetOS: os,
    targetArchitecture: arch,
    linkModePreference: preference,
    check: (input, output) {
      assets = output.assets.code;
      // A failed build is tried again when the sources change.
      expect(output.dependencies, contains(input.packageRoot.resolve('native/src/lib.rs')));
    },
  );
  return assets;
}

void main() {
  test('builds a library for this machine', () async {
    final assets = await _run();
    expect(assets.single.file!.pathSegments.last, OS.current.dylibFileName('fuzzy_search'));
    expect(Directory('native/target/release').existsSync(), isFalse);
  });

  test('without cargo it adds nothing and does not fail', () async {
    expect(await _run(cargo: 'no-such-cargo'), isEmpty);
  });

  test('when cargo fails it adds nothing and does not fail', () async {
    // Dart started with cargo's arguments exits with an error, on every OS.
    expect(await _run(cargo: Platform.resolvedExecutable), isEmpty);
  });

  test('when a static library is asked for it adds nothing', () async {
    expect(await _run(preference: LinkModePreference.static), isEmpty);
  });

  test('for a platform without a Rust target it adds nothing', () async {
    expect(await _run(os: OS.windows, arch: Architecture.riscv64), isEmpty);
  });

  test('without code assets, as on web, it does nothing', () async {
    await testBuildHook(
      mainMethod: (args) => build(args, buildLibrary),
      extensions: [],
      check: (input, output) => expect(output.dependencies, isEmpty),
    );
  });

  test('Rust targets for iOS and Android', () {
    String? ios(Architecture arch, IOSSdk sdk) => rustTargetTriple(OS.iOS, arch, sdk);
    expect(ios(Architecture.arm64, IOSSdk.iPhoneOS), 'aarch64-apple-ios');
    expect(ios(Architecture.arm64, IOSSdk.iPhoneSimulator), 'aarch64-apple-ios-sim');
    expect(ios(Architecture.x64, IOSSdk.iPhoneSimulator), 'x86_64-apple-ios');
    expect(ios(Architecture.x64, IOSSdk.iPhoneOS), isNull);
    expect(rustTargetTriple(OS.android, Architecture.arm64, null), 'aarch64-linux-android');
    expect(rustTargetTriple(OS.android, Architecture.arm, null), 'armv7-linux-androideabi');
    expect(rustTargetTriple(OS.android, Architecture.riscv64, null), isNull);
  });

  test('Android links with the NDK for the asked Android version', () {
    expect(
      linkerArguments(
        os: OS.android,
        triple: 'armv7-linux-androideabi',
        androidNdkApi: 24,
        compiler: '/ndk/clang',
      ),
      ['-Clinker=/ndk/clang', '-Clink-arg=--target=armv7a-linux-androideabi24'],
    );
    expect(
      linkerArguments(os: OS.android, triple: 'x', androidNdkApi: 24, compiler: null),
      isEmpty,
    );
  });

  test('cargo never uses the network and never changes the lock file', () {
    final args = cargoArguments(manifest: 'm', targetDir: 't', triple: 'x', linkerArgs: ['-a']);
    expect(args, containsAll(['--offline', '--locked', '--target-dir']));
    expect(args.sublist(args.indexOf('--')), ['--', '-a']);
  });
}
