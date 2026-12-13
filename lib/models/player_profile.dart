import 'dart:convert';
import 'dart:io';
import 'game_rules.dart';

class PlayerProfile {
  static String _name = 'Player';
  static int _avatarIndex = 0;
  static bool _isLoaded = false;
  static bool _hasCustomProfile = false;
  static GameRules _savedRules = const GameRules(
    allowStacking: false, // Official UNO rules by default
    allowJumpIn: false,
    allow7_0: false,
    drawUntilMatch: false,
    officialChallengeRule: true,
    turnTimeoutSeconds: 30,
    targetScore: 0,
  );

  static String get name => _name;
  static int get avatarIndex => _avatarIndex;
  static bool get hasCustomProfile => _hasCustomProfile;
  static GameRules get savedRules => _savedRules;

  static File get _profileFile {
    try {
      final appFiles = Directory('/data/user/0/com.unomaster.uno_game/files');
      if (appFiles.existsSync()) {
        return File('${appFiles.path}/uno_player_profile.json');
      }
      final fallbackDir = Directory('/data/data/com.unomaster.uno_game/files');
      if (fallbackDir.existsSync()) {
        return File('${fallbackDir.path}/uno_player_profile.json');
      }
    } catch (_) {}
    return File('${Directory.systemTemp.path}/uno_player_profile.json');
  }

  static Future<void> load() async {
    if (_isLoaded) return;
    try {
      if (await _profileFile.exists()) {
        final content = await _profileFile.readAsString();
        final data = jsonDecode(content) as Map<String, dynamic>;
        if (data['name'] != null &&
            (data['name'] as String).trim().isNotEmpty) {
          _name = (data['name'] as String).trim();
          _hasCustomProfile = true;
        }
        if (data['avatarIndex'] != null) {
          _avatarIndex = (data['avatarIndex'] as int);
        }
        if (data['rules'] != null && data['rules'] is Map<String, dynamic>) {
          _savedRules = GameRules.fromJson(data['rules'] as Map<String, dynamic>);
        }
      }
      _isLoaded = true;
    } catch (_) {}
  }

  static Future<void> save(String newName, {int? avatar, GameRules? rules}) async {
    final clean = newName.trim();
    if (clean.isNotEmpty) {
      _name = clean;
      _hasCustomProfile = true;
    }
    if (avatar != null) {
      _avatarIndex = avatar;
    }
    if (rules != null) {
      _savedRules = rules;
    }
    try {
      await _profileFile.writeAsString(jsonEncode({
        'name': _name,
        'avatarIndex': _avatarIndex,
        'rules': _savedRules.toJson(),
      }));
    } catch (_) {}
  }

  static Future<void> saveRules(GameRules rules) async {
    _savedRules = rules;
    try {
      await _profileFile.writeAsString(jsonEncode({
        'name': _name,
        'avatarIndex': _avatarIndex,
        'rules': _savedRules.toJson(),
      }));
    } catch (_) {}
  }
}
