import 'dart:async';
import 'dart:developer';

import 'package:pos/core/hardware/drawer_settings.dart';
import 'package:pos/core/hardware/serial_port.dart';

enum DrawerOutcome {
  /// The open command reached the drawer's port. The GS-405A has no status
  /// sensor on its USB line, so this is as far as the till can see.
  opened,

  /// The till is set up without a drawer; nothing was attempted.
  disabled,

  /// A drawer is expected but its port or command is missing or invalid.
  notConfigured,

  /// This build has no serial support (anything but Windows).
  unsupported,

  /// The port could not be opened or written.
  failed,
}

class DrawerResult {
  const DrawerResult(this.outcome, [this.message]);

  final DrawerOutcome outcome;

  /// Written for the cashier; null when there is nothing to say.
  final String? message;

  bool get opened => outcome == DrawerOutcome.opened;

  /// A till configured without a drawer is not news. Everything else that
  /// stopped the drawer from opening is, because the cashier is standing
  /// there waiting for it.
  bool get needsAttention =>
      outcome != DrawerOutcome.opened && outcome != DrawerOutcome.disabled;

  @override
  String toString() => 'DrawerResult($outcome${message == null ? '' : ': $message'})';
}

/// Opens the cash drawer.
///
/// Never throws: every way the drawer can fail to open comes back as a
/// [DrawerResult], because by the time it is asked to open, the sale is
/// already recorded and nothing about the drawer may undo that.
class CashDrawer {
  CashDrawer({
    SerialPortIo? io,
    DrawerSettings Function()? loadSettings,
    this.timeout = const Duration(seconds: 5),
  })  : _io = io ?? SerialPortIo.platform(),
        _loadSettings = loadSettings ?? DrawerSettings.load;

  /// The till's drawer. Replaceable so tests can drive a fake port.
  static CashDrawer instance = CashDrawer();

  final SerialPortIo _io;
  final DrawerSettings Function() _loadSettings;
  final Duration timeout;

  Future<DrawerResult>? _inFlight;

  bool get isSupported => _io.isSupported;

  Future<List<SerialPortInfo>> listPorts() => _io.listPorts();

  /// Sends the open command using the saved settings, or [settings] when the
  /// settings screen is testing values it has not saved yet.
  ///
  /// A COM port admits one handle at a time, so a second request while one is
  /// still on the wire would only fail with "port in use"; it shares the
  /// first one's result instead. The drawer pops once either way.
  Future<DrawerResult> open({
    DrawerSettings? settings,
    bool evenIfDisabled = false,
  }) {
    final pending = _inFlight;
    if (pending != null) return pending;
    final attempt = _open(settings, evenIfDisabled);
    _inFlight = attempt;
    return attempt.whenComplete(() {
      if (identical(_inFlight, attempt)) _inFlight = null;
    });
  }

  Future<DrawerResult> _open(DrawerSettings? given, bool evenIfDisabled) async {
    final DrawerSettings settings;
    try {
      settings = given ?? _loadSettings();
    } catch (e) {
      log('Cash drawer settings unreadable: $e');
      return DrawerResult(
          DrawerOutcome.failed, 'Could not read the cash drawer settings: $e');
    }

    if (!settings.enabled && !evenIfDisabled) {
      return const DrawerResult(DrawerOutcome.disabled);
    }
    if (!_io.isSupported) {
      return const DrawerResult(DrawerOutcome.unsupported,
          'The cash drawer can only be opened from the Windows till.');
    }
    if (settings.port.isEmpty) {
      return const DrawerResult(DrawerOutcome.notConfigured,
          'No cash drawer port is selected. Pick one in Settings → Cash Drawer.');
    }
    final bytes = settings.command;
    if (bytes == null) {
      return const DrawerResult(DrawerOutcome.notConfigured,
          'The cash drawer open command is not valid. Fix it in Settings → Cash Drawer.');
    }

    try {
      await _io.write(settings.port, settings.baudRate, bytes).timeout(timeout);
      return const DrawerResult(DrawerOutcome.opened);
    } on SerialPortException catch (e) {
      log('Cash drawer on ${settings.port} failed: ${e.message}');
      return DrawerResult(DrawerOutcome.failed, e.message);
    } on TimeoutException {
      log('Cash drawer on ${settings.port} timed out');
      return DrawerResult(DrawerOutcome.failed,
          'The cash drawer on ${settings.port} did not respond. Unplug its USB '
          'cable, plug it back in and try again.');
    } catch (e) {
      log('Cash drawer on ${settings.port} failed: $e');
      return DrawerResult(
          DrawerOutcome.failed, 'Could not open the cash drawer: $e');
    }
  }
}
