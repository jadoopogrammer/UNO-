import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';

enum SoundEffect {
  buttonTap,
  countdownTick,
  countdownGo,
  cardPlay,
  cardDraw,
  plusTwo,
  plusFour,
  skip,
  reverse,
  wildColor,
  unoCall,
  winCelebration,
  yourTurn,
  cardShuffle,
  cardDeal,
}

class AudioManager {
  static final AudioManager _instance = AudioManager._internal();
  factory AudioManager() => _instance;
  AudioManager._internal();

  final AudioPlayer _bgmPlayer = AudioPlayer();
  final AudioPlayer _sfxPlayer = AudioPlayer();

  bool _isBgmEnabled = true;
  bool _isSfxEnabled = true;
  double _bgmVolume = 0.35; // Audible, soft and relaxing
  double _sfxVolume = 0.75;

  String? _customBgmPath;
  String? _customBgmName;
  int _selectedTrackIndex = 0;

  bool get isBgmEnabled => _isBgmEnabled;
  bool get isSfxEnabled => _isSfxEnabled;
  double get bgmVolume => _bgmVolume;
  double get sfxVolume => _sfxVolume;
  String? get customBgmName => _customBgmName;
  int get selectedTrackIndex => _selectedTrackIndex;

  static const List<String> presetTrackNames = [
    '☕ Soft Lo-Fi Lounge',
    '🌅 Peaceful Sunset Calm',
    '🎮 Cozy Arcade Zen',
  ];

  String get currentTrackTitle {
    if (_customBgmName != null) {
      return '📁 $_customBgmName';
    }
    if (_selectedTrackIndex >= 0 && _selectedTrackIndex < presetTrackNames.length) {
      return presetTrackNames[_selectedTrackIndex];
    }
    return presetTrackNames[0];
  }

  final Map<SoundEffect, Uint8List> _sfxCache = {};
  final Map<int, String> _presetTrackPaths = {};

  bool _isInitialized = false;

  Future<void> init() async {
    if (_isInitialized) return;
    _isInitialized = true;

    try {
      await _bgmPlayer.setReleaseMode(ReleaseMode.loop);
      await _bgmPlayer.setVolume(_bgmVolume);
      await _sfxPlayer.setVolume(_sfxVolume);

      // 1. Generate SFX cache
      _generateSoundEffects();

      // 2. Generate and write built-in BGM audio tracks to disk
      await _cachePresetBgmTracks();
    } catch (_) {}
  }

  void _generateSoundEffects() {
    _sfxCache[SoundEffect.buttonTap] = _generateButtonTapWav();
    _sfxCache[SoundEffect.countdownTick] = _generateCountdownTickWav();
    _sfxCache[SoundEffect.countdownGo] = _generateCountdownGoWav();
    _sfxCache[SoundEffect.cardPlay] = _generateCardPlayWav();
    _sfxCache[SoundEffect.cardDraw] = _generateCardDrawWav();
    _sfxCache[SoundEffect.plusTwo] = _generatePlusTwoWav();
    _sfxCache[SoundEffect.plusFour] = _generatePlusFourWav();
    _sfxCache[SoundEffect.skip] = _generateSkipWav();
    _sfxCache[SoundEffect.reverse] = _generateReverseWav();
    _sfxCache[SoundEffect.wildColor] = _generateWildColorWav();
    _sfxCache[SoundEffect.unoCall] = _generateUnoCallWav();
    _sfxCache[SoundEffect.winCelebration] = _generateWinCelebrationWav();
    _sfxCache[SoundEffect.yourTurn] = _generateYourTurnWav();
    _sfxCache[SoundEffect.cardShuffle] = _generateCardShuffleWav();
    _sfxCache[SoundEffect.cardDeal] = _generateCardDealWav();
  }

