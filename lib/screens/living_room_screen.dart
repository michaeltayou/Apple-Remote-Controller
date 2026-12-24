import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/lamp_controller.dart';
import '../state/remote_controller.dart';
import '../state/yeelight_controller.dart';
import '../theme.dart';
import '../widgets/ha_settings_dialog.dart';
import 'lamp_screen.dart';
import 'yeelight_screen.dart';

/// One room hub for both living-room lights.
class LivingRoomScreen extends StatefulWidget {
  const LivingRoomScreen({super.key});

  @override
  State<LivingRoomScreen> createState() => _LivingRoomScreenState();
}

class _LivingRoomScreenState extends State<LivingRoomScreen> {
  int _device = 0;

  @override
  Widget build(BuildContext context) {
    final lamp = context.watch<LampController>();
    final yeelight = context.watch<YeelightController>();
    final remote = context.read<RemoteController>();
    final online =
        lamp.reachability == LampReachability.online || yeelight.reachable;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Living Room'),
        actions: [
          IconButton(
            tooltip: 'Refresh room',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              lamp.ping();
              yeelight.refresh();
            },
          ),
          PopupMenuButton<String>(
            tooltip: 'Room settings',
            onSelected: (value) {
              if (value == 'lamp') {
                LampScreen.showSettings(context, lamp);
              } else {
                showHaSettingsDialog(context, remote);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'lamp',
                child: Text('ESPHome lamp address'),
              ),
              PopupMenuItem(
                value: 'ha',
                child: Text('Home Assistant devices'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
              child: _RoomSummary(online: online),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.lightbulb_outline_rounded),
                    label: Text('Main lamp'),
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.palette_outlined),
                    label: Text('Yeelight'),
                  ),
                ],
                selected: {_device},
                onSelectionChanged: (values) =>
                    setState(() => _device = values.first),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: IndexedStack(
                index: _device,
                children: const [
                  LampScreen(embedded: true),
                  YeelightScreen(embedded: true),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoomSummary extends StatelessWidget {
  final bool online;

  const _RoomSummary({required this.online});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [Color(0xFF182A3A), Color(0xFF171722)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.weekend_rounded, color: Color(0xFF8FD3FF), size: 22),
          const SizedBox(width: 11),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Two lights, one room',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                SizedBox(height: 3),
                Text('Main lamp · Yeelight',
                    style: TextStyle(color: AppColors.textDim, fontSize: 12)),
              ],
            ),
          ),
          Icon(
            online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
            size: 18,
            color: online ? AppColors.online : AppColors.textDim,
          ),
        ],
      ),
    );
  }
}
