import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/services.dart';

import 'game_rules.dart';

/// Validated, immutable snapshot of the persisted player profile.
///
/// [PlayerProfile] holds the live static state used by the UI; this value
/// type carries the pure encode/decode/validation logic so it can be unit
/// tested without touching the filesystem or platform channels.
class PlayerProfileData {
  final String name;
  final int avatarIndex;
  final bool hasCustomProfile;
  final GameRules rules;

  const PlayerProfileData({
    required this.name,
    required this.avatarIndex,
    required this.hasCustomProfile,
    required this.rules,
  });

  static const String defaultName = 'Player';
  static const int maxNameLength = 64;
  static const int maxAvatarIndex = 999;

  static const GameRules defaultRules = GameRules(
    allowStacking: false, // Official UNO rules by default
    allowJumpIn: false,
    allow7_0: false,
    drawUntilMatch: false,
    officialChallengeRule: true,
    turnTimeoutSeconds: 30,
    targetScore: 0,
  );

  static const PlayerProfileData defaults = PlayerProfileData(
    name: defaultName,
    avatarIndex: 0,
    hasCustomProfile: false,
    rules: defaultRules,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'avatarIndex': avatarIndex,
    'rules': rules.toJson(),
  };

  String encode() => jsonEncode(toJson());

  /// Decodes and validates an already-parsed JSON value.
  ///
  /// Every field is type- and range-checked; anything missing or invalid
  /// falls back to its default instead of throwing, so a partially corrupt
  /// or hand-edited profile still loads with sane values. Throws
  /// [FormatException] only when [decoded] is not a JSON object at all
  /// (the caller treats that as a corrupt file).
  factory PlayerProfileData.fromDecodedJson(Object? decoded) {
    if (decoded is! Map) {
      throw const FormatException('Profile JSON is not an object');
    }
    final data = decoded.map((k, v) => MapEntry(k.toString(), v));

    var name = defaultName;
    var hasCustomProfile = false;
    final rawName = data['name'];
    if (rawName is String && rawName.trim().isNotEmpty) {
      var clean = rawName.trim();
      if (clean.length > maxNameLength) {
        clean = clean.substring(0, maxNameLength).trim();
      }
      if (clean.isNotEmpty) {
        name = clean;
        hasCustomProfile = true;
      }
    }

    var avatarIndex = 0;
    final rawAvatar = data['avatarIndex'];
    if (rawAvatar is num && rawAvatar.isFinite) {
      avatarIndex = rawAvatar.toInt().clamp(0, maxAvatarIndex);
    }

    return PlayerProfileData(
      name: name,
      avatarIndex: avatarIndex,
      hasCustomProfile: hasCustomProfile,
      rules: _validatedRules(data['rules']),
    );
  }

  /// Parses [content] as JSON and validates it. Throws [FormatException]
  /// on malformed JSON or a non-object document.
  factory PlayerProfileData.decode(String content) =>
      PlayerProfileData.fromDecodedJson(jsonDecode(content));

  static const List<String> _boolRuleKeys = [
    'allowStacking',
    'drawUntilMatch',
    'allow7_0',
    'allowJumpIn',
    'skipBounce',
    'pureWildFour',
    'mercyRule',
    'doublePlay',
    'superStack',
    'quickBlitz',
    'safeUno',
    'reverseDeflection',
    'forcePlayDrawn',
    'monopolyColor',
    'officialChallengeRule',
  ];

  /// Sanitizes the nested rules map before handing it to
  /// [GameRules.fromJson] (which casts and would throw on wrong types):
  /// only known keys with the right type survive, numeric fields are
  /// clamped to sane ranges, everything else uses the rule defaults.
  static GameRules _validatedRules(Object? raw) {
    if (raw is! Map) return defaultRules;
    final clean = <String, dynamic>{};
    for (final key in _boolRuleKeys) {
      final value = raw[key];
      if (value is bool) clean[key] = value;
    }
    final timeout = raw['turnTimeoutSeconds'];
    if (timeout is num && timeout.isFinite) {
      clean['turnTimeoutSeconds'] = timeout.toInt().clamp(0, 300);
    }
    final target = raw['targetScore'];
    if (target is num && target.isFinite) {
      clean['targetScore'] = target.toInt().clamp(0, 100000);
    }
    return GameRules.fromJson(clean);
  }
}

/// Live player profile (name, avatar, saved house rules), persisted as
/// `uno_player_profile.json` in the app files directory.
///
/// The directory is resolved through the native hardware channel
/// (`getAppFilesDir`); on desktop/tests, or if the channel is unavailable,
/// it falls back to `$HOME/.uno_game` and then the system temp directory.
/// A profile left in a legacy hardcoded Android path by older builds is
/// migrated (copied) into the resolved directory on first load.
class PlayerProfile {
  static const String _logTag = 'PlayerProfile';
  static const String fileName = 'uno_player_profile.json';

  static const MethodChannel _hardwareChannel = MethodChannel(
    'com.unomaster.uno_game/hardware',
  );

  /// Hardcoded locations used by older builds, checked for migration when
  /// the resolved app files directory has no profile yet.
  static const List<String> legacyDirectoryPaths = [
    '/data/user/0/com.unomaster.uno_game/files',
    '/data/data/com.unomaster.uno_game/files',
  ];

  static String _name = PlayerProfileData.defaultName;
  static int _avatarIndex = 0;
  static bool _isLoaded = false;
  static bool _hasCustomProfile = false;
  static GameRules _savedRules = PlayerProfileData.defaultRules;
  static Future<void>? _loadFuture;
  static Directory? _resolvedDirectory;

