import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

const _libName = 'native_fuzzy_search';
const _assetName = 'src/backend_ffi.dart';

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final codeConfig = input.config.code;
    final targetOS = codeConfig.targetOS;
    final targetArch = codeConfig.targetArchitecture;
    final iosSdk = targetOS == OS.iOS ? codeConfig.iOS.targetSdk : null;

    final rustTarget = _rustTargetTriple(targetOS, targetArch, iosSdk);
    if (rustTarget == null) {
      return;
    }

    final packageRoot = Directory.fromUri(input.packageRoot);
    final manifestFile = File.fromUri(
      packageRoot.uri.resolve('native/Cargo.toml'),
    );
    final sourceFile = File.fromUri(
      packageRoot.uri.resolve('native/src/lib.rs'),
    );

    if (!manifestFile.existsSync() || !sourceFile.existsSync()) {
      return;
    }

    final cargoExe = await _findExecutable('cargo');
    if (cargoExe == null) {
      return;
    }

    final hostTriple = await _rustcHostTriple();
    final useExplicitTarget = hostTriple == null || hostTriple != rustTarget;

    final cargoTargetDir = Directory.fromUri(
      input.outputDirectoryShared.resolve('cargo-target/'),
    );
    if (!cargoTargetDir.existsSync()) {
      cargoTargetDir.createSync(recursive: true);
    }

    final cargoArgs = <String>[
      'build',
      '--release',
      '--manifest-path',
      manifestFile.path,
      '--target-dir',
      cargoTargetDir.path,
      if (useExplicitTarget) ...['--target', rustTarget],
    ];

    final result = await Process.run(
      cargoExe,
      cargoArgs,
      workingDirectory: packageRoot.path,
    );

    if (result.exitCode != 0) {
      throw ProcessException(
        cargoExe,
        cargoArgs,
        'cargo build failed:\n${result.stdout}\n${result.stderr}',
        result.exitCode,
      );
    }

    final dylibName = targetOS.dylibFileName(_libName);
    final builtLibUri = useExplicitTarget
        ? cargoTargetDir.uri.resolve('$rustTarget/release/$dylibName')
        : cargoTargetDir.uri.resolve('release/$dylibName');
    final builtLib = File.fromUri(builtLibUri);

    if (!builtLib.existsSync()) {
      throw StateError('Expected compiled library not found at $builtLibUri');
    }

    final outputLibUri = input.outputDirectory.resolve(dylibName);
    await builtLib.copy(File.fromUri(outputLibUri).path);

    output.dependencies.addAll([manifestFile.uri, sourceFile.uri]);
    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: outputLibUri,
      ),
    );
  });
}

String? _rustTargetTriple(OS os, Architecture arch, IOSSdk? iosSdk) {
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
    (OS.iOS, Architecture.arm64) when iosSdk == IOSSdk.iPhoneSimulator =>
      'aarch64-apple-ios-sim',
    (OS.iOS, Architecture.arm64) => 'aarch64-apple-ios',
    (OS.iOS, Architecture.x64) => 'x86_64-apple-ios',
    _ => null,
  };
}

Future<String?> _findExecutable(String name) async {
  try {
    final res = await Process.run(name, ['--version']);
    return res.exitCode == 0 ? name : null;
  } on ProcessException {
    return null;
  }
}

Future<String?> _rustcHostTriple() async {
  try {
    final res = await Process.run('rustc', ['-vV']);
    if (res.exitCode != 0) {
      return null;
    }
    final stdout = res.stdout.toString();
    for (final line in stdout.split('\n')) {
      if (line.startsWith('host: ')) {
        return line.substring('host: '.length).trim();
      }
    }
  } on ProcessException {
    return null;
  }
  return null;
}
