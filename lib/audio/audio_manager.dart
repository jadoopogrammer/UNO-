import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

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

/// Persisted audio settings, stored as JSON in the app files directory
/// (`uno_audio_settings.json`).
///
/// Pure encode/decode/validation lives here so it can be unit tested
/// without instantiating [AudioManager] or any platform player.
class AudioSettings {
  final bool bgmEnabled;
  final bool sfxEnabled;
  final double bgmVolume;
  final double sfxVolume;

  /// Absolute path of the user-picked BGM file, or null for a preset.
  final String? customTrackPath;

  /// Display title of the custom track (original file name).
  final String? customTrackTitle;

  /// Preset track index, or [AudioManager.customTrackIndex] when a custom
  /// track is selected.
  final int selectedTrackIndex;

  const AudioSettings({
    this.bgmEnabled = true,
    this.sfxEnabled = true,
    this.bgmVolume = 0.35,
    this.sfxVolume = 0.75,
    this.customTrackPath,
    this.customTrackTitle,
    this.selectedTrackIndex = 0,
  });

  static const AudioSettings defaults = AudioSettings();

  AudioSettings copyWith({
    bool? bgmEnabled,
    bool? sfxEnabled,
    double? bgmVolume,
    double? sfxVolume,
    String? customTrackPath,
    String? customTrackTitle,
    int? selectedTrackIndex,
    bool clearCustomTrack = false,
  }) {
    return AudioSettings(
      bgmEnabled: bgmEnabled ?? this.bgmEnabled,
      sfxEnabled: sfxEnabled ?? this.sfxEnabled,
      bgmVolume: bgmVolume ?? this.bgmVolume,
      sfxVolume: sfxVolume ?? this.sfxVolume,
      customTrackPath: clearCustomTrack
          ? null
          : (customTrackPath ?? this.customTrackPath),
      customTrackTitle: clearCustomTrack
          ? null
          : (customTrackTitle ?? this.customTrackTitle),
      selectedTrackIndex: selectedTrackIndex ?? this.selectedTrackIndex,
    );
  }

  Map<String, dynamic> toJson() => {
    'bgmEnabled': bgmEnabled,
    'sfxEnabled': sfxEnabled,
    'bgmVolume': bgmVolume,
    'sfxVolume': sfxVolume,
    'customTrackPath': customTrackPath,
    'customTrackTitle': customTrackTitle,
    'selectedTrackIndex': selectedTrackIndex,
  };

  String encode() => jsonEncode(toJson());

  /// Validates an already-parsed JSON value: wrong types and out-of-range
  /// numbers fall back to defaults / clamps instead of throwing. Throws
  /// [FormatException] only when [decoded] is not a JSON object.
  factory AudioSettings.fromDecodedJson(Object? decoded) {
    if (decoded is! Map) {
      throw const FormatException('Audio settings JSON is not an object');
    }
    final data = decoded.map((k, v) => MapEntry(k.toString(), v));

    bool boolOr(Object? value, bool fallback) =>
        value is bool ? value : fallback;
    double volumeOr(Object? value, double fallback) =>
        (value is num && value.isFinite)
        ? value.toDouble().clamp(0.0, 1.0)
        : fallback;
    String? stringOrNull(Object? value) =>
        (value is String && value.trim().isNotEmpty) ? value : null;

    final customPath = stringOrNull(data['customTrackPath']);
    var trackIndex = 0;
    final rawIndex = data['selectedTrackIndex'];
    if (rawIndex is num && rawIndex.isFinite) {
      trackIndex = rawIndex.toInt();
      final isPreset =
          trackIndex >= 0 && trackIndex < AudioManager.presetTrackNames.length;
      if (!isPreset && trackIndex != AudioManager.customTrackIndex) {
        trackIndex = 0;
      }
    }
    // A custom selection without a path (or vice versa) is inconsistent;
    // normalize to the preset the index points at, else preset 0.
    if (trackIndex == AudioManager.customTrackIndex && customPath == null) {
      trackIndex = 0;
    }

    return AudioSettings(
      bgmEnabled: boolOr(data['bgmEnabled'], defaults.bgmEnabled),
      sfxEnabled: boolOr(data['sfxEnabled'], defaults.sfxEnabled),
      bgmVolume: volumeOr(data['bgmVolume'], defaults.bgmVolume),
      sfxVolume: volumeOr(data['sfxVolume'], defaults.sfxVolume),
      customTrackPath: customPath,
      customTrackTitle: customPath == null
          ? null
          : stringOrNull(data['customTrackTitle']),
      selectedTrackIndex: trackIndex,
    );
  }

