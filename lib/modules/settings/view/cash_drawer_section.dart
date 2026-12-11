import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:pos/core/hardware/drawer_command.dart';
import 'package:pos/custom_widgets/form_dropdown/form_dropdown.dart';
import 'package:pos/custom_widgets/form_input_field/form_input_field.dart';
import 'package:pos/custom_widgets/pos_button/pos_button.dart';
import 'package:pos/modules/settings/controller/settings_controller.dart';

/// Settings → Cash Drawer.
///
/// Stateful only to know when the screen opens: the controller lives all
/// shift, so each visit re-seeds the draft from what is saved and re-reads
/// the port list, in case the drawer was plugged in since.
class CashDrawerSection extends StatefulWidget {
  const CashDrawerSection({super.key});

  @override
  State<CashDrawerSection> createState() => _CashDrawerSectionState();
}

class _CashDrawerSectionState extends State<CashDrawerSection> {
  SettingsController get controller => Get.find<SettingsController>();

  @override
  void initState() {
    super.initState();
    controller.resetDrawerDraft();
    controller.refreshDrawerPorts();
  }

  @override
  Widget build(BuildContext context) {
    const hintStyle = TextStyle(fontSize: 12, color: Colors.grey);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Cash Drawer',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Text('Open on Pay Now'),
              const SizedBox(width: 8),
              Obx(
                () => Switch(
                  value: controller.drawerEnabled.value,
                  onChanged: (on) => controller.drawerEnabled.value = on,
                ),
              ),
            ],
          ),
          const Text(
            'Pops the drawer open as soon as a cash sale is saved.',
            style: hintStyle,
          ),
          if (!controller.drawerSupported) ...[
            const SizedBox(height: 12),
            const Text(
              'Cash drawer control works on the Windows till only.',
              style: TextStyle(color: Colors.orange),
            ),
          ],
          const SizedBox(height: 16),
          Obx(() {
            final ports = controller.drawerPorts.toList();
            final selected = controller.drawerPort.value;
            final items = [
              for (final p in ports)
                DropdownMenuItem(value: p.name, child: Text(p.label)),
              // A saved port that is unplugged right now must stay selectable,
              // or the dropdown would silently forget it.
              if (selected.isNotEmpty && !ports.any((p) => p.name == selected))
                DropdownMenuItem(
                  value: selected,
                  child: Text('$selected  ·  not connected'),
                ),
            ];
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: FormDropdown<String>(
                    // initialValue-based: rebuild when the value or list moves.
                    key: ValueKey(
                        '$selected|${ports.map((p) => p.name).join(',')}'),
                    label: 'Drawer port',
                    hint: items.isEmpty ? 'No ports found' : 'Select a port',
                    value: selected.isEmpty ? null : selected,
                    items: items,
                    onChanged: (v) => controller.drawerPort.value = v ?? '',
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: controller.drawerScanning.value
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          tooltip: 'Look for ports again',
                          icon: const Icon(Icons.refresh),
                          onPressed: controller.refreshDrawerPorts,
                        ),
                ),
              ],
            );
          }),
          const SizedBox(height: 8),
          Obx(
            () => Text(
              controller.drawerPorts.isEmpty
                  ? 'No ports found. Plug the drawer\'s USB cable into this '
                      'PC, wait for Windows to finish installing it, then '
                      'press refresh. In Device Manager it shows under '
                      '"Ports (COM & LPT)", usually as "Prolific USB-to-Serial '
                      'Comm Port". If it shows with a warning sign instead, '
                      'install the Prolific PL2303 driver.'
                  : 'Pick the port that appears when the drawer is plugged '
                      'in. Unsure? Unplug it, refresh, and see which one '
                      'disappears.',
              style: hintStyle,
            ),
          ),
          const SizedBox(height: 12),
          Obx(
            () => PosButton(
              text: controller.drawerTesting.value
                  ? 'Opening...'
                  : 'Test Drawer',
              icon: Icons.point_of_sale,
              backgroundColor: Colors.teal,
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              onPressed: controller.drawerTesting.value
                  ? null
                  : controller.testDrawer,
            ),
          ),
          Theme(
            // No divider lines around the expansion tile inside the card.
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: const Text('Advanced'),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: FormInputField(
                        controller: controller.drawerCommandField,
                        label: 'Open command (hex)',
                        hint: DrawerCommand.defaultHex,
                      ),
                    ),
                    const SizedBox(width: 16),
                    SizedBox(
                      width: 160,
                      child: FormInputField(
                        controller: controller.drawerBaudField,
                        label: 'Baud rate',
                        hint: '9600',
                        keyboardType: TextInputType.number,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Default ${DrawerCommand.defaultHex} (ESC/POS drawer '
                        'pulse) works for most USB drawers. If the test '
                        'reports success but the drawer stays shut, try 07.',
                        style: hintStyle,
                      ),
                    ),
                    TextButton(
                      onPressed: controller.restoreDefaultDrawerCommand,
                      child: const Text('Restore defaults'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
