// Builds the Rust library. Rust is optional: whatever goes wrong here, the app must still build,
// and the package then uses its Dart code. So this hook prints a warning instead of failing.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

const _libName = 'fuzzy_search';
const _assetName = 'src/backend_ffi.dart';
const _sources = ['native/Cargo.toml', 'native/Cargo.lock', 'native/src/lib.rs'];

/// How long cargo may take before the Dart code is used instead.
const _timeout = Duration(minutes: 5);

Future<void> main(List<String> args) async {
  await build(args, buildLibrary);
}

/// Builds the Rust library and adds it to [output], or warns and adds nothing.
Future<void> buildLibrary(
  BuildInput input,
  BuildOutputBuilder output, {
  String cargo = 'cargo',
}) async {
  if (!input.config.buildCodeAssets) {
    return;
  }
  // Listed first, so that a change in the sources runs the hook again even after a failure.
  output.dependencies.addAll([for (final path in _sources) input.packageRoot.resolve(path)]);
  try {
    await _build(input, output, cargo);
  } on Object catch (error) {
    // Nothing here may throw.
    stderr.writeln(
      'WARNING: fuzzy_search did not build its Rust library. '
      'Your app still works: the package uses its Dart code, which gives the same results.\n'
      '$error',
    );
  }
}

Future<void> _build(BuildInput input, BuildOutputBuilder output, String cargo) async {
  final code = input.config.code;
  final os = code.targetOS;
  final arch = code.targetArchitecture;
  if (code.linkModePreference == LinkModePreference.static) {
    throw const BuildSkipped('A static library was asked for, which is not supported.');
  }
  final triple = rustTargetTriple(os, arch, os == OS.iOS ? code.iOS.targetSdk : null);
  if (triple == null) {
    throw BuildSkipped('There is no Rust target for $os $arch.');
  }

  // The package folder may be read-only (the pub cache), so everything goes to the output folder.
  final targetDir = input.outputDirectoryShared.resolve('cargo-target/');
  final args = cargoArguments(
    manifest: File.fromUri(input.packageRoot.resolve('native/Cargo.toml')).path,
    targetDir: Directory.fromUri(targetDir).path,
    triple: triple,
    linkerArgs: linkerArguments(
      os: os,
      triple: triple,
      androidNdkApi: os == OS.android ? code.android.targetNdkApi : null,
      compiler: os == OS.android ? code.cCompiler?.compiler.toFilePath() : null,
    ),
  );
  // The replacement does not exist in code_assets 1, which is still allowed.
  // ignore_for_file: deprecated_member_use
  final environment = {
    if (os == OS.macOS) 'MACOSX_DEPLOYMENT_TARGET': '${code.macOS.targetVersion}',
    if (os == OS.iOS) 'IPHONEOS_DEPLOYMENT_TARGET': '${code.iOS.targetVersion}.0',
  };
  await _run(cargo, args, input.packageRoot.toFilePath(), environment);

  final fileName = os.dylibFileName(_libName);
  final built = File.fromUri(targetDir.resolve('$triple/release/$fileName'));
  final library = input.outputDirectory.resolve(fileName);
  await built.copy(library.toFilePath());
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: _assetName,
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
}

Future<void> _run(
  String cargo,
  List<String> args,
  String workingDirectory,
  Map<String, String> environment,
) async {
  final Process process;
  try {
    process = await Process.start(
      cargo,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
    );
  } on ProcessException catch (error) {
    throw BuildSkipped(
      'Cargo was not found. Install Rust from https://rustup.rs to use it.\n${error.message}',
    );
  }
  // Both streams are read while cargo runs, so that it never waits for a full pipe.
  const decoder = Utf8Decoder(allowMalformed: true);
  final log = StringBuffer();
  final done = Future.wait([
    process.stdout.transform(decoder).forEach(log.write),
    process.stderr.transform(decoder).forEach(log.write),
  ]);
  final exitCode = await process.exitCode.timeout(
    _timeout,
    onTimeout: () {
      process.kill();
      throw BuildSkipped('Cargo took more than ${_timeout.inMinutes} minutes.');
    },
  );
  await done;
  if (exitCode != 0) {
    throw BuildSkipped(
      'cargo failed with exit code $exitCode. A missing Rust target is added with '
      '"rustup target add <target>".\n$log',
    );
  }
}

/// Why no library was built.
final class BuildSkipped implements Exception {
  /// Creates a [BuildSkipped] with its [reason].
  const BuildSkipped(this.reason);

  /// What the user reads in the log.
  final String reason;

  @override
  String toString() => reason;
}

/// The arguments for cargo. It never uses the network and never changes `Cargo.lock`.
List<String> cargoArguments({
  required String manifest,
  required String targetDir,
  required String triple,
  required List<String> linkerArgs,
}) => [
  'rustc',
  '--release',
  '--lib',
  '--locked',
  '--offline',
  '--manifest-path',
  manifest,
  '--target-dir',
  targetDir,
  // Always given, so that a default target in the user's cargo settings does not apply.
  '--target',
  triple,
  '--',
  ...linkerArgs,
];

/// Extra arguments for rustc, so that the library links and can be bundled.
List<String> linkerArguments({
  required OS os,
  required String triple,
  required int? androidNdkApi,
  required String? compiler,
}) {
  // Flutter and Dart rewrite the library path inside Apple libraries, which needs room.
  if (os == OS.macOS || os == OS.iOS) {
    return ['-Clink-arg=-Wl,-headerpad_max_install_names'];
  }
  // Android needs the linker of the NDK, told which Android version to link for.
  if (os == OS.android && compiler != null && androidNdkApi != null) {
    final clangTarget = triple.replaceFirst('armv7-', 'armv7a-');
    return ['-Clinker=$compiler', '-Clink-arg=--target=$clangTarget$androidNdkApi'];
  }
  return const [];
}

/// The Rust target for a Dart target, or null when there is none.
String? rustTargetTriple(OS os, Architecture arch, IOSSdk? iosSdk) {
  final simulator = iosSdk == IOSSdk.iPhoneSimulator;
  return switch ((os, arch)) {
    (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
    (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
    (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
    (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
    (OS.linux, Architecture.arm) => 'armv7-unknown-linux-gnueabihf',
    (OS.linux, Architecture.riscv64) => 'riscv64gc-unknown-linux-gnu',
    (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
    (OS.windows, Architecture.arm64) => 'aarch64-pc-windows-msvc',
    (OS.windows, Architecture.ia32) => 'i686-pc-windows-msvc',
    (OS.android, Architecture.arm64) => 'aarch64-linux-android',
    (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
    (OS.android, Architecture.x64) => 'x86_64-linux-android',
    (OS.android, Architecture.ia32) => 'i686-linux-android',
    (OS.iOS, Architecture.arm64) => simulator ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios',
    (OS.iOS, Architecture.x64) when simulator => 'x86_64-apple-ios',
    _ => null,
  };
}
