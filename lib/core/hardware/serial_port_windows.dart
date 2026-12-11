import 'dart:ffi';
import 'dart:io' show Platform, sleep;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'serial_port.dart';

SerialPortIo createPlatformSerialPortIo() => Platform.isWindows
    ? const Win32SerialPortIo()
    : const UnsupportedSerialPortIo();

/// Serial I/O straight through the Win32 API.
///
/// A USB cash drawer such as the GS-405A enumerates as a virtual COM port
/// ("Prolific USB-to-Serial Comm Port (COM3)"), so opening it is: open the
/// port, write the kick bytes, close it. Every write runs in a short-lived
/// isolate: a wedged USB-serial driver can stall CreateFile or a flush, and
/// that must never freeze the till.
class Win32SerialPortIo extends SerialPortIo {
  const Win32SerialPortIo();

  @override
  bool get isSupported => true;

  @override
  Future<List<SerialPortInfo>> listPorts() async {
    try {
      return _listPortsSync()..sort(SerialPortInfo.compare);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> write(String port, int baudRate, Uint8List bytes) =>
      Isolate.run(() => _writeSync(port, baudRate, bytes));
}

/// Windows keeps the live port list in the registry: one value per port,
/// named after the kernel device, holding the COM name. The key does not
/// exist at all when there are no ports.
List<SerialPortInfo> _listPortsSync() {
  final ports = <SerialPortInfo>[];
  final subKey = r'HARDWARE\DEVICEMAP\SERIALCOMM'.toNativeUtf16(allocator: calloc);
  final phKey = calloc<IntPtr>();
  const nameCapacity = 256; // UTF-16 units
  const dataCapacity = 512; // bytes
  final name = calloc<Uint16>(nameCapacity).cast<Utf16>();
  final nameLen = calloc<Uint32>();
  final type = calloc<Uint32>();
  final data = calloc<Uint8>(dataCapacity);
  final dataLen = calloc<Uint32>();
  try {
    if (RegOpenKeyEx(HKEY_LOCAL_MACHINE, subKey, 0, KEY_READ, phKey) !=
        ERROR_SUCCESS) {
      return ports;
    }
    final hKey = phKey.value;
    try {
      // A bound, so a misbehaving registry can never spin this forever.
      for (var i = 0; i < 256; i++) {
        nameLen.value = nameCapacity;
        dataLen.value = dataCapacity;
        final status =
            RegEnumValue(hKey, i, name, nameLen, nullptr, type, data, dataLen);
        if (status == ERROR_NO_MORE_ITEMS) break;
        if (status != ERROR_SUCCESS || type.value != REG_SZ) continue;

        // REG_SZ is not guaranteed to be NUL-terminated: honour the length.
        final units = dataLen.value ~/ 2;
        final portName = data
            .cast<Utf16>()
            .toDartString(length: units)
            .replaceAll('\u0000', '')
            .trim();
        if (portName.isEmpty) continue;
        ports.add(SerialPortInfo(
          portName,
          name.toDartString(length: nameLen.value),
        ));
      }
    } finally {
      RegCloseKey(hKey);
    }
  } finally {
    calloc
      ..free(subKey)
      ..free(phKey)
      ..free(name)
      ..free(nameLen)
      ..free(type)
      ..free(data)
      ..free(dataLen);
  }
  return ports;
}

void _writeSync(String port, int baudRate, Uint8List bytes) {
  // The \\.\ prefix is required for COM10 and above and harmless below.
  final path = '\\\\.\\$port'.toNativeUtf16(allocator: calloc);
  final handle = CreateFile(
    path,
    GENERIC_READ | GENERIC_WRITE,
    0, // COM ports are exclusive
    nullptr,
    OPEN_EXISTING,
    0,
    NULL,
  );
  calloc.free(path);
  if (handle == INVALID_HANDLE_VALUE) {
    throw SerialPortException(_describeError(GetLastError(), port, 'open'));
  }

  final dcb = calloc<DCB>();
  final timeouts = calloc<COMMTIMEOUTS>();
  final buffer = calloc<Uint8>(bytes.length);
  final written = calloc<Uint32>();
  try {
    dcb.ref.DCBlength = sizeOf<DCB>();
    if (GetCommState(handle, dcb) != 0) {
      dcb.ref
        ..BaudRate = baudRate
        ..ByteSize = 8
        ..Parity = NOPARITY
        ..StopBits = ONESTOPBIT
        // Low 15 bits of the DCB flags: binary mode, DTR and RTS asserted,
        // and no hardware or XON/XOFF flow control — a drawer trigger never
        // raises CTS, and waiting for it would hang the write. Asserting DTR
        // also covers the triggers that fire on the DTR line, not on data.
        ..bitfield = (dcb.ref.bitfield & ~0x7FFF) |
            _fBinary |
            (DTR_CONTROL_ENABLE << 4) |
            (RTS_CONTROL_ENABLE << 12);
      // Some bridge drivers reject settings they consider odd. Carry on:
      // the triggers that fire on any byte don't care about line settings.
      SetCommState(handle, dcb);
    }

    timeouts.ref
      ..ReadIntervalTimeout = 0
      ..ReadTotalTimeoutMultiplier = 0
      ..ReadTotalTimeoutConstant = 0
      ..WriteTotalTimeoutMultiplier = 10
      ..WriteTotalTimeoutConstant = 1000;
    SetCommTimeouts(handle, timeouts);

    buffer.asTypedList(bytes.length).setAll(0, bytes);
    if (WriteFile(handle, buffer, bytes.length, written, nullptr) == 0) {
      throw SerialPortException(_describeError(GetLastError(), port, 'write'));
    }
    if (written.value != bytes.length) {
      throw SerialPortException(
          'The cash drawer on $port only accepted ${written.value} of '
          '${bytes.length} bytes. Unplug its USB cable, plug it back in and '
          'try again.');
    }

    // Make sure the bytes have left the PC before the port is closed (some
    // drivers discard pending output on close), and hold DTR a moment for
    // line-triggered drawers.
    FlushFileBuffers(handle);
    sleep(const Duration(milliseconds: 100));
  } finally {
    CloseHandle(handle);
    calloc
      ..free(dcb)
      ..free(timeouts)
      ..free(buffer)
      ..free(written);
  }
}

const int _fBinary = 0x1;

String _describeError(int code, String port, String action) {
  switch (code) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
      return '$port was not found. Check that the cash drawer\'s USB cable is '
          'plugged in, then pick its port again in Settings.';
    case ERROR_ACCESS_DENIED:
      return '$port is in use by another program. Close any other POS or '
          'drawer test tool and try again.';
    case ERROR_GEN_FAILURE:
    case ERROR_BAD_COMMAND:
    case ERROR_DEVICE_NOT_CONNECTED:
      return '$port is not responding. Unplug the cash drawer\'s USB cable, '
          'plug it back in and try again. If it keeps failing, reinstall the '
          'USB-serial driver.';
    case ERROR_SEM_TIMEOUT:
      return 'Timed out talking to the cash drawer on $port.';
    default:
      return 'Could not $action $port (Windows error $code).';
  }
}
