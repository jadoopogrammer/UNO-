import 'package:material_ui/material_ui.dart';

import '../../audio/audio_manager.dart';
import '../theme/game_colors.dart';

class AudioSettingsDialog extends StatefulWidget {
  const AudioSettingsDialog({super.key});

  static void show(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: GameColors.surfaceDark,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const AudioSettingsDialog(),
    );
  }

  @override
  State<AudioSettingsDialog> createState() => _AudioSettingsDialogState();
}

class _AudioSettingsDialogState extends State<AudioSettingsDialog> {
  final AudioManager _audio = AudioManager();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Row(
                children: [
                  Icon(
                    Icons.music_note,
                    color: GameColors.accentGold,
                    size: 24,
                  ),
                  SizedBox(width: 10),
                  Text(
                    'AUDIO & MUSIC SETTINGS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.1,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // Four-color UNO strip
              Row(
                children: [
                  for (final c in GameColors.unoRainbow)
                    Expanded(
                      child: Container(
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: c,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // 1. Background Music (BGM) Toggle & Slider
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Background Music (BGM)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: Text(
                  _audio.isBgmEnabled
                      ? 'Playing: ${_audio.currentTrackTitle}'
                      : 'Muted',
                  style: const TextStyle(
                    color: GameColors.goldLight,
                    fontSize: 11,
                  ),
                ),
                value: _audio.isBgmEnabled,
                activeThumbColor: GameColors.gold,
                onChanged: (val) async {
                  _audio.playButtonTap();
                  await _audio.setBgmEnabled(val);
                  setState(() {});
                },
              ),
              if (_audio.isBgmEnabled) ...[
                Row(
                  children: [
                    const Icon(
                      Icons.volume_down,
                      color: Colors.white38,
                      size: 16,
                    ),
                    Expanded(
                      child: Slider(
                        value: _audio.bgmVolume,
                        min: 0.0,
                        max: 1.0,
                        activeColor: GameColors.accentGold,
                        inactiveColor: Colors.white12,
                        onChanged: (v) {
                          _audio.setBgmVolume(v);
                          setState(() {});
                        },
                      ),
                    ),
                    Text(
                      '${(_audio.bgmVolume * 100).toInt()}%',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                const Text(
                  'SELECT MUSIC TRACK',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),

                // Preset Tracks Selector
                ...List.generate(AudioManager.presetTrackNames.length, (index) {
                  final name = AudioManager.presetTrackNames[index];
                  final isSelected =
                      _audio.customBgmName == null &&
                      _audio.selectedTrackIndex == index;

                  return GestureDetector(
                    onTap: () async {
                      _audio.playButtonTap();
                      await _audio.selectPresetTrack(index);
                      setState(() {});
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? GameColors.gold.withValues(alpha: 0.15)
                            : GameColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected
                              ? GameColors.accentGold
                              : GameColors.surfaceBorder,
                          width: isSelected ? 1.5 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color:
                                  GameColors.unoRainbow[index %
                                      GameColors.unoRainbow.length],
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Icon(
                            isSelected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            color: isSelected
                                ? GameColors.gold
                                : Colors.white38,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              name,
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 13,
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                          if (isSelected)
                            const Icon(
                              Icons.graphic_eq,
                              color: GameColors.gold,
                              size: 16,
                            ),
                        ],
                      ),
                    ),
                  );
                }),

                const SizedBox(height: 6),

                // Custom Track Option Card
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _audio.customBgmName != null
                        ? GameColors.goldLight.withValues(alpha: 0.12)
                        : GameColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _audio.customBgmName != null
                          ? GameColors.goldLight
                          : Colors.white10,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _audio.customBgmName != null
                            ? Icons.radio_button_checked
                            : Icons.folder_open,
                        color: GameColors.goldLight,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _audio.customBgmName ??
                                  'Custom Music From Storage',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              _audio.customBgmName != null
                                  ? 'Active track from device'
                                  : 'Pick your own MP3, WAV or M4A song',
                              style: const TextStyle(
                                color: Colors.white38,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GameColors.goldLight,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: () async {
                          _audio.playButtonTap();
                          final picked = await _audio
                              .pickCustomAudioFromStorage();
                          if (picked) {
                            setState(() {});
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Playing: ${_audio.customBgmName}',
                                  ),
                                  backgroundColor: GameColors.goldLight,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          }
                        },
                        child: Text(
                          _audio.customBgmName != null
                              ? 'CHANGE'
                              : 'SELECT FILE',
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const Divider(color: Colors.white12, height: 24),

              // 2. Sound Effects (SFX) Toggle & Slider
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Sound Effects (SFX)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                subtitle: const Text(
                  'Button taps, 3-2-1 countdown, card snaps, +2/+4',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
                value: _audio.isSfxEnabled,
                activeThumbColor: GameColors.goldLight,
                onChanged: (val) {
                  _audio.playButtonTap();
                  _audio.setSfxEnabled(val);
                  if (val) _audio.playSfx(SoundEffect.cardPlay);
                  setState(() {});
                },
              ),
              if (_audio.isSfxEnabled) ...[
                Row(
                  children: [
                    const Icon(
                      Icons.volume_down,
                      color: Colors.white38,
                      size: 16,
                    ),
                    Expanded(
                      child: Slider(
                        value: _audio.sfxVolume,
                        min: 0.0,
                        max: 1.0,
                        activeColor: GameColors.goldLight,
                        inactiveColor: Colors.white12,
                        onChanged: (v) {
                          _audio.setSfxVolume(v);
                          setState(() {});
                        },
                        onChangeEnd: (_) {
                          _audio.playButtonTap();
                        },
                      ),
                    ),
                    Text(
                      '${(_audio.sfxVolume * 100).toInt()}%',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
