import 'dart:typed_data';

import 'package:pos/core/hardware/drawer_command.dart';
import 'package:pos/http_client/local_storage/hive_service.dart';

/// How the till reaches its cash drawer.
///
/// Stored in the settings box alongside the exchange rate. An Excel restore
/// writes every setting back as either a number or a string, so each field is
/// read tolerantly: `'true'` is on, `9600` may arrive as text, and a one-byte
/// command such as `07` comes back as the number 7.
class DrawerSettings {
  static const String enabledKey = 'drawerEnabled';
  static const String portKey = 'drawerPort';
  static const String baudKey = 'drawerBaud';
  static const String commandKey = 'drawerCommand';

  static const int defaultBaud = 9600;
  static const int minBaud = 300;
  static const int maxBaud = 921600;

  const DrawerSettings({
    this.enabled = false,
    this.port = '',
    this.baudRate = defaultBaud,
    this.commandHex = DrawerCommand.defaultHex,
  });

  /// Whether Pay Now should open the drawer. Off until someone picks a port,
  /// so a till without a drawer never nags about one.
  final bool enabled;

  /// Windows port name, e.g. `COM3`.
  final String port;
  final int baudRate;
  final String commandHex;

  Uint8List? get command => DrawerCommand.tryParse(commandHex);

  DrawerSettings copyWith({
    bool? enabled,
    String? port,
    int? baudRate,
    String? commandHex,
  }) =>
      DrawerSettings(
        enabled: enabled ?? this.enabled,
        port: port ?? this.port,
        baudRate: baudRate ?? this.baudRate,
        commandHex: commandHex ?? this.commandHex,
      );

  /// Builds settings from whatever the store holds, falling back to the
  /// defaults for anything missing or unreadable.
  factory DrawerSettings.fromStore(Object? Function(String key) read) {
    final command = DrawerCommand.tryParse(read(commandKey));
    return DrawerSettings(
      enabled: parseBool(read(enabledKey)),
      port: normalizePort(read(portKey)),
      baudRate: parseBaud(read(baudKey)) ?? defaultBaud,
      commandHex:
          command == null ? DrawerCommand.defaultHex : DrawerCommand.format(command),
    );
  }

  static DrawerSettings load() => DrawerSettings.fromStore(HiveService.getSetting);

  Future<void> save() async {
    await HiveService.storeSetting(enabledKey, enabled);
    await HiveService.storeSetting(portKey, port);
    await HiveService.storeSetting(baudKey, baudRate);
    await HiveService.storeSetting(commandKey, commandHex);
  }

  static bool parseBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    final text = '${value ?? ''}'.trim().toLowerCase();
    return text == 'true' || text == '1' || text == 'yes' || text == 'on';
  }

  /// A baud rate the serial driver can be asked for, or null.
  static int? parseBaud(Object? value) {
    final parsed = value is num ? value.toInt() : int.tryParse('${value ?? ''}'.trim());
    if (parsed == null || parsed < minBaud || parsed > maxBaud) return null;
    return parsed;
  }

  /// `com3 ` → `COM3`. Anything that isn't a COM port name becomes empty
  /// rather than being handed to CreateFile.
  static String normalizePort(Object? value) {
    final text = '${value ?? ''}'.trim().toUpperCase();
    return RegExp(r'^COM\d{1,3}$').hasMatch(text) ? text : '';
  }
}
