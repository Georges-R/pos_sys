import 'package:flutter_test/flutter_test.dart';
import 'package:pos/core/helpers/scan_detector.dart';

/// Feeds [code] into [detector] one character every [gap], the way a
/// keyboard-mode scanner (or a person) fills the field.
void typeInto(ScanDetector detector, String code, Duration gap) {
  var at = DateTime(2026, 12, 10, 9);
  for (var i = 1; i <= code.length; i++) {
    detector.update(code.substring(0, i), at);
    at = at.add(gap);
  }
}

const _scannerPace = Duration(milliseconds: 16);
const _humanPace = Duration(milliseconds: 150);

void main() {
  test('a 13-digit EAN from a scanner with no Enter suffix is a scan', () {
    // The reported bug: 12 gaps of 16 ms is ~190 ms, over the old 120 ms
    // budget for the whole code, so it sat in the field waiting for Enter.
    final d = ScanDetector();
    typeInto(d, '5281234567890', _scannerPace);
    expect(d.looksScanned, isTrue);
  });

  test('short and long codes are judged alike', () {
    for (final code in [
      '1001',
      '12345678',
      '5281234567890',
      'ABC-123456789012345'
    ]) {
      final d = ScanDetector();
      typeInto(d, code, _scannerPace);
      expect(d.looksScanned, isTrue, reason: code);
    }
  });

  test('a slower scanner (shifted letters, ~35 ms a key) is still a scan', () {
    final d = ScanDetector();
    typeInto(d, 'ITEM-ABCDEF-0042', const Duration(milliseconds: 35));
    expect(d.looksScanned, isTrue);
  });

  test('a cashier typing a code by hand is left alone until Enter', () {
    final d = ScanDetector();
    typeInto(d, '5281234567890', _humanPace);
    expect(d.looksScanned, isFalse);

    final quick = ScanDetector();
    typeInto(quick, '1001', const Duration(milliseconds: 80));
    expect(quick.looksScanned, isFalse);
  });

  test('a code that lands in one go (paste, IME commit) is a scan', () {
    final d = ScanDetector()..update('5281234567890', DateTime(2026));
    expect(d.looksScanned, isTrue);
  });

  test('fewer than four characters is never auto-submitted', () {
    final d = ScanDetector();
    typeInto(d, '123', _scannerPace);
    expect(d.looksScanned, isFalse);
  });

  test('a correction (backspace) marks it as typed by hand', () {
    final d = ScanDetector();
    var at = DateTime(2026);
    for (final text in ['1', '12', '123', '12', '124', '1245']) {
      d.update(text, at);
      at = at.add(const Duration(milliseconds: 5));
    }
    expect(d.looksScanned, isFalse);
  });

  test('cursor moves are not keystrokes', () {
    final d = ScanDetector();
    expect(d.update('1001', DateTime(2026)), isTrue);
    expect(d.update('1001', DateTime(2026, 1, 1, 0, 0, 5)), isFalse);
    expect(d.looksScanned, isTrue);
  });

  test('clearing the field starts the next scan fresh', () {
    final d = ScanDetector();
    typeInto(d, '5281234567890', _humanPace);
    expect(d.looksScanned, isFalse);

    d.update('', DateTime(2026));
    typeInto(d, '5281234567890', _scannerPace);
    expect(d.looksScanned, isTrue);
  });
}
