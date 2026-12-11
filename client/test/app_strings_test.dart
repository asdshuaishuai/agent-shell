import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every locale defines every key with non-empty text', () {
    final english = AppStrings.values['en']!;
    expect(english, isNotEmpty);
    for (final language in ['zh', 'zh_Hant']) {
      final values = AppStrings.values[language];
      expect(values, isNotNull, reason: 'missing locale table: $language');
      expect(
        values!.keys.toSet(),
        english.keys.toSet(),
        reason: '$language must define exactly the English key set',
      );
      for (final entry in values.entries) {
        expect(
          entry.value.trim(),
          isNotEmpty,
          reason: '$language:${entry.key} must not be empty',
        );
      }
    }
  });

  test('placeholders match the English source for every locale', () {
    final placeholder = RegExp(r'\{(\w+)\}');
    Set<String> names(String value) =>
        placeholder.allMatches(value).map((match) => match.group(1)!).toSet();

    for (final entry in AppStrings.values['en']!.entries) {
      final expected = names(entry.value);
      for (final language in ['zh', 'zh_Hant']) {
        expect(
          names(AppStrings.values[language]![entry.key]!),
          expected,
          reason: '$language:${entry.key} placeholder mismatch',
        );
      }
    }
  });

  test('agent page copy stays protocol-neutral and uses full names', () {
    const keys = [
      'acp.starting',
      'acp.connectedSystem',
      'acp.errorMissingConfig',
      'acp.errorLocalNotFound',
      'acp.errorUnsupported',
      'acp.errorNotConnected',
      'acp.errorBridgeToken',
      'acp.updateToken',
      'acp.demoName',
    ];
    for (final values in AppStrings.values.values) {
      for (final key in keys) {
        expect(
          values[key]!.toUpperCase(),
          isNot(contains('ACP')),
          reason: '$key must not mention ACP',
        );
      }
      expect(values['addStep.title'], contains('StepCode'));
      expect(values['local.mcodeName'], 'MiniMax Code');
      expect(values['local.dshName'], 'DeepSeek Harness');
    }
  });

  test(
    'home connection copy names agents, not the protocol or a short name',
    () {
      const keys = [
        'home.subtitleEmpty',
        'home.emptyBody',
        'home.menuAcpRemote',
        'home.menuAcpLocal',
        'home.chooseDsh',
        'home.dshLocal',
        'home.dshRemoteAcp',
        'home.addAcpTitle',
        'home.addAcpRemote',
        'home.addAcpLocal',
        'home.addAcpLocalHint',
        'home.noLocalAcpTitle',
        'home.localAcpFailed',
        'home.selectLocalAcp',
        'home.addAcpAppTitle',
        'home.localAcp',
        'addAcp.title',
        'addAcp.url',
        'local.nodeMissing',
      ];
      final shortName = RegExp(r'\bdsh\b', caseSensitive: false);
      for (final language in AppStrings.values.keys) {
        final values = AppStrings.values[language]!;
        for (final key in keys) {
          final text = values[key]!;
          expect(
            text.toUpperCase(),
            isNot(contains('ACP')),
            reason: '$language:$key names the protocol instead of an agent',
          );
          expect(
            shortName.hasMatch(text),
            isFalse,
            reason: '$language:$key uses a short name for DeepSeek Harness',
          );
        }
        expect(values['home.menuAcpRemote']!.toLowerCase(), contains('agent'));
        expect(values['home.menuAcpLocal']!.toLowerCase(), contains('agent'));
      }
    },
  );

  test('locale resolution maps scripts and regions', () {
    expect(AppStrings.forLocale(const Locale('zh')).language, 'zh');
    expect(AppStrings.forLocale(const Locale('zh', 'TW')).language, 'zh_Hant');
    expect(
      AppStrings.forLocale(
        const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ).language,
      'zh_Hant',
    );
    expect(AppStrings.forLocale(const Locale('en', 'US')).language, 'en');
  });
}
