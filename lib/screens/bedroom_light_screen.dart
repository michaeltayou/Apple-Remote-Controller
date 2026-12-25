import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/bedroom_light_controller.dart';
import '../state/remote_controller.dart';
import '../theme.dart';
import '../widgets/ha_settings_dialog.dart';

class BedroomLightScreen extends StatelessWidget {
  const BedroomLightScreen({super.key});

  static const _colors = <(String, List<int>)>[
    ('Warm', [255, 190, 105]),
    ('Rose', [255, 55, 116]),
    ('Violet', [157, 73, 255]),
    ('Blue', [45, 114, 255]),
    ('Cyan', [0, 205, 215]),
    ('Green', [55, 208, 126]),
  ];

  @override
  Widget build(BuildContext context) {
    final light = context.watch<BedroomLightController>();
    final remote = context.read<RemoteController>();
    final on = light.isOn;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bedroom'),
        actions: [
          IconButton(
            tooltip: 'Refresh bedroom light',
            onPressed: light.refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Home Assistant settings',
            onPressed: () => showHaSettingsDialog(context, remote),
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            _RoomBanner(light: light),
            const SizedBox(height: 18),
            _PowerPanel(light: light),
            const SizedBox(height: 14),
            _SliderPanel(
              icon: Icons.brightness_6_rounded,
              title: 'Brightness',
              valueLabel: '${(light.brightness * 100 / 255).round()}%',
              value: light.brightness.toDouble().clamp(1, 255),
              min: 1,
              max: 255,
              enabled: on && light.reachable,
              onChanged: light.onBrightnessChanged,
              onChangeEnd: light.onBrightnessEnd,
            ),
            const SizedBox(height: 12),
            _SliderPanel(
              icon: Icons.thermostat_rounded,
              title: 'Warmth',
              valueLabel: '${light.kelvin} K',
              value: light.kelvin.toDouble().clamp(2700, 6500),
              min: 2700,
              max: 6500,
              enabled: on && light.reachable,
              onChanged: light.onKelvinChanged,
              onChangeEnd: light.onKelvinEnd,
            ),
            const SizedBox(height: 14),
            _ColorPanel(light: light, enabled: on && light.reachable),
            const SizedBox(height: 14),
            _ModesPanel(light: light, enabled: on && light.reachable),
          ],
        ),
      ),
    );
  }
}

class _RoomBanner extends StatelessWidget {
  final BedroomLightController light;

  const _RoomBanner({required this.light});

