import 'dart:convert';

import 'package:amalfi_pos_desktop/services/session_store.dart';
import 'package:amalfi_pos_desktop/services/windows_credential_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Credential blob size', () {
    test('accepts exactly 2560 encoded bytes', () {
      final value = 'a' * windowsCredentialBlobLimitBytes;

      expect(utf8.encode(value), hasLength(2560));
      expect(() => validateCredentialBlobSize(value), returnsNormally);
    });

    test('rejects 2561 encoded bytes with a typed, safe error', () {
      final value = 'a' * (windowsCredentialBlobLimitBytes + 1);

      expect(
        () => validateCredentialBlobSize(value),
        throwsA(
          isA<SessionStorageException>()
              .having(
                (error) => error.kind,
                'kind',
                SessionStorageErrorKind.tooLarge,
              )
              .having(
                (error) => error.toString(),
                'toString',
                isNot(contains(value)),
              ),
        ),
      );
    });

    test('measures encoded bytes, not characters', () {
      // U+00E1 ('á') encodes as two UTF-8 bytes, so 1281 characters exceed the
      // 2560-byte blob limit even though the string has fewer characters.
      final value = 'á' * 1281;

      expect(value.length, lessThan(windowsCredentialBlobLimitBytes));
      expect(
        utf8.encode(value).length,
        greaterThan(windowsCredentialBlobLimitBytes),
      );
      expect(
        () => validateCredentialBlobSize(value),
        throwsA(
          isA<SessionStorageException>().having(
            (error) => error.kind,
            'kind',
            SessionStorageErrorKind.tooLarge,
          ),
        ),
      );
    });

    test('accepts a multi-byte value that fits exactly', () {
      final value = 'á' * 1280;

      expect(utf8.encode(value), hasLength(2560));
      expect(() => validateCredentialBlobSize(value), returnsNormally);
    });

    test('accepts an empty value', () {
      expect(() => validateCredentialBlobSize(''), returnsNormally);
    });
  });
}
