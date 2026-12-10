import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/http/m_client.dart';

/// rhttp used to accept any certificate unless an extension asked otherwise
/// (#63). It now verifies by default; an extension can still opt out.
void main() {
  test('rhttp verifies certificates by default', () {
    expect(
      MClient.defaultSettings(null).tlsSettings!.verifyCertificates,
      isTrue,
    );
    expect(MClient.defaultSettings({}).tlsSettings!.verifyCertificates, isTrue);
  });

  test('an extension can still turn verification off', () {
    final settings = MClient.defaultSettings({'verifyCertificates': false});
    expect(settings.tlsSettings!.verifyCertificates, isFalse);
  });

  test('nothing in lib/ hardcodes verifyCertificates: false', () {
    final offenders = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.contains('${Platform.pathSeparator}rhttp'))
        .where(
          (f) => f.readAsStringSync().contains('verifyCertificates: false'),
        )
        .map((f) => f.path)
        .toList();
    expect(offenders, isEmpty);
  });
}