  Future<void> _cachePresetBgmTracks() async {
    try {
      final tempDir = Directory.systemTemp.path;

      // Track 0: Lo-Fi Lounge
      final file0 = File('$tempDir/uno_bgm_track_0.wav');
      if (!file0.existsSync()) {
        await file0.writeAsBytes(_generateLofiBgmWav(), flush: true);
      }
      _presetTrackPaths[0] = file0.path;

      // Track 1: Sunset Calm
      final file1 = File('$tempDir/uno_bgm_track_1.wav');
      if (!file1.existsSync()) {
        await file1.writeAsBytes(_generateSunsetCalmWav(), flush: true);
      }
      _presetTrackPaths[1] = file1.path;

      // Track 2: Arcade Zen
      final file2 = File('$tempDir/uno_bgm_track_2.wav');
      if (!file2.existsSync()) {
        await file2.writeAsBytes(_generateArcadeZenWav(), flush: true);
      }
      _presetTrackPaths[2] = file2.path;
    } catch (_) {}
  }

  // --- Sound Effects Playback ---

  Future<void> playSfx(SoundEffect effect) async {
    if (!_isSfxEnabled) return;
    try {
      final bytes = _sfxCache[effect];
      if (bytes != null) {
        await _sfxPlayer.stop();
        await _sfxPlayer.play(BytesSource(bytes));
      }
    } catch (_) {}
  }

  Future<void> playButtonTap() async {
    await playSfx(SoundEffect.buttonTap);
  }

  Future<void> playYourTurn() async {
    await playSfx(SoundEffect.yourTurn);
  }

  Future<void> playCardShuffle() async {
    await playSfx(SoundEffect.cardShuffle);
  }

  Future<void> playCardDeal() async {
    await playSfx(SoundEffect.cardDeal);
  }

  Future<void> playCountdownTick() async {
    await playSfx(SoundEffect.countdownTick);
  }

  Future<void> playCountdownGo() async {
    await playSfx(SoundEffect.countdownGo);
  }

  // --- Background Music Playback ---

  Future<void> startBgm() async {
    if (!_isBgmEnabled) return;
    try {
      if (!_isInitialized) {
        await init();
      }

      if (_customBgmPath != null && File(_customBgmPath!).existsSync()) {
        await _bgmPlayer.play(DeviceFileSource(_customBgmPath!));
      } else {
        final trackPath = _presetTrackPaths[_selectedTrackIndex] ??
            _presetTrackPaths[0];
        if (trackPath != null && File(trackPath).existsSync()) {
          await _bgmPlayer.play(DeviceFileSource(trackPath));
        } else {
          // Fallback in-memory
          final wavBytes = _generateLofiBgmWav();
          await _bgmPlayer.play(BytesSource(wavBytes));
        }
      }
    } catch (_) {}
  }

  Future<void> pauseBgm() async {
    try {
      await _bgmPlayer.pause();
    } catch (_) {}
  }

  Future<void> resumeBgm() async {
    if (!_isBgmEnabled) return;
    try {
      await _bgmPlayer.resume();
    } catch (_) {}
  }

  Future<void> setBgmEnabled(bool enabled) async {
    _isBgmEnabled = enabled;
    if (enabled) {
      await startBgm();
    } else {
      await _bgmPlayer.stop();
    }
  }

  void setSfxEnabled(bool enabled) {
    _isSfxEnabled = enabled;
  }

  Future<void> setBgmVolume(double vol) async {
    _bgmVolume = vol.clamp(0.0, 1.0);
    await _bgmPlayer.setVolume(_bgmVolume);
  }

  void setSfxVolume(double vol) {
    _sfxVolume = vol.clamp(0.0, 1.0);
    _sfxPlayer.setVolume(_sfxVolume);
  }

  Future<void> selectPresetTrack(int index) async {
    _selectedTrackIndex = index.clamp(0, presetTrackNames.length - 1);
    _customBgmPath = null;
    _customBgmName = null;
    if (_isBgmEnabled) {
      await _bgmPlayer.stop();
      await startBgm();
    }
  }