  static String get name => _name;
  static int get avatarIndex => _avatarIndex;
  static bool get hasCustomProfile => _hasCustomProfile;
  static GameRules get savedRules => _savedRules;

  static void _log(String message, {Object? error, int level = 800}) {
    developer.log(message, name: _logTag, level: level, error: error);
  }

  /// Resets the static state. For tests only.
  static void debugReset() {
    _name = PlayerProfileData.defaultName;
    _avatarIndex = 0;
    _isLoaded = false;
    _hasCustomProfile = false;
    _savedRules = PlayerProfileData.defaultRules;
    _loadFuture = null;
    _resolvedDirectory = null;
  }

  static Future<Directory> _resolveDirectory() async {
    final cached = _resolvedDirectory;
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
    _resolvedDirectory = dir;
    return dir;
  }

  /// Loads the profile once; concurrent and repeat calls share the result.
  ///
  /// [directory] and [legacyDirectories] are injectable for tests; when
  /// omitted the app files directory and the legacy Android paths are used.
  static Future<void> load({
    Directory? directory,
    List<Directory>? legacyDirectories,
  }) {
    if (_isLoaded) return Future.value();
    return _loadFuture ??= _load(
      directory: directory,
      legacyDirectories: legacyDirectories,
    ).whenComplete(() => _loadFuture = null);
  }

  static Future<void> _load({
    Directory? directory,
    List<Directory>? legacyDirectories,
  }) async {
    try {
      final dir = directory ?? await _resolveDirectory();
      var file = File('${dir.path}/$fileName');

      if (!await file.exists()) {
        final migrated = await _migrateLegacyProfile(
          target: file,
          legacyDirectories:
              legacyDirectories ??
              legacyDirectoryPaths.map(Directory.new).toList(),
        );
        if (migrated != null) file = migrated;
      }

      if (!await file.exists()) {
        _log('No profile file at ${file.path}; using defaults', level: 500);
        _apply(PlayerProfileData.defaults);
        _isLoaded = true;
        return;
      }

      final content = await file.readAsString();
      try {
        _apply(PlayerProfileData.decode(content));
        _log('Loaded profile from ${file.path}', level: 500);
      } on FormatException catch (e) {
        _log(
          'Corrupt profile at ${file.path}; falling back to defaults',
          error: e,
          level: 900,
        );
        await _keepCorruptCopy(file);
        _apply(PlayerProfileData.defaults);
      }
      _isLoaded = true;
    } catch (e, stack) {
      // Unexpected I/O failure: log and leave _isLoaded false so a later
      // load() call can retry instead of pinning the defaults forever.
      developer.log(
        'Failed to load profile',
        name: _logTag,
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }
  }

  static void _apply(PlayerProfileData data) {
    _name = data.name;
    _avatarIndex = data.avatarIndex;
    _hasCustomProfile = data.hasCustomProfile;
    _savedRules = data.rules;
  }

  /// If a legacy profile exists and the target does not, copies it to the
  /// target (creating the directory) and returns the target file. If the
  /// copy fails, returns the legacy file so it can still be read in place.
  /// Returns null when no legacy profile exists.
  static Future<File?> _migrateLegacyProfile({
    required File target,
    required List<Directory> legacyDirectories,
  }) async {
    for (final legacyDir in legacyDirectories) {
      final legacyFile = File('${legacyDir.path}/$fileName');
      if (legacyFile.path == target.path) continue;
      try {
        if (!await legacyFile.exists()) continue;
      } catch (e) {
        _log('Cannot stat legacy profile ${legacyFile.path}', error: e);
        continue;
      }
      try {
        await target.parent.create(recursive: true);
        await legacyFile.copy(target.path);
        _log('Migrated profile ${legacyFile.path} -> ${target.path}');
        return target;
      } catch (e) {
        _log(
          'Profile migration copy failed; reading legacy file in place',
          error: e,
          level: 900,
        );
        return legacyFile;
      }
    }
    return null;
  }

  static Future<void> _keepCorruptCopy(File file) async {
    try {
      await file.copy('${file.path}.bak');
      _log('Kept corrupt profile copy at ${file.path}.bak');
    } catch (e) {
      _log('Could not keep corrupt profile copy', error: e, level: 900);
    }
  }

  static Future<void> save(
    String newName, {
    int? avatar,
    GameRules? rules,
    Directory? directory,
  }) async {
    final clean = newName.trim();
    if (clean.isNotEmpty) {
      _name = clean.length > PlayerProfileData.maxNameLength
          ? clean.substring(0, PlayerProfileData.maxNameLength).trim()
          : clean;
      _hasCustomProfile = true;
    }
    if (avatar != null) {
      _avatarIndex = avatar.clamp(0, PlayerProfileData.maxAvatarIndex);
    }
    if (rules != null) {
      _savedRules = rules;
    }
    await _persist(directory: directory);
  }

  static Future<void> saveRules(GameRules rules, {Directory? directory}) async {
    _savedRules = rules;
    await _persist(directory: directory);
  }

  static Future<void> _persist({Directory? directory}) async {
    try {
      final dir = directory ?? await _resolveDirectory();
      await dir.create(recursive: true);
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(
        PlayerProfileData(
          name: _name,
          avatarIndex: _avatarIndex,
          hasCustomProfile: _hasCustomProfile,
          rules: _savedRules,
        ).encode(),
        flush: true,
      );
    } catch (e, stack) {
      // Callers fire-and-forget save(); never throw, but never stay silent.
      developer.log(
        'Failed to save profile',
        name: _logTag,
        level: 1000,
        error: e,
        stackTrace: stack,
      );
    }
  }
}
