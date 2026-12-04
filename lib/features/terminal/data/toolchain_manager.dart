import 'dart:io';

import 'package:flutter/foundation.dart';

/// Execution target class for a Terminal session.
enum ExecutionTargetPlatform {
  windowsLocal,
  linuxLocal,
  macosLocal,
  androidLocal,
  wsl,
  remote,
  unknown,
}

/// Snapshot of the active Terminal session that owns a Developer Hub action.
class TerminalExecutionTarget {
  const TerminalExecutionTarget({
    required this.sessionId,
    required this.generation,
    required this.platform,
    required this.label,
    required this.cwd,
    required this.isAlive,
  });

  final int? sessionId;
  final int? generation;
  final ExecutionTargetPlatform platform;
  final String label;
  final String cwd;
  final bool isAlive;

  bool get supportsLocalManagedInstall =>
      platform == ExecutionTargetPlatform.windowsLocal ||
      platform == ExecutionTargetPlatform.linuxLocal ||
      platform == ExecutionTargetPlatform.macosLocal;

  bool get supportsNativeGitClone =>
      platform != ExecutionTargetPlatform.androidLocal &&
      platform != ExecutionTargetPlatform.unknown &&
      isAlive;

  bool get supportsLocalAiCli =>
      platform != ExecutionTargetPlatform.androidLocal &&
      platform != ExecutionTargetPlatform.unknown &&
      isAlive;

  static ExecutionTargetPlatform classify({
    required String targetType,
    required String shellId,
    String? hostOsOverride,
  }) {
    final normalizedTarget = targetType.trim().toLowerCase();
    final normalizedShell = shellId.trim().toLowerCase();
    if (normalizedTarget == 'ssh' ||
        normalizedShell == 'ssh' ||
        normalizedShell == 'workstation') {
      return ExecutionTargetPlatform.remote;
    }
    if (normalizedTarget == 'wsl' || normalizedShell.startsWith('wsl')) {
      return ExecutionTargetPlatform.wsl;
    }
    final os = (hostOsOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem))
        .toLowerCase();
    switch (os) {
      case 'android':
      case 'ios':
        return ExecutionTargetPlatform.androidLocal;
      case 'windows':
        return ExecutionTargetPlatform.windowsLocal;
      case 'linux':
        return ExecutionTargetPlatform.linuxLocal;
      case 'macos':
        return ExecutionTargetPlatform.macosLocal;
      default:
        return ExecutionTargetPlatform.unknown;
    }
  }
}

/// Status of a language/package toolchain probed on a specific target.
class ToolchainStatus {
  final String id;
  final String name;
  final String executable;
  final bool installed;
  final String version;
  final String? installCommand;
  final String? updateCommand;
  final String? unavailableReason;

  const ToolchainStatus({
    required this.id,
    required this.name,
    required this.executable,
    required this.installed,
    this.version = '',
    this.installCommand,
    this.updateCommand,
    this.unavailableReason,
  });
}

/// Cross-platform package manager, Git repo cloner, & developer toolchain
/// helper (`MakawPkg` / `ToolchainManager`).
class ToolchainManager {
  ToolchainManager._();

  static const androidUnavailableNote =
      'Desktop package managers (apt, brew, winget) cannot run natively on Android. Connect an SSH host or Workstation Companion session to install toolchains remotely.';

  static const remoteUnavailableNote =
      'Managed installs on remote/WSL targets require the T1 job runner. Run your target distro package manager directly in this terminal session.';

  static const List<({
    String id,
    String name,
    String exe,
    List<String> versionArgs,
    String winInstall,
    String? linuxInstall,
    String? macosInstall,
    String? updateCmd,
  })> _registry = [
    (
      id: 'git',
      name: 'Git',
      exe: 'git',
      versionArgs: ['--version'],
      winInstall: 'winget install --id Git.Git -e',
      linuxInstall: 'sudo apt install -y git',
      macosInstall: 'brew install git',
      updateCmd: null,
    ),
    (
      id: 'flutter',
      name: 'Flutter SDK',
      exe: 'flutter',
      versionArgs: ['--version'],
      winInstall: 'winget install --id Google.Flutter -e',
      linuxInstall: null,
      macosInstall: 'brew install --cask flutter',
      updateCmd: 'flutter upgrade',
    ),
    (
      id: 'dart',
      name: 'Dart SDK',
      exe: 'dart',
      versionArgs: ['--version'],
      winInstall: 'winget install --id Google.DartSDK -e',
      linuxInstall: null,
      macosInstall: 'brew install dart-sdk',
      updateCmd: null,
    ),
    (
      id: 'node',
      name: 'Node.js & npm',
      exe: 'node',
      versionArgs: ['-v'],
      winInstall: 'winget install OpenJS.NodeJS.LTS',
      linuxInstall: 'sudo apt install -y nodejs npm',
      macosInstall: 'brew install node',
      updateCmd: null,
    ),
    (
      id: 'python',
      name: 'Python / pip',
      exe: 'python',
      versionArgs: ['--version'],
      winInstall: 'winget install Python.Python.3.12',
      linuxInstall: 'sudo apt install -y python3 python3-pip',
      macosInstall: 'brew install python',
      updateCmd: null,
    ),
    (
      id: 'cargo',
      name: 'Rust / Cargo',
      exe: 'cargo',
      versionArgs: ['--version'],
      winInstall: 'winget install Rustlang.Rustup',
      linuxInstall: null,
      macosInstall: 'brew install rustup',
      updateCmd: 'rustup update',
    ),
    (
      id: 'go',
      name: 'Go Toolchain',
      exe: 'go',
      versionArgs: ['version'],
      winInstall: 'winget install GoLang.Go',
      linuxInstall: 'sudo apt install -y golang',
      macosInstall: 'brew install go',
      updateCmd: null,
    ),
    (
      id: 'docker',
      name: 'Docker CLI',
      exe: 'docker',
      versionArgs: ['--version'],
      winInstall: 'winget install Docker.DockerDesktop',
      linuxInstall: null,
      macosInstall: 'brew install --cask docker',
      updateCmd: null,
    ),
  ];