  /// Allows user to pick any MP3/WAV/M4A file from phone storage
  Future<bool> pickCustomAudioFromStorage() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.audio,
      );

      if (files.isNotEmpty && files.first.path != null) {
        _customBgmPath = files.first.path;
        _customBgmName = files.first.name;
        _selectedTrackIndex = 99; // Flag for custom
        if (_isBgmEnabled) {
          await _bgmPlayer.stop();
          await _bgmPlayer.play(DeviceFileSource(_customBgmPath!));
        }
        return true;
      }
    } catch (_) {}
    return false;
  }

  // --- Procedural 16-bit PCM WAV Synthesizers ---

  static Uint8List _createWav(int sampleRate, List<int> samples) {
    final byteData = ByteData(44 + samples.length * 2);
    // RIFF header
    byteData.setUint8(0, 0x52); // R
    byteData.setUint8(1, 0x49); // I
    byteData.setUint8(2, 0x46); // F
    byteData.setUint8(3, 0x46); // F
    byteData.setUint32(4, 36 + samples.length * 2, Endian.little);
    byteData.setUint8(8, 0x57);  // W
    byteData.setUint8(9, 0x41);  // A
    byteData.setUint8(10, 0x56); // V
    byteData.setUint8(11, 0x45); // E
    // fmt subchunk
    byteData.setUint8(12, 0x66); // f
    byteData.setUint8(13, 0x6D); // m
    byteData.setUint8(14, 0x74); // t
    byteData.setUint8(15, 0x20); // ' '
    byteData.setUint32(16, 16, Endian.little); // subchunk1 size
    byteData.setUint16(20, 1, Endian.little);  // PCM format
    byteData.setUint16(22, 1, Endian.little);  // Mono
    byteData.setUint32(24, sampleRate, Endian.little);
    byteData.setUint32(28, sampleRate * 2, Endian.little); // Byte rate
    byteData.setUint16(32, 2, Endian.little); // Block align
    byteData.setUint16(34, 16, Endian.little); // Bits per sample
    // data subchunk
    byteData.setUint8(36, 0x64); // d
    byteData.setUint8(37, 0x61); // a
    byteData.setUint8(38, 0x74); // t
    byteData.setUint8(39, 0x61); // a
    byteData.setUint32(40, samples.length * 2, Endian.little);

    int offset = 44;
    for (final sample in samples) {
      byteData.setInt16(offset, sample.clamp(-32768, 32767), Endian.little);
      offset += 2;
    }
    return byteData.buffer.asUint8List();
  }

  // 1. Button Tap: Warm, crisp wooden click (35ms)
  static Uint8List _generateButtonTapWav() {
    const sampleRate = 22050;
    const duration = 0.035;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final decay = exp(-t * 90);
      final tone = sin(2 * pi * 850 * t);
      final val = (tone * decay * 26000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }


  // 2. Countdown Tick: Crisp clean pulse (80ms)
  static Uint8List _generateCountdownTickWav() {
    const sampleRate = 22050;
    const duration = 0.08;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final decay = exp(-t * 40);
      final tone = sin(2 * pi * 880 * t);
      final val = (tone * decay * 28000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // 3. Countdown Go: Bright fanfare double chime (250ms)
  static Uint8List _generateCountdownGoWav() {
    const sampleRate = 22050;
    const duration = 0.25;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final decay = exp(-t * 12);
      final tone = (sin(2 * pi * 1046.5 * t) + sin(2 * pi * 1567.98 * t) * 0.5);
      final val = (tone * decay * 28000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // 4. Card Play: Crisp table slap / snap (80ms)
  static Uint8List _generateCardPlayWav() {
    const sampleRate = 22050;
    const duration = 0.08;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];
    final random = Random(42);

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final decay = exp(-t * 60);
      final tone = sin(2 * pi * 800 * t) * 0.4;
      final noise = (random.nextDouble() * 2 - 1) * 0.6;
      final val = ((tone + noise) * decay * 28000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // 5. Card Draw: Soft airy swoosh (140ms)
  static Uint8List _generateCardDrawWav() {
    const sampleRate = 22050;
    const duration = 0.14;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];
    final random = Random(123);

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final env = sin(pi * t / duration);
      final freq = 600 + 800 * (t / duration);
      final tone = sin(2 * pi * freq * t) * 0.3;
      final noise = (random.nextDouble() * 2 - 1) * 0.7;
      final val = ((tone + noise) * env * 22000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // 6. Draw Two (+2): Urgent double warning chime (180ms)
  static Uint8List _generatePlusTwoWav() {
    const sampleRate = 22050;
    const duration = 0.22;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final freq = t < 0.10 ? 587.33 : 880.0;
      final tNote = t < 0.10 ? t : (t - 0.10);
      final tone = sin(2 * pi * freq * tNote) * exp(-tNote * 20);
      samples.add((tone * 26000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 7. Wild Draw Four (+4): Heavy dramatic impact drop (400ms)
  static Uint8List _generatePlusFourWav() {
    const sampleRate = 22050;
    const duration = 0.4;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final freq = 280 * exp(-t * 6) + 40;
      final tone = sin(2 * pi * freq * t) * exp(-t * 4);
      samples.add((tone * 30000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 8. Skip: Mechanical lock/latch click (120ms)
  static Uint8List _generateSkipWav() {
    const sampleRate = 22050;
    const duration = 0.12;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final tone = (sin(2 * pi * 1200 * t) + sin(2 * pi * 400 * t)) * exp(-t * 30);
      samples.add((tone * 25000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 9. Reverse: Swirling rewind pitch slide (220ms)
  static Uint8List _generateReverseWav() {
    const sampleRate = 22050;
    const duration = 0.22;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final freq = 400 + sin(2 * pi * 12 * t) * 300;
      final tone = sin(2 * pi * freq * t) * exp(-t * 8);
      samples.add((tone * 24000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 10. Wild Color: Sparkling arpeggio (C5 - E5 - G5 - C6)
  static Uint8List _generateWildColorWav() {
    const sampleRate = 22050;
    const duration = 0.35;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];
    final freqs = [523.25, 659.25, 783.99, 1046.50];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final noteIndex = ((t / duration) * freqs.length).floor().clamp(0, freqs.length - 1);
      final noteTime = t - (noteIndex * duration / freqs.length);
      final tone = sin(2 * pi * freqs[noteIndex] * noteTime) * exp(-noteTime * 18);
      samples.add((tone * 22000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 11. Uno Call: Bright urgent brass bell (320ms)
  static Uint8List _generateUnoCallWav() {
    const sampleRate = 22050;
    const duration = 0.32;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final tone = (sin(2 * pi * 880 * t) +
                    sin(2 * pi * 1760 * t) * 0.4 +
                    sin(2 * pi * 2640 * t) * 0.2) *
          exp(-t * 9);
      samples.add((tone * 26000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 12. Win Celebration: Fanfare triumph chords (850ms)
  static Uint8List _generateWinCelebrationWav() {
    const sampleRate = 22050;
    const duration = 0.85;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      double tone = 0;
      if (t < 0.2) {
        tone = sin(2 * pi * 523.25 * t); // C5
      } else if (t < 0.4) {
        tone = sin(2 * pi * 659.25 * (t - 0.2)); // E5
      } else if (t < 0.6) {
        tone = sin(2 * pi * 783.99 * (t - 0.4)); // G5
      } else {
        final tEnd = t - 0.6;
        tone = (sin(2 * pi * 1046.50 * tEnd) +
                sin(2 * pi * 1318.51 * tEnd) * 0.5) *
            exp(-tEnd * 4); // C6 chord
      }
      samples.add((tone * 25000).toInt());
    }
    return _createWav(sampleRate, samples);
  }

  // 13. Your Turn Chime: Soft pleasant two-note chime (220ms)
  static Uint8List _generateYourTurnWav() {
    const sampleRate = 22050;
    const duration = 0.22;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      double tone;
      double decay;
      if (t < 0.08) {
        decay = exp(-t * 22);
        tone = sin(2 * pi * 587.33 * t); // D5
      } else {
        final t2 = t - 0.08;
        decay = exp(-t2 * 14);
        tone = sin(2 * pi * 880.0 * t2); // A5
      }
      final val = (tone * decay * 26000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // 14. Card Deck Shuffle: Rhythmic riffle flutter noise with envelope
  static Uint8List _generateCardShuffleWav() {
    const sampleRate = 22050;
    const duration = 1.0;
    final totalSamples = (sampleRate * duration).toInt();
    final samples = List<int>.filled(totalSamples, 0);
    final random = Random(42);

    for (int i = 0; i < totalSamples; i++) {
      final t = i / sampleRate;
      final clickRate = 32.0 + 16.0 * sin(pi * t / duration);
      final phase = (t * clickRate) % 1.0;
      double val = 0.0;
      if (phase < 0.22) {
        val = (random.nextDouble() * 2.0 - 1.0) * (1.0 - phase / 0.22);
      }
      val += (random.nextDouble() * 0.25 - 0.125);
      final env = sin(pi * (i / totalSamples));
      samples[i] = (val * env * 24000).toInt().clamp(-32768, 32767);
    }
    return _createWav(sampleRate, samples);
  }

  // 15. Card Deal Snap: Crisp slide & snap click (70ms)
  static Uint8List _generateCardDealWav() {
    const sampleRate = 22050;
    const duration = 0.07;
    final totalSamples = (sampleRate * duration).toInt();
    final samples = List<int>.filled(totalSamples, 0);
    final random = Random(88);

    for (int i = 0; i < totalSamples; i++) {
      final t = i / sampleRate;
      final env = exp(-t * 65.0);
      final noise = (random.nextDouble() * 2.0 - 1.0) * 0.75;
      final tone = sin(2 * pi * 950 * t) * 0.25;
      samples[i] = ((noise + tone) * env * 25000).toInt().clamp(-32768, 32767);
    }
    return _createWav(sampleRate, samples);
  }

  // Track 0: Soft Ambient Lo-Fi Lounge (Fmaj7 -> Em7 -> Dm7 -> Cmaj7)
  static Uint8List _generateLofiBgmWav() {
    const sampleRate = 16000;
    const duration = 8.0;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    final chords = [
      [349.23, 440.0, 523.25, 659.25], // Fmaj7
      [329.63, 392.0, 493.88, 587.33], // Em7
      [293.66, 349.23, 440.0, 523.25], // Dm7
      [261.63, 329.63, 392.0, 493.88], // Cmaj7
    ];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final chordIndex = ((t / duration) * chords.length).floor().clamp(0, chords.length - 1);
      final chord = chords[chordIndex];
      final chordT = t % (duration / chords.length);

      final env = sin(pi * chordT / (duration / chords.length)) * 0.6;
      double chordTone = 0;
      for (final note in chord) {
        chordTone += sin(2 * pi * note * t) * 0.25;
      }
      final val = (chordTone * env * 14000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // Track 1: Peaceful Sunset Calm (C -> G -> Am -> F)
  static Uint8List _generateSunsetCalmWav() {
    const sampleRate = 16000;
    const duration = 8.0;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    final arpeggios = [
      [261.63, 329.63, 392.0, 523.25], // C major
      [196.00, 246.94, 293.66, 392.00], // G major
      [220.00, 261.63, 329.63, 440.00], // A minor
      [174.61, 220.00, 261.63, 349.23], // F major
    ];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final chordIdx = ((t / duration) * arpeggios.length).floor().clamp(0, arpeggios.length - 1);
      final notes = arpeggios[chordIdx];
      final noteIdx = (((t * 2) % 4)).floor().clamp(0, notes.length - 1);
      final noteFreq = notes[noteIdx];
      final noteT = (t * 2) % 1.0;

      final tone = sin(2 * pi * noteFreq * t) * exp(-noteT * 3.5);
      final val = (tone * 13000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  // Track 2: Cozy Arcade Zen (Warm melodic bell pulse)
  static Uint8List _generateArcadeZenWav() {
    const sampleRate = 16000;
    const duration = 8.0;
    final numSamples = (sampleRate * duration).toInt();
    final samples = <int>[];

    final melody = [440.0, 523.25, 659.25, 587.33, 440.0, 392.0, 440.0, 523.25];

    for (int i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final stepIdx = ((t / duration) * melody.length).floor().clamp(0, melody.length - 1);
      final freq = melody[stepIdx];
      final stepT = t % (duration / melody.length);

      final bell = (sin(2 * pi * freq * t) + sin(2 * pi * freq * 2 * t) * 0.3) *
          exp(-stepT * 5.0);
      final val = (bell * 12000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  void dispose() {
    _bgmPlayer.dispose();
    _sfxPlayer.dispose();
  }
}