  /// Parses [content] as JSON and validates it. Throws [FormatException]
  /// on malformed JSON or a non-object document.
  factory AudioSettings.decode(String content) =>
      AudioSettings.fromDecodedJson(jsonDecode(content));

  /// Reads settings from [file]; returns null when the file does not exist.
  /// Throws on unreadable/corrupt content so the caller can log it.
  static Future<AudioSettings?> readFromFile(File file) async {
    if (!await file.exists()) return null;
    return AudioSettings.decode(await file.readAsString());
  }

  Future<void> writeToFile(File file) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(encode(), flush: true);
  }
}

class AudioManager {
  static final AudioManager _instance = AudioManager._internal();
  factory AudioManager() => _instance;
  AudioManager._internal();

  static const String _logTag = 'AudioManager';
  static const String settingsFileName = 'uno_audio_settings.json';

  /// [selectedTrackIndex] value meaning "the custom track is selected".
  static const int customTrackIndex = 99;

  static const MethodChannel _hardwareChannel = MethodChannel(
    'com.unomaster.uno_game/hardware',
  );

  final AudioPlayer _bgmPlayer = AudioPlayer();

  /// Round-robin SFX pool: rapid/overlapping effects (card play + UNO call
  /// + turn chime) no longer stop each other on a single player.
  static const int sfxPoolSize = 4;
  final List<AudioPlayer> _sfxPool = List.generate(
    sfxPoolSize,
    (_) => AudioPlayer(),
  );
  int _sfxPoolCursor = 0;