  @override
  Widget build(BuildContext context) {
    final connected = light.reachable;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          colors: [Color(0xFF211A34), Color(0xFF171722)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFB88CFF).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.bed_rounded, color: Color(0xFFD3B8FF)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Bedroom light',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  connected
                      ? (light.isOn
                          ? 'Lexman bulb · ${light.effect ?? 'Ready'}'
                          : 'Lexman bulb · Off')
                      : 'Connect Home Assistant to control this light',
                  style:
                      const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: connected ? AppColors.online : AppColors.offline,
              boxShadow: connected
                  ? [
                      BoxShadow(
                        color: AppColors.online.withValues(alpha: 0.5),
                        blurRadius: 9,
                      ),
                    ]
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _PowerPanel extends StatelessWidget {
  final BedroomLightController light;

  const _PowerPanel({required this.light});

  @override
  Widget build(BuildContext context) {
    final on = light.isOn;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(on ? 'The room is ready' : 'Lights are down',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 5),
                Text(
                  on
                      ? '${light.kelvin} K  ·  ${(light.brightness * 100 / 255).round()}% brightness'
                      : 'Tap the light to switch it on',
                  style:
                      const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Material(
            color: on ? const Color(0xFFFFCF78) : AppColors.button,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: light.reachable ? light.togglePower : null,
              child: SizedBox(
                width: 66,
                height: 66,
                child: Icon(
                  on ? Icons.lightbulb_rounded : Icons.lightbulb_outline,
                  size: 31,
                  color: on ? const Color(0xFF38260B) : AppColors.textDim,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderPanel extends StatelessWidget {
  final IconData icon;
  final String title;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _SliderPanel({
    required this.icon,
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 11, 15, 2),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: AppColors.textDim),
              const SizedBox(width: 8),
              Text(title,
                  style:
                      const TextStyle(color: AppColors.textDim, fontSize: 13)),
              const Spacer(),
              Text(valueLabel,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
          Slider(
            value: value,
            min: min,
            max: max,
            onChanged: enabled ? onChanged : null,
            onChangeEnd: enabled ? onChangeEnd : null,
          ),
        ],
      ),
    );
  }
}

class _ColorPanel extends StatelessWidget {
  final BedroomLightController light;
  final bool enabled;

  const _ColorPanel({required this.light, required this.enabled});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Color',
              style: TextStyle(color: AppColors.textDim, fontSize: 13)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 11,
            runSpacing: 10,
            children: [
              for (final (label, rgb) in BedroomLightScreen._colors)
                Tooltip(
                  message: label,
                  child: InkWell(
                    onTap: enabled ? () => light.setRgb(rgb) : null,
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.fromARGB(255, rgb[0], rgb[1], rgb[2]),
                        border: Border.all(
                          color: _isSelected(light.rgb, rgb)
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.08),
                          width: _isSelected(light.rgb, rgb) ? 2.5 : 1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  bool _isSelected(List<int> current, List<int> target) =>
      current.length >= 3 &&
      current[0] == target[0] &&
      current[1] == target[1] &&
      current[2] == target[2];
}

class _ModesPanel extends StatelessWidget {
  final BedroomLightController light;
  final bool enabled;

  const _ModesPanel({required this.light, required this.enabled});

  /// Mood presets expressed with standard light commands — the Zigbee bulb
  /// has no scene effects beyond colorloop, so the old BLE scenes (Night,
  /// Sleep, Love, …) are recreated as kelvin/brightness/RGB combos.
  static const _presets = <(String, IconData)>[
    ('Night', Icons.nightlight_round),
    ('Sleep', Icons.bedtime_rounded),
    ('Relax', Icons.spa_rounded),
    ('Reading', Icons.menu_book_rounded),
    ('Love', Icons.favorite_rounded),
    ('Daylight', Icons.wb_sunny_rounded),
    ('Nightclub', Icons.graphic_eq_rounded),
  ];

  Future<void> _apply(String preset) => switch (preset) {
        'Night' => light.applyPreset(brightness: 20, kelvin: 2700),
        'Sleep' => light.applyPreset(brightness: 5, kelvin: 2700),
        'Relax' => light.applyPreset(brightness: 90, kelvin: 3000),
        'Reading' => light.applyPreset(brightness: 200, kelvin: 4000),
        'Love' => light.applyPreset(brightness: 150, rgb: const [255, 45, 85]),
        'Daylight' => light.applyPreset(brightness: 255, kelvin: 6500),
        'Nightclub' => light.applyPreset(brightness: 255, effect: 'colorloop'),
        _ => Future.value(),
      };

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome_rounded,
                  size: 18, color: AppColors.textDim),
              SizedBox(width: 8),
              Text('Set the mood',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, icon) in _presets)
                _ModeChip(
                  label: label,
                  icon: icon,
                  selected: label == 'Nightclub' && light.effect == 'colorloop',
                  // Moods work from OFF too: _send(brightness/kelvin/rgb)
                  // turns the light on into the requested mood.
                  enabled: light.reachable,
                  onTap: () => _apply(label),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _ModeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: Icon(icon,
          size: 15, color: selected ? Colors.white : AppColors.textDim),
      label: Text(label),
      onPressed: enabled ? onTap : null,
      backgroundColor: selected
          ? AppColors.accent.withValues(alpha: 0.28)
          : AppColors.button,
      side: BorderSide(
        color:
            selected ? AppColors.accent : Colors.white.withValues(alpha: 0.04),
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        color: selected ? Colors.white : AppColors.text,
      ),
    );
  }
}
