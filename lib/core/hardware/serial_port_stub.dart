import 'serial_port.dart';

/// Platforms without `dart:ffi` (the web build) have no serial ports.
SerialPortIo createPlatformSerialPortIo() => const UnsupportedSerialPortIo();
