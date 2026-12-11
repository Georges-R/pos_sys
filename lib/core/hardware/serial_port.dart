import 'dart:typed_data';

import 'serial_port_stub.dart'
    if (dart.library.ffi) 'serial_port_windows.dart' as platform;

/// One entry from Windows' list of serial ports.
class SerialPortInfo {
  const SerialPortInfo(this.name, [this.device = '']);

  /// `COM3`.
  final String name;

  /// The kernel device behind it, e.g. `\Device\ProlificSerial0`. It names
  /// the driver, which is the only hint Windows gives about what is plugged in.
  final String device;

  bool get isBuiltIn =>
      RegExp(r'\\device\\serial\d+$').hasMatch(device.toLowerCase());

  /// A human label for the driver, so the cashier can tell the drawer's port
  /// from a built-in one without opening Device Manager.
  String get description {
    final d = device.toLowerCase();
    if (d.contains('prolific')) return 'Prolific USB-to-Serial';
    if (d.contains('ch34') || d.contains('wch')) return 'CH340 USB-Serial';
    if (d.contains('silabser')) return 'Silicon Labs USB-Serial';
    if (d.contains('vcp') || d.contains('ftdi')) return 'FTDI USB-Serial';
    if (d.contains('usbser')) return 'USB Serial Device';
    if (isBuiltIn) return 'Built-in serial port';
    return device;
  }

  String get label => description.isEmpty ? name : '$name  ·  $description';

  /// Natural order: COM3 before COM10.
  static int compare(SerialPortInfo a, SerialPortInfo b) {
    int number(String n) => int.tryParse(n.replaceAll(RegExp(r'\D'), '')) ?? 0;
    return number(a.name).compareTo(number(b.name));
  }
}

/// A failure the cashier can act on; [message] is written for them.
class SerialPortException implements Exception {
  const SerialPortException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The serial I/O the cash drawer needs: list the ports, and push a few bytes
/// down one of them.
abstract class SerialPortIo {
  const SerialPortIo();

  /// The real implementation for this platform: Win32 on Windows, a stub that
  /// reports itself unsupported everywhere else.
  factory SerialPortIo.platform() => platform.createPlatformSerialPortIo();

  bool get isSupported;

  Future<List<SerialPortInfo>> listPorts();

  /// Opens [port], writes [bytes] and closes it again. Throws
  /// [SerialPortException] with a cashier-readable message on failure.
  Future<void> write(String port, int baudRate, Uint8List bytes);
}

class UnsupportedSerialPortIo extends SerialPortIo {
  const UnsupportedSerialPortIo();

  @override
  bool get isSupported => false;

  @override
  Future<List<SerialPortInfo>> listPorts() async => const [];

  @override
  Future<void> write(String port, int baudRate, Uint8List bytes) async =>
      throw const SerialPortException(
          'The cash drawer can only be driven from the Windows till.');
}
