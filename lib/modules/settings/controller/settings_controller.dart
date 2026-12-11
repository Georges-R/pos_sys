import 'package:get/get.dart';
import 'package:pos/core/hardware/cash_drawer.dart';
import 'package:pos/core/hardware/drawer_command.dart';
import 'package:pos/core/hardware/drawer_settings.dart';
import 'package:pos/core/hardware/serial_port.dart';
import 'package:pos/core/helpers/notify.dart';
import 'package:flutter/material.dart';
import 'package:pos/core/helpers/money.dart';
import 'package:pos/http_client/local_storage/hive_service.dart';
import 'package:pos/modules/checkout/controller/checkout_controller.dart';
import 'package:pos/http_client/services/excel_service.dart';

class SettingsController extends GetxController {
  static const String _defaultStoreName = 'POS';

  final storeName = _defaultStoreName.obs;
  final exchangeRate = 0.0.obs;
  final tva = 0.0.obs;

  /// The form's own state. Edits used to be written straight onto the live
  /// values on every keystroke, so half-typed rates were charged to real
  /// customers and backing out of the screen never put them back.
  late final TextEditingController storeNameField;
  late final TextEditingController exchangeRateField;
  late final TextEditingController tvaField;

  /// Cash drawer: what is saved, and the screen's draft of it. The draft is
  /// what "Test drawer" fires, so a port can be proven before it is saved.
  DrawerSettings savedDrawer = const DrawerSettings();
  final drawerEnabled = false.obs;
  final drawerPort = ''.obs;
  final drawerPorts = <SerialPortInfo>[].obs;
  final drawerScanning = false.obs;
  final drawerTesting = false.obs;
  late final TextEditingController drawerCommandField;
  late final TextEditingController drawerBaudField;

  bool get drawerSupported => CashDrawer.instance.isSupported;

  @override
  void onInit() {
    super.onInit();
    loadSettings();
    storeNameField = TextEditingController(text: storeName.value);
    exchangeRateField =
        TextEditingController(text: _asText(exchangeRate.value));
    tvaField = TextEditingController(text: _asText(tva.value));
    drawerCommandField = TextEditingController();
    drawerBaudField = TextEditingController();
    resetDrawerDraft();
  }

  @override
  void onClose() {
    storeNameField.dispose();
    exchangeRateField.dispose();
    tvaField.dispose();
    drawerCommandField.dispose();
    drawerBaudField.dispose();
    super.onClose();
  }

  /// Re-seeds the drawer section from what is saved.
  void resetDrawerDraft() {
    drawerEnabled.value = savedDrawer.enabled;
    drawerPort.value = savedDrawer.port;
    drawerCommandField.text = savedDrawer.commandHex;
    drawerBaudField.text = '${savedDrawer.baudRate}';
  }

  /// Re-reads Windows' port list, e.g. after the drawer is plugged in.
  Future<void> refreshDrawerPorts() async {
    if (drawerScanning.value) return;
    drawerScanning.value = true;
    try {
      final ports = await CashDrawer.instance.listPorts();
      drawerPorts.assignAll(ports);
      // Nothing chosen yet and exactly one USB serial port present: that is
      // almost certainly the drawer. Still only a draft until Save.
      if (drawerPort.value.isEmpty) {
        final usb = ports.where((p) => !p.isBuiltIn).toList();
        if (usb.length == 1) drawerPort.value = usb.single.name;
      }
    } finally {
      drawerScanning.value = false;
    }
  }

  void restoreDefaultDrawerCommand() {
    drawerCommandField.text = DrawerCommand.defaultHex;
    drawerBaudField.text = '${DrawerSettings.defaultBaud}';
  }

  /// The drawer section as typed, or a message saying what is wrong with it.
  ({DrawerSettings? settings, String? error}) _drawerDraft() {
    final command = DrawerCommand.tryParse(drawerCommandField.text);
    if (command == null) {
      return (
        settings: null,
        error: 'The drawer open command must be hex bytes, '
            'e.g. ${DrawerCommand.defaultHex}'
      );
    }
    final baud = DrawerSettings.parseBaud(drawerBaudField.text);
    if (baud == null) {
      return (
        settings: null,
        error: 'The drawer baud rate must be between '
            '${DrawerSettings.minBaud} and ${DrawerSettings.maxBaud}'
      );
    }
    return (
      settings: DrawerSettings(
        enabled: drawerEnabled.value,
        port: drawerPort.value,
        baudRate: baud,
        commandHex: DrawerCommand.format(command),
      ),
      error: null,
    );
  }

