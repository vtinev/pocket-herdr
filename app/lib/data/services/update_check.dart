import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'cache_store.dart';

/// A published release: its version, where to get the APK and its checksum, and
/// its notes as release-please wrote them.
class Release {
  const Release({
    required this.version,
    required this.apkUrl,
    required this.pageUrl,
    this.sumsUrl,
    this.notes = '',
  });

  final String version;
  final String? apkUrl;
  final String pageUrl;
  final String? sumsUrl;
  final String notes;
}

abstract interface class ReleaseSource {
  Future<Release> latest();

  /// The release of one version, for its notes after an update.
  Future<Release> forVersion(String version);
}

/// One part of the notes: what's new, what's fixed, what's faster.
class NoteSection {
  const NoteSection(this.title, this.items);
  final String title;
  final List<String> items;
}

/// The person-facing parts of release-please notes, without commit links or
/// scopes. Sections nobody notices (docs, build) are left out.
List<NoteSection> parseNotes(String body) {
  const titles = {'Features': 'New', 'Fixes': 'Fixed', 'Performance': 'Faster'};
  final out = <NoteSection>[];
  List<String>? items;
  for (final raw in body.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('### ')) {
      final t = titles[line.substring(4).trim()];
      items = t == null ? null : <String>[];
      if (t != null) out.add(NoteSection(t, items!));
    } else if (items != null && line.startsWith('* ')) {
      var text = line
          .substring(2)
          .replaceAll(RegExp(r'\s*\(\[[0-9a-f]{7,}\]\([^)]*\)\)'), '')
          .replaceFirst(RegExp(r'^\*\*[^*]+:\*\*\s*'), '')
          .trim();
      if (text.isEmpty) continue;
      text = text[0].toUpperCase() + text.substring(1);
      items.add(text);
    }
  }
  return [
    for (final s in out)
      if (s.items.isNotEmpty) s,
  ];
}

/// The repository's latest GitHub release: one anonymous request, nothing about the
/// person sent.
class GithubReleases implements ReleaseSource {
  const GithubReleases({this.api = _api, this.timeout = _timeout});

  static const _api =
      'https://api.github.com/repos/vtinev/pocketdevdesk/releases';
  static const _timeout = Duration(seconds: 15);

  /// Where the releases are asked for; a local server in tests.
  final String api;

  /// How long the answer, and then its body, may take before the check gives up.
  final Duration timeout;

  @override
  Future<Release> latest() => _get(Uri.parse('$api/latest'));

  @override
  Future<Release> forVersion(String version) =>
      _get(Uri.parse('$api/tags/v${Uri.encodeComponent(version)}'));

  // Network and decoding stay off the UI isolate.
  Future<Release> _get(Uri url) {
    final timeout = this.timeout;
    return Isolate.run(() => _fetch(url, timeout));
  }

  static Future<Release> _fetch(Uri url, Duration timeout) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(url);
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'pocketdevdesk');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode != 200) {
        throw HttpException('GitHub answered ${res.statusCode}');
      }
      final j = jsonDecode(body) as Map<String, Object?>;
      String? asset(bool Function(String) match) => [
        for (final a in j['assets'] as List? ?? const [])
          if (a is Map && match('${a['name']}'))
            a['browser_download_url'] as String,
      ].firstOrNull;
      return Release(
        version: '${j['tag_name']}'.replaceFirst(RegExp('^v'), ''),
        apkUrl: asset((n) => n.endsWith('.apk')),
        sumsUrl: asset((n) => n == 'SHA256SUMS'),
        pageUrl: j['html_url'] as String,
        notes: j['body'] as String? ?? '',
      );
    } finally {
      // Also on a timeout: the request in flight goes with it.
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

  static const _seenKey = 'update.seen_version';

  /// The release this app just updated to, once: null on a first install, when
  /// nothing changed, or after it was shown. A failed lookup tries again next
  /// launch.
  Future<Release?> whatsNew() async {
    final seen = await prefs.read(_seenKey);
    if (seen == null) {
      await prefs.write(_seenKey, current);
      return null;
    }
    if (!newer(current, seen)) return null;
    try {
      final r = await source.forVersion(current);
      await prefs.write(_seenKey, current);
      return parseNotes(r.notes).isEmpty ? null : r;
    } on Object {
      return null;
    }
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