  bool _isBgmEnabled = AudioSettings.defaults.bgmEnabled;
  bool _isSfxEnabled = AudioSettings.defaults.sfxEnabled;
  double _bgmVolume = AudioSettings.defaults.bgmVolume;
  double _sfxVolume = AudioSettings.defaults.sfxVolume;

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
    if (_selectedTrackIndex >= 0 &&
        _selectedTrackIndex < presetTrackNames.length) {
      return presetTrackNames[_selectedTrackIndex];
    }
    return presetTrackNames[0];
  }

  final Map<SoundEffect, Uint8List> _sfxCache = {};
  final Map<int, String> _presetTrackPaths = {};

  bool _isInitialized = false;
  Future<void>? _initFuture;
  bool _settingsLoaded = false;
  Directory? _resolvedSettingsDirectory;
  Timer? _saveDebounce;

  /// Injectable settings directory for tests; when set it wins over the
  /// native app files directory.
  Directory? settingsDirectoryOverride;

  static void _log(String message, {Object? error, int level = 800}) {
    developer.log(message, name: _logTag, level: level, error: error);
  }

  AudioSettings get currentSettings => AudioSettings(
    bgmEnabled: _isBgmEnabled,
    sfxEnabled: _isSfxEnabled,
    bgmVolume: _bgmVolume,
    sfxVolume: _sfxVolume,
    customTrackPath: _customBgmPath,
    customTrackTitle: _customBgmName,
    selectedTrackIndex: _selectedTrackIndex,
  );

  /// Initializes players, loads persisted settings, and synthesizes the
  /// SFX/BGM caches.
  ///
  /// [_isInitialized] becomes true only after initialization succeeds.
  /// Failures are logged and swallowed (callers fire-and-forget this), and
  /// the next [init] call retries. Concurrent calls share one attempt.
  Future<void> init() {
    if (_isInitialized) return Future.value();
    return _initFuture ??= _doInit().whenComplete(() => _initFuture = null);
  }

  Future<void> _doInit() async {
    try {
      // Settings first so player volumes start at the persisted values.
      // Best-effort: a corrupt/unreadable settings file logs and falls
      // back to defaults rather than blocking audio entirely.
      await loadSettings();

      await _bgmPlayer.setReleaseMode(ReleaseMode.loop);
      await _bgmPlayer.setVolume(_bgmVolume);
      for (final player in _sfxPool) {
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setVolume(_sfxVolume);
      }

      // 1. Generate SFX cache
      _generateSoundEffects();

      // 2. Generate and write built-in BGM audio tracks to disk
      // (best-effort; startBgm has an in-memory fallback).
      await _cachePresetBgmTracks();

      _isInitialized = true;
      _log('Initialized (bgm=$_isBgmEnabled, sfx=$_isSfxEnabled)', level: 500);
    } catch (e, stack) {
      _isInitialized = false;
      developer.log(
        'Initialization failed; will retry on next init()',
        name: _logTag,
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }
  }

  // --- Settings persistence ---

  Future<Directory> _settingsDirectory() async {
    final override = settingsDirectoryOverride;
    if (override != null) return override;
    final cached = _resolvedSettingsDirectory;
    if (cached != null) return cached;
    Directory? dir;
    try {
      final path = await _hardwareChannel.invokeMethod<String>(
        'getAppFilesDir',
      );
      if (path != null && path.isNotEmpty) dir = Directory(path);
    } catch (e) {
      // MissingPluginException on desktop/tests, PlatformException on
      // Android if the native side fails: fall through to the fallback.
      _log('getAppFilesDir unavailable, using fallback dir', error: e);
    }
    if (dir == null) {
      final home = Platform.environment['HOME'];
      dir = (home != null && home.isNotEmpty)
          ? Directory('$home/.uno_game')
          : Directory.systemTemp;
    }
    _resolvedSettingsDirectory = dir;
    return dir;
  }

  /// Loads persisted settings (called by [init]; safe to call directly).
  /// A custom track whose file no longer exists is cleared, logged, and
  /// playback falls back to the built-in preset.
  Future<void> loadSettings({Directory? directory}) async {
    try {
      final dir = directory ?? await _settingsDirectory();
      final file = File('${dir.path}/$settingsFileName');
      final settings = await AudioSettings.readFromFile(file);
      if (settings == null) {
        _log('No audio settings at ${file.path}; using defaults', level: 500);
        _settingsLoaded = true;
        return;
      }
      _applySettings(settings);
      _settingsLoaded = true;
      _log('Loaded audio settings from ${file.path}', level: 500);

      if (_customBgmPath != null && !File(_customBgmPath!).existsSync()) {
        _log(
          'Custom BGM file missing ($_customBgmPath); '
          'clearing it and falling back to built-in track',
          level: 900,
        );
        _customBgmPath = null;
        _customBgmName = null;
        if (_selectedTrackIndex == customTrackIndex) {
          _selectedTrackIndex = 0;
        }
        _scheduleSave();
      }
    } catch (e, stack) {
      // Corrupt JSON / unreadable file: keep current (default) values.
      // Mark loaded so later user changes still persist over the bad file.
      _settingsLoaded = true;
      developer.log(
        'Failed to load audio settings; using defaults',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    }
  }

  void _applySettings(AudioSettings settings) {
    _isBgmEnabled = settings.bgmEnabled;
    _isSfxEnabled = settings.sfxEnabled;
    _bgmVolume = settings.bgmVolume;
    _sfxVolume = settings.sfxVolume;
    _customBgmPath = settings.customTrackPath;
    _customBgmName = settings.customTrackTitle;
    _selectedTrackIndex = settings.selectedTrackIndex;
  }

  /// Persists the current settings immediately. Errors are logged, never
  /// thrown (setters fire-and-forget this via the debounce).
  Future<void> saveSettings({Directory? directory}) async {
    try {
      final dir = directory ?? await _settingsDirectory();
      await currentSettings.writeToFile(File('${dir.path}/$settingsFileName'));
    } catch (e, stack) {
      developer.log(
        'Failed to save audio settings',
        name: _logTag,
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }
  }

  /// Debounced save after a settings change. Skipped until settings have
  /// been loaded once, so an early toggle cannot overwrite the persisted
  /// file before [loadSettings] has read it.
  void _scheduleSave() {
    if (!_settingsLoaded) {
      _log('Settings not loaded yet; deferring save', level: 500);
      return;
    }
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 300), () {
      unawaited(saveSettings());
    });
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
    } catch (e, stack) {
      // Not fatal: startBgm falls back to in-memory playback.
      developer.log(
        'Failed to cache preset BGM tracks',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    }
  }

  // --- Sound Effects Playback ---

  Future<void> playSfx(SoundEffect effect) async {
    if (!_isSfxEnabled) return;
    try {
      final bytes = _sfxCache[effect];
      if (bytes == null) {
        _log('SFX $effect not cached (init pending/failed)', level: 500);
        return;
      }
      // Next pool player round-robin; no stop(), so overlapping effects
      // ring out instead of cutting each other off. Reusing a player that
      // is still playing restarts it, which only happens after 4 rapid
      // effects.
      final player = _sfxPool[_sfxPoolCursor];
      _sfxPoolCursor = (_sfxPoolCursor + 1) % _sfxPool.length;
      await player.play(BytesSource(bytes), volume: _sfxVolume);
    } catch (e) {
      _log('Failed to play SFX $effect', error: e, level: 900);
    }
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
      if (!_isBgmEnabled) return; // Disabled while init was in flight.

      if (_customBgmPath != null && File(_customBgmPath!).existsSync()) {
        await _bgmPlayer.play(DeviceFileSource(_customBgmPath!));
      } else {
        if (_customBgmPath != null) {
          _log(
            'Custom BGM file missing ($_customBgmPath); '
            'playing built-in track',
            level: 900,
          );
        }
        final trackPath =
            _presetTrackPaths[_selectedTrackIndex] ?? _presetTrackPaths[0];
        if (trackPath != null && File(trackPath).existsSync()) {
          await _bgmPlayer.play(DeviceFileSource(trackPath));
        } else {
          // Fallback in-memory
          final wavBytes = _generateLofiBgmWav();
          await _bgmPlayer.play(BytesSource(wavBytes));
        }
      }
    } catch (e, stack) {
      developer.log(
        'Failed to start BGM',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<void> pauseBgm() async {
    try {
      await _bgmPlayer.pause();
    } catch (e) {
      _log('Failed to pause BGM', error: e, level: 900);
    }
  }

  Future<void> resumeBgm() async {
    if (!_isBgmEnabled) return;
    try {
      await _bgmPlayer.resume();
    } catch (e) {
      _log('Failed to resume BGM', error: e, level: 900);
    }
  }

  Future<void> setBgmEnabled(bool enabled) async {
    _isBgmEnabled = enabled;
    _scheduleSave();
    if (enabled) {
      await startBgm();
    } else {
      try {
        await _bgmPlayer.stop();
      } catch (e) {
        _log('Failed to stop BGM', error: e, level: 900);
      }
    }
  }

  void setSfxEnabled(bool enabled) {
    _isSfxEnabled = enabled;
    _scheduleSave();
  }

  Future<void> setBgmVolume(double vol) async {
    _bgmVolume = vol.clamp(0.0, 1.0);
    _scheduleSave();
    try {
      await _bgmPlayer.setVolume(_bgmVolume);
    } catch (e) {
      _log('Failed to set BGM volume', error: e, level: 900);
    }
  }

  void setSfxVolume(double vol) {
    _sfxVolume = vol.clamp(0.0, 1.0);
    _scheduleSave();
    for (final player in _sfxPool) {
      unawaited(
        player.setVolume(_sfxVolume).catchError((Object e) {
          _log('Failed to set SFX volume', error: e, level: 900);
        }),
      );
    }
  }

  Future<void> selectPresetTrack(int index) async {
    _selectedTrackIndex = index.clamp(0, presetTrackNames.length - 1);
    _customBgmPath = null;
    _customBgmName = null;
    _scheduleSave();
    if (_isBgmEnabled) {
      try {
        await _bgmPlayer.stop();
      } catch (e) {
        _log('Failed to stop BGM before track switch', error: e, level: 900);
      }
      await startBgm();
    }
  }

  /// Allows user to pick any MP3/WAV/M4A file from phone storage.
  ///
  /// The picked file is copied into the app files directory when possible:
  /// file_picker typically returns a cache copy the OS may clear, which
  /// would make the persisted custom-track path dangle. If the copy fails,
  /// the original path is kept (and the missing-file fallback on load
  /// covers it disappearing later).
  Future<bool> pickCustomAudioFromStorage() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.audio);

      if (files.isNotEmpty && files.first.path != null) {
        final pickedPath = files.first.path!;
        _customBgmPath = await _copyCustomTrackIntoAppDir(pickedPath);
        _customBgmName = files.first.name;
        _selectedTrackIndex = customTrackIndex;
        _scheduleSave();
        if (_isBgmEnabled) {
          await _bgmPlayer.stop();
          await _bgmPlayer.play(DeviceFileSource(_customBgmPath!));
        }
        return true;
      }
    } catch (e, stack) {
      developer.log(
        'Failed to pick custom audio',
        name: _logTag,
        level: 900,
        error: e,
        stackTrace: stack,
      );
    }
    return false;
  }

  Future<String> _copyCustomTrackIntoAppDir(String sourcePath) async {
    try {
      final dir = await _settingsDirectory();
      await dir.create(recursive: true);
      final dot = sourcePath.lastIndexOf('.');
      final candidate = dot >= 0 ? sourcePath.substring(dot) : '';
      final ext =
          (candidate.length <= 6 &&
              !candidate.contains('/') &&
              !candidate.contains(r'\'))
          ? candidate
          : '';
      final dest = File('${dir.path}/uno_custom_bgm$ext');
      if (dest.path == sourcePath) return sourcePath;
      await File(sourcePath).copy(dest.path);
      _log('Copied custom BGM into app files: ${dest.path}', level: 500);
      return dest.path;
    } catch (e) {
      _log(
        'Could not copy custom BGM into app files; keeping picked path',
        error: e,
        level: 900,
      );
      return sourcePath;
    }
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
    byteData.setUint8(8, 0x57); // W
    byteData.setUint8(9, 0x41); // A
    byteData.setUint8(10, 0x56); // V
    byteData.setUint8(11, 0x45); // E
    // fmt subchunk
    byteData.setUint8(12, 0x66); // f
    byteData.setUint8(13, 0x6D); // m
    byteData.setUint8(14, 0x74); // t
    byteData.setUint8(15, 0x20); // ' '
    byteData.setUint32(16, 16, Endian.little); // subchunk1 size
    byteData.setUint16(20, 1, Endian.little); // PCM format
    byteData.setUint16(22, 1, Endian.little); // Mono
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
      final tone =
          (sin(2 * pi * 1200 * t) + sin(2 * pi * 400 * t)) * exp(-t * 30);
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
      final noteIndex = ((t / duration) * freqs.length).floor().clamp(
        0,
        freqs.length - 1,
      );
      final noteTime = t - (noteIndex * duration / freqs.length);
      final tone =
          sin(2 * pi * freqs[noteIndex] * noteTime) * exp(-noteTime * 18);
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
      final tone =
          (sin(2 * pi * 880 * t) +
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
        tone =
            (sin(2 * pi * 1046.50 * tEnd) +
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
      final chordIndex = ((t / duration) * chords.length).floor().clamp(
        0,
        chords.length - 1,
      );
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
      final chordIdx = ((t / duration) * arpeggios.length).floor().clamp(
        0,
        arpeggios.length - 1,
      );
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
      final stepIdx = ((t / duration) * melody.length).floor().clamp(
        0,
        melody.length - 1,
      );
      final freq = melody[stepIdx];
      final stepT = t % (duration / melody.length);

      final bell =
          (sin(2 * pi * freq * t) + sin(2 * pi * freq * 2 * t) * 0.3) *
          exp(-stepT * 5.0);
      final val = (bell * 12000).toInt();
      samples.add(val);
    }
    return _createWav(sampleRate, samples);
  }

  /// Releases all players (BGM + SFX pool) and cancels any pending
  /// settings save. The singleton's players cannot be reused afterwards,
  /// so this is for app teardown/tests, not routine screen disposal.
  void dispose() {
    _saveDebounce?.cancel();
    _saveDebounce = null;
    _isInitialized = false;
    unawaited(
      _bgmPlayer.dispose().catchError((Object e) {
        _log('Failed to dispose BGM player', error: e, level: 900);
      }),
    );
    for (final player in _sfxPool) {
      unawaited(
        player.dispose().catchError((Object e) {
          _log('Failed to dispose SFX player', error: e, level: 900);
        }),
      );
    }
  }
}
