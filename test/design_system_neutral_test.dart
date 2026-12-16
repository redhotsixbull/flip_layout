// Guards the claim that flip_layout is design-system neutral: nothing under
// `lib/` may import Material or Cupertino — neither the in-framework libraries
// (`package:flutter/material.dart`, deprecated in Flutter 3.50) nor their
// standalone successors (`package:material_ui`, `package:cupertino_ui`).
//
// This is a guard rather than a convention because it already slipped once:
// the shared-element flight wrapped its copy in a framework `Material`, which
// tied the library to one design system, cost it pub.dev analysis points the
// moment that library was deprecated, and — because `material_ui`'s `Material`
// is a different class — was the wrong `Material` for any app that had already
// migrated.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lib/ imports no design-system library', () {
    // `flutter/src/material/…` too: a deep import reaches the same library and
    // would otherwise walk straight past this check.
    final banned = RegExp(
      r'''^\s*(?:import|export)\s+['"]package:(?:flutter/(?:material|cupertino)\.dart|flutter/src/(?:material|cupertino)/|material_ui/|cupertino_ui/)''',
      multiLine: true,
    );

    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(sources, isNotEmpty, reason: 'run from the package root');

    final offenders = <String>[
      for (final file in sources)
        for (final match in banned.allMatches(file.readAsStringSync()))
          '${file.path}: ${match.group(0)!.trim()}',
    ];

    expect(
      offenders,
      isEmpty,
      reason: 'lib/ must stay on package:flutter/widgets.dart and below.\n'
          'Offending imports:\n${offenders.join('\n')}',
    );
  });

  test('pubspec.yaml does not make a design system a runtime dependency', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    // `\r?\n`: the check must not fail on a CRLF checkout.
    final runtime =
        RegExp(r'^dependencies:\r?\n((?:[ \t]+.*\r?\n|\r?\n)*)', multiLine: true)
            .firstMatch(pubspec)
            ?.group(1);
    expect(runtime, isNotNull, reason: 'pubspec.yaml has a dependencies block');
    expect(
      runtime,
      isNot(anyOf(contains('material_ui'), contains('cupertino_ui'))),
      reason: 'material_ui / cupertino_ui belong in dev_dependencies only — '
          'as a runtime dependency they would raise every consumer\'s minimum '
          'Flutter version and pull a design system into headless apps.',
    );
  });
}
