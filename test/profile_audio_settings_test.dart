import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/audio/audio_manager.dart';
import 'package:uno_game/models/game_rules.dart';
import 'package:uno_game/models/player_profile.dart';

void main() {
  group('PlayerProfileData encode/decode', () {
    test('round-trips name, avatar and rules', () {
      const data = PlayerProfileData(
        name: 'Muhammad',
        avatarIndex: 3,
        hasCustomProfile: true,
        rules: GameRules(
          allowStacking: true,
          allowJumpIn: true,
          turnTimeoutSeconds: 45,
          targetScore: 500,
        ),
      );

      final decoded = PlayerProfileData.decode(data.encode());

      expect(decoded.name, 'Muhammad');
      expect(decoded.avatarIndex, 3);
      expect(decoded.hasCustomProfile, isTrue);
      expect(decoded.rules.allowStacking, isTrue);
      expect(decoded.rules.allowJumpIn, isTrue);
      expect(decoded.rules.turnTimeoutSeconds, 45);
      expect(decoded.rules.targetScore, 500);
      // Untouched rules keep their defaults.
      expect(decoded.rules.officialChallengeRule, isTrue);
      expect(decoded.rules.mercyRule, isFalse);
    });

    test('validates field types and ranges instead of throwing', () {
      final decoded = PlayerProfileData.fromDecodedJson({
        'name': 42, // wrong type
        'avatarIndex': -7, // out of range
        'rules': {
          'allowStacking': 'yes', // wrong type -> default
          'mercyRule': true,
          'turnTimeoutSeconds': 99999, // clamped
          'targetScore': -50, // clamped
          'unknownRule': true, // dropped
        },
      });

      expect(decoded.name, PlayerProfileData.defaultName);
      expect(decoded.hasCustomProfile, isFalse);
      expect(decoded.avatarIndex, 0);
      expect(decoded.rules.allowStacking, isFalse);
      expect(decoded.rules.mercyRule, isTrue);
      expect(decoded.rules.turnTimeoutSeconds, 300);
      expect(decoded.rules.targetScore, 0);
    });

    test('trims and caps the name, accepts numeric avatar', () {
      final decoded = PlayerProfileData.fromDecodedJson({
        'name': '  ${'A' * 200}  ',
        'avatarIndex': 2.9,
      });

      expect(decoded.name.length, PlayerProfileData.maxNameLength);
      expect(decoded.hasCustomProfile, isTrue);
      expect(decoded.avatarIndex, 2);
    });

    test('missing fields fall back to defaults', () {
      final decoded = PlayerProfileData.fromDecodedJson(<String, dynamic>{});

      expect(decoded.name, PlayerProfileData.defaultName);
      expect(decoded.avatarIndex, 0);
      expect(decoded.hasCustomProfile, isFalse);
      expect(
        decoded.rules.turnTimeoutSeconds,
        PlayerProfileData.defaultRules.turnTimeoutSeconds,
      );
    });

    test('non-object JSON is corrupt', () {
      expect(() => PlayerProfileData.decode('[1,2,3]'), throwsFormatException);
      expect(
        () => PlayerProfileData.decode('not json at all'),
        throwsFormatException,
      );
    });
  });

  group('PlayerProfile file persistence', () {
    late Directory dir;
    late Directory legacyDir;

    setUp(() async {
      PlayerProfile.debugReset();
      dir = await Directory.systemTemp.createTemp('uno_profile_test_');
      legacyDir = await Directory.systemTemp.createTemp('uno_legacy_test_');
    });

    tearDown(() async {
      PlayerProfile.debugReset();
      if (await dir.exists()) await dir.delete(recursive: true);
      if (await legacyDir.exists()) await legacyDir.delete(recursive: true);
    });

    test('save then load round-trips through a temp directory', () async {
      await PlayerProfile.save(
        '  Ayesha  ',
        avatar: 2,
        rules: const GameRules(allow7_0: true, targetScore: 200),
        directory: dir,
      );

      PlayerProfile.debugReset();
      await PlayerProfile.load(directory: dir, legacyDirectories: const []);

      expect(PlayerProfile.name, 'Ayesha');
      expect(PlayerProfile.avatarIndex, 2);
      expect(PlayerProfile.hasCustomProfile, isTrue);
      expect(PlayerProfile.savedRules.allow7_0, isTrue);
      expect(PlayerProfile.savedRules.targetScore, 200);
    });

    test('corrupt file falls back to defaults and keeps a .bak copy', () async {
      final file = File('${dir.path}/${PlayerProfile.fileName}');
      await file.writeAsString('{broken json');

      await PlayerProfile.load(directory: dir, legacyDirectories: const []);

      expect(PlayerProfile.name, PlayerProfileData.defaultName);
      expect(PlayerProfile.hasCustomProfile, isFalse);
      final bak = File('${file.path}.bak');
      expect(await bak.exists(), isTrue);
      expect(await bak.readAsString(), '{broken json');
    });

    test('migrates a legacy profile into the resolved directory', () async {
      final legacyFile = File('${legacyDir.path}/${PlayerProfile.fileName}');
      await legacyFile.writeAsString(
        jsonEncode({'name': 'Legacy Player', 'avatarIndex': 1}),
      );

      await PlayerProfile.load(directory: dir, legacyDirectories: [legacyDir]);

      expect(PlayerProfile.name, 'Legacy Player');
      expect(PlayerProfile.avatarIndex, 1);
      // Copied to the new location for future loads/saves.
      final migrated = File('${dir.path}/${PlayerProfile.fileName}');
      expect(await migrated.exists(), isTrue);
      expect(await migrated.readAsString(), await legacyFile.readAsString());
    });

    test('existing profile wins over a legacy one', () async {
      await File('${dir.path}/${PlayerProfile.fileName}')
          .writeAsString(jsonEncode({'name': 'Current'}));
      await File('${legacyDir.path}/${PlayerProfile.fileName}')
          .writeAsString(jsonEncode({'name': 'Legacy'}));

      await PlayerProfile.load(directory: dir, legacyDirectories: [legacyDir]);

      expect(PlayerProfile.name, 'Current');
    });

    test('no profile anywhere loads defaults', () async {
      await PlayerProfile.load(directory: dir, legacyDirectories: [legacyDir]);

      expect(PlayerProfile.name, PlayerProfileData.defaultName);
      expect(PlayerProfile.hasCustomProfile, isFalse);
    });
  });

  group('AudioSettings encode/decode', () {
    test('round-trips all persisted fields', () {
      const settings = AudioSettings(
        bgmEnabled: false,
        sfxEnabled: true,
        bgmVolume: 0.6,
        sfxVolume: 0.25,
        customTrackPath: '/data/files/uno_custom_bgm.mp3',
        customTrackTitle: 'my song.mp3',
        selectedTrackIndex: AudioManager.customTrackIndex,
      );

      final decoded = AudioSettings.decode(settings.encode());

      expect(decoded.bgmEnabled, isFalse);
      expect(decoded.sfxEnabled, isTrue);
      expect(decoded.bgmVolume, 0.6);
      expect(decoded.sfxVolume, 0.25);
      expect(decoded.customTrackPath, '/data/files/uno_custom_bgm.mp3');
      expect(decoded.customTrackTitle, 'my song.mp3');
      expect(decoded.selectedTrackIndex, AudioManager.customTrackIndex);
    });

    test('validates types, clamps volumes, fixes inconsistent selection', () {
      final decoded = AudioSettings.fromDecodedJson({
        'bgmEnabled': 'yes', // wrong type -> default true
        'sfxEnabled': false,
        'bgmVolume': 7.5, // clamped to 1
        'sfxVolume': -2, // clamped to 0
        'customTrackPath': '', // empty -> null
        'customTrackTitle': 'orphan title',
        'selectedTrackIndex': AudioManager.customTrackIndex, // no path
      });

      expect(decoded.bgmEnabled, isTrue);
      expect(decoded.sfxEnabled, isFalse);
      expect(decoded.bgmVolume, 1.0);
      expect(decoded.sfxVolume, 0.0);
      expect(decoded.customTrackPath, isNull);
      expect(decoded.customTrackTitle, isNull);
      expect(decoded.selectedTrackIndex, 0);
    });

    test('out-of-range preset index falls back to preset 0', () {
      final decoded = AudioSettings.fromDecodedJson({'selectedTrackIndex': 42});
      expect(decoded.selectedTrackIndex, 0);

      final valid = AudioSettings.fromDecodedJson({'selectedTrackIndex': 2});
      expect(valid.selectedTrackIndex, 2);
    });

    test('missing fields fall back to defaults', () {
      final decoded = AudioSettings.fromDecodedJson(<String, dynamic>{});

      expect(decoded.bgmEnabled, AudioSettings.defaults.bgmEnabled);
      expect(decoded.sfxEnabled, AudioSettings.defaults.sfxEnabled);
      expect(decoded.bgmVolume, AudioSettings.defaults.bgmVolume);
      expect(decoded.sfxVolume, AudioSettings.defaults.sfxVolume);
      expect(decoded.customTrackPath, isNull);
      expect(decoded.selectedTrackIndex, 0);
    });

    test('non-object JSON is corrupt', () {
      expect(() => AudioSettings.decode('"hello"'), throwsFormatException);
      expect(() => AudioSettings.decode('{oops'), throwsFormatException);
    });

    test('file write/read round-trips; missing file reads as null', () async {
      final dir = await Directory.systemTemp.createTemp('uno_audio_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/${AudioManager.settingsFileName}');

      expect(await AudioSettings.readFromFile(file), isNull);

      const settings = AudioSettings(bgmVolume: 0.5, selectedTrackIndex: 1);
      await settings.writeToFile(file);

      final read = await AudioSettings.readFromFile(file);
      expect(read, isNotNull);
      expect(read!.bgmVolume, 0.5);
      expect(read.selectedTrackIndex, 1);
      expect(read.sfxVolume, AudioSettings.defaults.sfxVolume);
    });
  });
}
