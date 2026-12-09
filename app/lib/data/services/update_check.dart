import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'cache_store.dart';

/// A published release: its version and where to get the APK.
class Release {
  const Release({
    required this.version,
    required this.apkUrl,
    required this.pageUrl,
  });

  final String version;
  final String? apkUrl;
  final String pageUrl;
}

abstract interface class ReleaseSource {
  Future<Release> latest();
}

/// The repository's latest GitHub release: one anonymous request, nothing about the
/// person sent.
class GithubReleases implements ReleaseSource {
  const GithubReleases();

  static final _url = Uri.parse(
    'https://api.github.com/repos/vtinev/pocket-herdr/releases/latest',
  );

  @override
  Future<Release> latest() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(_url);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'pocket-herdr');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw HttpException('GitHub answered ${res.statusCode}');
      }
      final j = jsonDecode(body) as Map<String, Object?>;
      final apk = [
        for (final a in j['assets'] as List? ?? const [])
          if (a is Map && '${a['name']}'.endsWith('.apk'))
            a['browser_download_url'] as String,
      ].firstOrNull;
      return Release(
        version: '${j['tag_name']}'.replaceFirst(RegExp('^v'), ''),
        apkUrl: apk,
        pageUrl: j['html_url'] as String,
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// Whether a newer release is out: asked at most once a day, or when the person asks.
class UpdateChecker extends ChangeNotifier {
  UpdateChecker({
    required this.source,
    required this.prefs,
    required this.current,
    this.clock = DateTime.now,
  });

  final ReleaseSource source;
  final PrefStore prefs;
  final String current;
  final DateTime Function() clock;

  static const every = Duration(days: 1);
  static const _key = 'update.checked_at';

  Release? available;

  /// Why the last check failed; null after a good one.
  String? failed;
  bool checking = false;
  DateTime? checkedAt;

  Future<void> check({bool force = false}) async {
    if (checking) return;
    final now = clock();
    checkedAt ??= DateTime.tryParse(await prefs.read(_key) ?? '');
    if (!force && checkedAt != null && now.difference(checkedAt!) < every) {
      return;
    }
    checking = true;
    notifyListeners();
    try {
      final r = await source.latest();
      available = newer(r.version, current) ? r : null;
      failed = null;
    } on Object catch (e) {
      failed = e is HttpException ? e.message : "Couldn't reach GitHub.";
    } finally {
      checking = false;
      checkedAt = now;
      notifyListeners();
    }
    await prefs.write(_key, now.toIso8601String());
  }
}

/// `a` is a higher `x.y.z` than `b`, compared as numbers.
bool newer(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('-').first.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}
