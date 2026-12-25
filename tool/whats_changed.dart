import 'dart:io';

import 'package:jxu_campus_hub/features/welcome/whats_changed.dart';

void main() {
  final version = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(File('pubspec.yaml').readAsStringSync())?.group(1);
  if (version != '$whatsChangedVersion+$whatsChangedBuild' ||
      whatsChangedBuild <= 4 ||
      whatsChanged.isEmpty ||
      whatsChanged.length > 5 ||
      whatsChanged.toSet().length != whatsChanged.length ||
      whatsChanged.any(
        (item) =>
            item.trim().isEmpty ||
            item.contains('\n') ||
            item.runes.length > 48,
      )) {
    stderr.writeln(
      'Check lib/features/welcome/whats_changed.dart for $version: '
      'match the version and build, and supply 1–5 distinct short lines.',
    );
    exitCode = 1;
    return;
  }
  stdout.writeln("## What's Changed · v$whatsChangedVersion\n");
  for (final item in whatsChanged) {
    stdout.writeln('- $item');
  }
}
