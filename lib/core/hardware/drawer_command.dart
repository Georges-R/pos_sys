import 'dart:typed_data';

/// The bytes sent to the cash drawer to make it pop open.
///
/// The GS-405A's USB trigger is a USB-to-serial bridge (Prolific PL2303
/// class) that fires the drawer's solenoid when it receives data. The default
/// is the ESC/POS "generate pulse" command — ESC p, pin 2, 50 ms on, 500 ms
/// off — which is what triggers that decode commands expect and which triggers
/// that fire on any byte accept just the same. Drawers that want something
/// else (BEL `07` on Star/Citizen-style triggers, for one) are configured in
/// settings rather than in code.
class DrawerCommand {
  const DrawerCommand._();

  static const String defaultHex = '1B 70 00 19 FA';

  /// Parses hex the way people actually type it: `1B 70 00 19 FA`,
  /// `1b,70,00,19,fa`, `0x1B 0x70 ...` or `1B700019FA`. A bare single digit
  /// is one byte (`7` is 0x07), which also covers a value an Excel import
  /// turned into a number.
  ///
  /// Returns null for anything that is not a non-empty run of whole bytes.
  static Uint8List? tryParse(Object? value) {
    if (value == null) return null;
    final text = '$value'.trim();
    if (text.isEmpty) return null;

    final tokens = text
        .split(RegExp(r'[\s,;:\-]+'))
        .where((t) => t.isNotEmpty)
        .map((t) => t.toLowerCase().startsWith('0x') ? t.substring(2) : t)
        .toList();
    if (tokens.isEmpty) return null;

    final bytes = <int>[];
    for (final token in tokens) {
      if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(token)) return null;
      if (token.length <= 2) {
        bytes.add(int.parse(token, radix: 16));
      } else if (token.length.isEven) {
        // One unbroken run of pairs: "1B700019FA".
        for (var i = 0; i < token.length; i += 2) {
          bytes.add(int.parse(token.substring(i, i + 2), radix: 16));
        }
      } else {
        // "1B7" could be 1B 07 or 01 B7: refuse to guess.
        return null;
      }
    }
    return bytes.isEmpty ? null : Uint8List.fromList(bytes);
  }

  /// Canonical display form: upper-case pairs separated by spaces.
  static String format(List<int> bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(' ');
}
