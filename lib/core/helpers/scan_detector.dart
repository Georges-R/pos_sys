/// Tells a barcode scanner's keystrokes from a person's.
///
/// A scanner in keyboard mode types the code character by character, then
/// usually presses Enter. When it is set up without that Enter, the till has
/// to recognise the scan on its own, and the only clue is speed.
///
/// This used to require the whole code to arrive within ~120 ms. That is a
/// budget per code, not per key: at a typical 10–20 ms a character an 8-digit
/// code fit and a 13-digit EAN did not, so long barcodes sat in the field
/// waiting for Enter. Judging the average gap between keys instead makes the
/// decision independent of length: a scanner stays far below [maxKeyInterval]
/// however long the code, and a person typing stays far above it.
class ScanDetector {
  ScanDetector({
    this.maxKeyInterval = const Duration(milliseconds: 50),
    this.minLength = 4,
  });

  /// Slowest average gap between characters still taken for a scanner. Even
  /// slow scanners (shifted letters over USB polling, Bluetooth batching)
  /// average ~35 ms or less; fast human typing averages 60 ms or more.
  final Duration maxKeyInterval;

  /// Shorter codes are never submitted without Enter.
  final int minLength;

  String _text = '';
  DateTime? _firstAt;
  DateTime? _lastAt;
  bool _edited = false;

  /// Records the field's text as of [at]. Returns false when nothing actually
  /// changed (the controller also notifies on cursor moves), so the caller
  /// does not restart its idle timer for those.
  bool update(String text, DateTime at) {
    if (text == _text) return false;
    final grew = text.length > _text.length && text.startsWith(_text);
    _text = text;
    if (text.isEmpty) {
      reset();
      return true;
    }
    _firstAt ??= at;
    _lastAt = at;
    // Deleting or retyping is a person correcting what they typed.
    if (!grew) _edited = true;
    return true;
  }

  void reset() {
    _text = '';
    _firstAt = null;
    _lastAt = null;
    _edited = false;
  }

  /// Whether the current text arrived the way a scan does.
  bool get looksScanned {
    final code = _text.trim();
    final first = _firstAt;
    final last = _lastAt;
    if (code.length < minLength || first == null || last == null || _edited) {
      return false;
    }
    // A code that landed in one go (an IME commit, a paste) has no gaps at
    // all, which is as scanner-like as it gets.
    final gaps = _text.length - 1;
    return last.difference(first) <= maxKeyInterval * gaps;
  }
}
