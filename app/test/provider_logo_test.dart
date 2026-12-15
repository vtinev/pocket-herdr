import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketdevdesk/data/wire/agent.dart';
import 'package:pocketdevdesk/ui/shell/provider_logo.dart';

void main() {
  test('every_agent_kind_has_a_logo_file', () {
    for (final k in AgentKind.values) {
      final path = ProviderLogo.assetFor(k);
      expect(File(path).existsSync(), isTrue, reason: '$k -> $path');
      expect(File(path).readAsStringSync(), contains('<path'), reason: path);
    }
  });

  test('each_provider_has_its_own_mark', () {
    expect(
      ProviderLogo.assetFor(AgentKind.claude),
      isNot(ProviderLogo.assetFor(AgentKind.codex)),
    );
    expect(
      ProviderLogo.assetFor(AgentKind.agy),
      isNot(ProviderLogo.assetFor(AgentKind.other)),
    );
  });
}