  Future<void> testDrawer() async {
    if (drawerTesting.value) return;
    final draft = _drawerDraft();
    final settings = draft.settings;
    if (settings == null) {
      Notify.error('Cash drawer', draft.error!);
      return;
    }
    if (settings.port.isEmpty) {
      Notify.error('Cash drawer', 'Pick the drawer\'s port first');
      return;
    }
    drawerTesting.value = true;
    try {
      final result = await CashDrawer.instance
          .open(settings: settings, evenIfDisabled: true);
      if (result.opened) {
        // The USB line has no drawer sensor: "sent" is all the till can know.
        Notify.success(
          'Open command sent to ${settings.port}',
          'If the drawer stayed shut, check its lock is in the middle '
              '(electronic) position, then try another port or command.',
        );
      } else {
        Notify.error('Cash drawer did not open', result.message ?? '');
      }
    } finally {
      drawerTesting.value = false;
    }
  }

  /// Re-seeds the form from what is actually saved, discarding any edits.
  void resetDraft() {
    storeNameField.text = storeName.value;
    exchangeRateField.text = _asText(exchangeRate.value);
    tvaField.text = _asText(tva.value);
  }

  static String _asText(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';

  void loadSettings() {
    final name = HiveService.getSetting('storeName');
    // An empty stored name is not a name: fall back to the default rather
    // than showing a blank header.
    storeName.value =
        (name is String && name.trim().isNotEmpty) ? name : _defaultStoreName;
    // An Excel import writes settings back as text, so a plain `as num` cast
    // crashed the settings screen after a restore.
    exchangeRate.value = Money.parse(HiveService.getSetting('exchangeRate'));
    tva.value = Money.parse(HiveService.getSetting('tva'));
    savedDrawer = DrawerSettings.load();
  }

  Future<void> saveSettings() async {
    final name = storeNameField.text.trim();
    final rate = Money.parse(exchangeRateField.text, fallback: -1);
    final vat = Money.parse(tvaField.text, fallback: -1);

    if (name.isEmpty) {
      Notify.error('Invalid settings', 'The store needs a name');
      return;
    }
    // A zero rate silently turns every LBP total on every receipt into 0.
    if (rate <= 0) {
      Notify.error('Invalid settings', 'Enter an exchange rate above zero');
      return;
    }
    if (vat < 0 || vat > 100) {
      Notify.error('Invalid settings', 'VAT must be between 0 and 100');
      return;
    }
    final drawerDraft = _drawerDraft();
    final drawer = drawerDraft.settings;
    if (drawer == null) {
      Notify.error('Invalid settings', drawerDraft.error!);
      return;
    }
    // Saving "open on Pay Now" with nowhere to send it would fail every sale.
    if (drawer.enabled && drawer.port.isEmpty) {
      Notify.error('Invalid settings',
          'Pick the cash drawer\'s port, or turn the drawer off');
      return;
    }

    storeName.value = name;
    exchangeRate.value = rate;
    tva.value = vat;

    await HiveService.storeSetting('storeName', name);
    await HiveService.storeSetting('exchangeRate', rate);
    await HiveService.storeSetting('tva', vat);
    await drawer.save();
    savedDrawer = drawer;
    // Checkout copies these rates when it is created, so a checkout screen
    // built earlier in the session would otherwise keep charging the old VAT.
    if (Get.isRegistered<CheckoutController>()) {
      Get.find<CheckoutController>().applySettings(
        exchangeRate: exchangeRate.value,
        tva: tva.value,
      );
    }
    Get.back();
  }

  Future<void> exportData() async {
    try {
      Get.dialog(
        const Center(child: CircularProgressIndicator()),
        barrierDismissible: false,
      );

      final filePath = await ExcelService.exportToExcel();

      if (filePath != null) {
        Get.back();

        Notify.success(
            'Export Successful', 'Data exported successfully to: $filePath');
      } else {
        Get.back();

        Notify.error('Export Failed', 'Failed to export data to Excel');
      }
    } catch (e) {
      Get.back();

      Notify.error('Export Error', 'Error exporting data: $e');
    }
  }

  Future<void> importData() async {
    try {
      final confirm = await Get.dialog(
        AlertDialog(
          title: const Text('Import Data'),
          content: const Text(
              'This will replace all existing data with data from the Excel file. This action cannot be undone. Continue?'),
          actions: [
            TextButton(
              onPressed: () => Get.back(result: false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Get.back(result: true),
              child: const Text('Import', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      );

      if (confirm != true) return;

      Get.dialog(
        const Center(child: CircularProgressIndicator()),
        barrierDismissible: false,
      );

      final success = await ExcelService.importFromExcel();

      if (success) {
        Get.back();

        loadSettings();

        Notify.success('Import Successful', 'Data imported successfully');
      } else {
        Get.back();

        Notify.error('Import Failed', 'Failed to import data from Excel');
      }
    } catch (e) {
      Get.back();

      Notify.error('Import Error', 'Error importing data: $e');
    }
  }
}
