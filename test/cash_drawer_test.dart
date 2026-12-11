import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos/core/hardware/cash_drawer.dart';
import 'package:pos/core/hardware/drawer_command.dart';
import 'package:pos/core/hardware/drawer_settings.dart';
import 'package:pos/core/hardware/serial_port.dart';

class _FakePort extends SerialPortIo {
  _FakePort({this.supported = true, this.error, this.gate});

  final bool supported;
  final Object? error;
  final Completer<void>? gate;
  final writes = <({String port, int baud, List<int> bytes})>[];

  @override
  bool get isSupported => supported;

  @override
  Future<List<SerialPortInfo>> listPorts() async => const [];

  @override
  Future<void> write(String port, int baudRate, Uint8List bytes) async {
    writes.add((port: port, baud: baudRate, bytes: bytes.toList()));
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
  }
}

const _ready = DrawerSettings(enabled: true, port: 'COM3');

void main() {
  group('DrawerCommand.tryParse', () {
    test('reads the forms people type', () {
      const kick = [0x1B, 0x70, 0x00, 0x19, 0xFA];
      expect(DrawerCommand.tryParse('1B 70 00 19 FA'), kick);
      expect(DrawerCommand.tryParse('1b,70,00,19,fa'), kick);
      expect(DrawerCommand.tryParse('0x1B 0x70 0x00 0x19 0xFA'), kick);
      expect(DrawerCommand.tryParse('1B700019FA'), kick);
      expect(DrawerCommand.tryParse('  1B-70-00-19-FA  '), kick);
    });

    test('a bare digit is one byte, including a number from an Excel import',
        () {
      expect(DrawerCommand.tryParse('7'), [0x07]);
      expect(DrawerCommand.tryParse(7), [0x07]);
      expect(DrawerCommand.tryParse('07'), [0x07]);
    });

    test('refuses anything ambiguous or not hex', () {
      expect(DrawerCommand.tryParse(''), isNull);
      expect(DrawerCommand.tryParse(null), isNull);
      expect(DrawerCommand.tryParse('   '), isNull);
      expect(DrawerCommand.tryParse('1B7'), isNull); // 1B 07 or 01 B7?
      expect(DrawerCommand.tryParse('ZZ'), isNull);
      expect(DrawerCommand.tryParse('ESC p'), isNull);
    });

    test('formats back to canonical form', () {
      expect(DrawerCommand.format([0x1B, 0x70, 0x00, 0x19, 0xFA]),
          DrawerCommand.defaultHex);
      expect(DrawerCommand.format([7]), '07');
    });
  });

  group('DrawerSettings.fromStore', () {
    test('defaults to off when nothing is stored', () {
      final s = DrawerSettings.fromStore((_) => null);
      expect(s.enabled, isFalse);
      expect(s.port, '');
      expect(s.baudRate, DrawerSettings.defaultBaud);
      expect(s.commandHex, DrawerCommand.defaultHex);
    });

    test('survives an Excel round trip, where everything comes back as text '
        'or a number', () {
      final restored = {
        DrawerSettings.enabledKey: 'true',
        DrawerSettings.portKey: 'com4 ',
        DrawerSettings.baudKey: 19200,
        DrawerSettings.commandKey: 7, // "07" read back as a number
      };
      final s = DrawerSettings.fromStore((k) => restored[k]);
      expect(s.enabled, isTrue);
      expect(s.port, 'COM4');
      expect(s.baudRate, 19200);
      expect(s.command, [0x07]);
    });

    test('falls back to defaults for garbage instead of failing', () {
      final junk = {
        DrawerSettings.enabledKey: 'maybe',
        DrawerSettings.portKey: r'C:\Windows',
        DrawerSettings.baudKey: '12',
        DrawerSettings.commandKey: 'not hex',
      };
      final s = DrawerSettings.fromStore((k) => junk[k]);
      expect(s.enabled, isFalse);
      expect(s.port, '');
      expect(s.baudRate, DrawerSettings.defaultBaud);
      expect(s.commandHex, DrawerCommand.defaultHex);
    });
  });

  group('CashDrawer.open', () {
    test('sends the configured command to the configured port', () async {
      final port = _FakePort();
      final drawer = CashDrawer(io: port, loadSettings: () => _ready);

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.opened);
      expect(port.writes.single.port, 'COM3');
      expect(port.writes.single.baud, 9600);
      expect(port.writes.single.bytes, [0x1B, 0x70, 0x00, 0x19, 0xFA]);
    });

    test('does nothing, and says nothing, on a till set up without a drawer',
        () async {
      final port = _FakePort();
      final drawer = CashDrawer(
          io: port, loadSettings: () => const DrawerSettings(port: 'COM3'));

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.disabled);
      expect(result.needsAttention, isFalse);
      expect(port.writes, isEmpty);
    });

    test('the settings test fires even while the drawer is switched off',
        () async {
      final port = _FakePort();
      final drawer = CashDrawer(io: port, loadSettings: () => _ready);

      final result = await drawer.open(
          settings: const DrawerSettings(port: 'COM7'), evenIfDisabled: true);

      expect(result.opened, isTrue);
      expect(port.writes.single.port, 'COM7');
    });

    test('an enabled drawer with no port is reported, not attempted',
        () async {
      final port = _FakePort();
      final drawer = CashDrawer(
          io: port, loadSettings: () => const DrawerSettings(enabled: true));

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.notConfigured);
      expect(result.needsAttention, isTrue);
      expect(port.writes, isEmpty);
    });

    test('a port failure comes back as a result, never as an exception',
        () async {
      final drawer = CashDrawer(
        io: _FakePort(error: const SerialPortException('COM3 was not found.')),
        loadSettings: () => _ready,
      );

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.failed);
      expect(result.message, 'COM3 was not found.');
    });

    test('unreadable settings come back as a result, never as an exception',
        () async {
      final drawer = CashDrawer(
        io: _FakePort(),
        loadSettings: () => throw StateError('box not open'),
      );

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.failed);
    });

    test('a wedged port times out instead of hanging', () async {
      final drawer = CashDrawer(
        io: _FakePort(gate: Completer<void>()), // never completes
        loadSettings: () => _ready,
        timeout: const Duration(milliseconds: 20),
      );

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.failed);
    });

    test('off Windows it reports unsupported rather than pretending',
        () async {
      final drawer =
          CashDrawer(io: _FakePort(supported: false), loadSettings: () => _ready);

      final result = await drawer.open();

      expect(result.outcome, DrawerOutcome.unsupported);
      expect(result.needsAttention, isTrue);
    });

    test('overlapping requests share one write: a COM port takes one handle',
        () async {
      final gate = Completer<void>();
      final port = _FakePort(gate: gate);
      final drawer = CashDrawer(io: port, loadSettings: () => _ready);

      final first = drawer.open();
      final second = drawer.open();
      gate.complete();

      expect((await first).opened, isTrue);
      expect((await second).opened, isTrue);
      expect(port.writes, hasLength(1));

      // Once settled, the next sale opens it again.
      await drawer.open();
      expect(port.writes, hasLength(2));
    });
  });
}
