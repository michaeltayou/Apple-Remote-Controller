import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/yeelight_controller.dart';
import '../theme.dart';
import '../widgets/remote_circle_button.dart';

/// Yeelight color bulb: fully HA-driven with REAL feedback — power,
/// brightness (0-255), color temperature (1700-6500K), color presets and
/// the bulb's effect list.
class YeelightScreen extends StatelessWidget {
  const YeelightScreen({super.key});

  static const _presets = <(String, List<int>)>[
    ('Red', [255, 40, 40]),
    ('Orange', [255, 140, 0]),
    ('Yellow', [255, 220, 0]),
    ('Green', [40, 200, 80]),
    ('Cyan', [0, 200, 200]),
    ('Blue', [40, 100, 255]),
    ('Purple', [160, 60, 255]),
    ('Pink', [255, 80, 160]),
  ];

  @override
  Widget build(BuildContext context) {
    final ye = context.watch<YeelightController>();
    final on = ye.isOn;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Yeelight'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            splashColor: Colors.white24,
            highlightColor: Colors.white10,
            onPressed: ye.refresh,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          children: [
            _StatusCard(ye: ye),
            const SizedBox(height: 20),
            Center(
              child: RemoteCircleButton(
                icon: Icons.lightbulb,
                size: 120,
                iconSize: 56,
                color: on ? const Color(0xFFFFD60A) : AppColors.button,
                iconColor: on ? Colors.black87 : AppColors.text,
                onPressed: ye.togglePower,
              ),
            ),
            const SizedBox(height: 6),
            Center(
              child: Text(
                on ? 'On' : 'Off',
                style: const TextStyle(color: AppColors.textDim, fontSize: 15),
              ),
            ),
            const SizedBox(height: 24),
            _SliderCard(
              title: 'Brightness',
              valueLabel: '${ye.brightness}',
              value: ye.brightness.toDouble().clamp(1.0, 255.0),
              min: 1,
              max: 255,
              icon: Icons.brightness_6,
              enabled: on,
              onChanged: ye.onBrightnessChanged,
              onChangeEnd: ye.onBrightnessEnd,
            ),
            const SizedBox(height: 16),
            _KelvinCard(ye: ye, enabled: on),
            const SizedBox(height: 16),
            _ColorCard(ye: ye, enabled: on, presets: _presets),
            const SizedBox(height: 16),
            _EffectsCard(ye: ye, enabled: on),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  final YeelightController ye;

  const _StatusCard({required this.ye});

  @override
  Widget build(BuildContext context) {
    final (color, text) = !ye.reachable && ye.state == null
        ? (AppColors.offline, 'Unreachable — is Home Assistant configured?')
        : ye.isOn
            ? (AppColors.online,
                'On · ${ye.brightness}/255 · ${ye.kelvin}K${ye.effect != null && ye.effect != 'null' ? ' · ${ye.effect}' : ''}')
            : (AppColors.textDim, 'Off');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style:
                    const TextStyle(color: AppColors.textDim, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _SliderCard extends StatelessWidget {
  final String title;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final IconData icon;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _SliderCard({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.icon,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.textDim, size: 20),
              const SizedBox(width: 8),
              Text(title,
                  style: const TextStyle(
                      color: AppColors.textDim, fontSize: 13)),
              const Spacer(),
              Text(valueLabel,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape:
                  const RoundSliderThumbShape(enabledThumbRadius: 9),
              overlayShape:
                  const RoundSliderOverlayShape(overlayRadius: 18),
              activeTrackColor: AppColors.accent,
              inactiveTrackColor: AppColors.buttonPressed,
              thumbColor: AppColors.accent,
            ),
            child: Slider(
              value: value,
              min: min,
              max: max,
              onChanged: enabled ? onChanged : null,
              onChangeEnd: enabled ? onChangeEnd : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _KelvinCard extends StatelessWidget {
  final YeelightController ye;
  final bool enabled;

  const _KelvinCard({required this.ye, required this.enabled});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.thermostat,
                  color: AppColors.textDim, size: 20),
              const SizedBox(width: 8),
              const Text('Warmth',
                  style:
                      TextStyle(color: AppColors.textDim, fontSize: 13)),
              const Spacer(),
              Text('${ye.kelvin} K',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              thumbShape:
                  const RoundSliderThumbShape(enabledThumbRadius: 9),
              overlayShape:
                  const RoundSliderOverlayShape(overlayRadius: 18),
              thumbColor: Colors.white,
              activeTrackColor: const Color(0xFFBFD7FF),
              inactiveTrackColor: const Color(0xFFFFB84D),
            ),
            child: Slider(
              value: ye.kelvin.toDouble().clamp(1700.0, 6500.0),
              min: 1700,
              max: 6500,
              divisions: 48,
              onChanged: enabled ? ye.onKelvinChanged : null,
              onChangeEnd: enabled ? ye.onKelvinEnd : null,
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('warm 1700K',
                    style:
                        TextStyle(color: AppColors.textDim, fontSize: 11)),
                Text('cool 6500K',
                    style:
                        TextStyle(color: AppColors.textDim, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ColorCard extends StatelessWidget {
  final YeelightController ye;
  final bool enabled;
  final List<(String, List<int>)> presets;

  const _ColorCard(
      {required this.ye, required this.enabled, required this.presets});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.palette, color: AppColors.textDim, size: 20),
              SizedBox(width: 8),
              Text('Color',
                  style:
                      TextStyle(color: AppColors.textDim, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (name, rgb) in presets)
                _Swatch(
                  name: name,
                  color: Color.fromARGB(255, rgb[0], rgb[1], rgb[2]),
                  selected: ye.state?.colorMode == 'rgb' &&
                      ye.rgb.length >= 3 &&
                      ye.rgb[0] == rgb[0] &&
                      ye.rgb[1] == rgb[1] &&
                      ye.rgb[2] == rgb[2],
                  onTap: enabled ? () => ye.setRgb(rgb) : null,
                ),
              _Swatch(
                name: 'White',
                color: const Color(0xFFFFF4E0),
                selected: ye.state?.colorMode == 'color_temp',
                onTap: enabled ? () => ye.clearEffect() : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final String name;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  const _Swatch({
    required this.name,
    required this.color,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: name,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? Colors.white : Colors.transparent,
              width: 3,
            ),
          ),
        ),
      ),
    );
  }
}

class _EffectsCard extends StatelessWidget {
  final YeelightController ye;
  final bool enabled;

  const _EffectsCard({required this.ye, required this.enabled});

  @override
  Widget build(BuildContext context) {
    final current = (ye.effect == null || ye.effect == 'null')
        ? null
        : ye.effect;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, color: AppColors.textDim, size: 20),
          const SizedBox(width: 8),
          const Text('Effect',
              style: TextStyle(color: AppColors.textDim, fontSize: 13)),
          const Spacer(),
          DropdownButton<String>(
            value: ye.effects.contains(current) ? current : null,
            hint: const Text('None',
                style: TextStyle(color: AppColors.textDim, fontSize: 13)),
            dropdownColor: AppColors.surface,
            underline: const SizedBox.shrink(),
            style: const TextStyle(color: AppColors.text, fontSize: 13),
            items: [
              const DropdownMenuItem<String>(
                value: '__none__',
                child: Text('None (warm white)'),
              ),
              for (final e in ye.effects)
                DropdownMenuItem<String>(value: e, child: Text(e)),
            ],
            onChanged: !enabled
                ? null
                : (v) {
                    if (v == null) return;
                    if (v == '__none__') {
                      ye.clearEffect();
                    } else {
                      ye.setEffect(v);
                    }
                  },
          ),
        ],
      ),
    );
  }
}