  static String? _installCommandFor(
    ({
      String id,
      String name,
      String exe,
      List<String> versionArgs,
      String winInstall,
      String? linuxInstall,
      String? macosInstall,
      String? updateCmd,
    })
    spec,
    ExecutionTargetPlatform platform,
  ) {
    switch (platform) {
      case ExecutionTargetPlatform.windowsLocal:
        return spec.winInstall;
      case ExecutionTargetPlatform.linuxLocal:
        return spec.linuxInstall;
      case ExecutionTargetPlatform.macosLocal:
        return spec.macosInstall;
      case ExecutionTargetPlatform.androidLocal:
      case ExecutionTargetPlatform.wsl:
      case ExecutionTargetPlatform.remote:
      case ExecutionTargetPlatform.unknown:
        return null;
    }
  }

  static Future<List<ToolchainStatus>> probeAll({
    ExecutionTargetPlatform? targetPlatform,
  }) async {
    final results = <ToolchainStatus>[];
    if (kIsWeb) return results;

    final platform =
        targetPlatform ??
        TerminalExecutionTarget.classify(targetType: 'local', shellId: '');

    // Never run local desktop Process.run probes for Android local, WSL, or remote tabs.
    if (platform == ExecutionTargetPlatform.androidLocal) {
      return [
        for (final spec in _registry)
          ToolchainStatus(
            id: spec.id,
            name: spec.name,
            executable: spec.exe,
            installed: false,
            unavailableReason: androidUnavailableNote,
          ),
      ];
    }
    if (platform == ExecutionTargetPlatform.remote ||
        platform == ExecutionTargetPlatform.wsl ||
        platform == ExecutionTargetPlatform.unknown) {
      return [
        for (final spec in _registry)
          ToolchainStatus(
            id: spec.id,
            name: spec.name,
            executable: spec.exe,
            installed: false,
            unavailableReason: remoteUnavailableNote,
          ),
      ];
    }

    for (final spec in _registry) {
      var installed = false;
      var version = '';
      try {
        final exeName =
            (platform == ExecutionTargetPlatform.linuxLocal ||
                    platform == ExecutionTargetPlatform.macosLocal) &&
                spec.exe == 'python'
            ? 'python3'
            : spec.exe;
        final res = await Process.run(
          exeName,
          spec.versionArgs,
        ).timeout(const Duration(seconds: 2));
        if (res.exitCode == 0) {
          installed = true;
          final raw = ((res.stdout as String).trim().isNotEmpty
                  ? res.stdout as String
                  : res.stderr as String)
              .trim();
          version = raw.split(RegExp(r'\r?\n')).first.trim();
        }
      } catch (_) {}

      final installCmd = _installCommandFor(spec, platform);
      results.add(
        ToolchainStatus(
          id: spec.id,
          name: spec.name,
          executable: spec.exe,
          installed: installed,
          version: version,
          installCommand: installCmd,
          updateCommand: spec.updateCmd,
          unavailableReason: installCmd == null
              ? 'Use the official vendor installer for ${spec.name} on this platform.'
              : null,
        ),
      );
    }
    return results;
  }

  /// Normalizes repo shorthand (`owner/repo`) or HTTPS/SSH Git URLs into a
  /// clean cloneable URL and repository folder name.
  static ({String url, String folderName})? normalizeGitCloneTarget(
    String raw, {
    String defaultProvider = 'github.com',
  }) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    if (RegExp(r'^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$').hasMatch(s)) {
      s = 'https://$defaultProvider/$s.git';
    }
    if (!(s.startsWith('http://') ||
        s.startsWith('https://') ||
        s.startsWith('git@') ||
        s.startsWith('ssh://'))) {
      return null;
    }
    var last = s.split('/').last.split(':').last;
    if (last.endsWith('.git')) last = last.substring(0, last.length - 4);
    if (last.isEmpty) return null;
    return (url: s, folderName: last);
  }
}
