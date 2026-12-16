import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

class SharedItem {
  const SharedItem({
    required this.name,
    required this.mime,
    required this.path,
    required this.size,
  });

  final String name, mime, path;
  final int size;

  factory SharedItem.fromJson(Map<String, Object?> j) => SharedItem(
    name: _str(j['name']),
    mime: _str(j['mime']),
    path: _str(j['path']),
    size: j['size'] is num ? (j['size'] as num).toInt() : 0,
  );
}

/// An item the phone refused to copy, and why.
class Rejected {
  const Rejected({required this.name, required this.reason});

  final String name, reason;

  factory Rejected.fromJson(Map<String, Object?> j) =>
      Rejected(name: _str(j['name']), reason: _str(j['reason']));
}

class ShareReceipt {
  const ShareReceipt({
    required this.id,
    this.text = '',
    this.items = const [],
    this.rejected = const [],
  });

  final String id;

  /// '' when none.
  final String text;
  final List<SharedItem> items;
  final List<Rejected> rejected;

  bool get isEmpty => text.trim().isEmpty && items.isEmpty;

  /// Tolerant: a missing field is empty, a malformed item is left out.
  factory ShareReceipt.fromJson(Map<String, Object?> j) => ShareReceipt(
    id: _str(j['id']),
    text: _str(j['text']),
    items: _maps(j['items']).map(SharedItem.fromJson).toList(),
    rejected: _maps(j['rejected']).map(Rejected.fromJson).toList(),
  );
}

String _str(Object? v) => v is String ? v : '';

Iterable<Map<String, Object?>> _maps(Object? v) => v is List
    ? v.whereType<Map>().map((m) => m.cast<String, Object?>())
    : const [];

/// The words for what a share could not bring, for one toast; null when nothing.
String? notAddedText(List<Rejected> r) => switch (r.length) {
  0 => null,
  1 => 'Not added: ${r[0].name} (${r[0].reason})',
  _ => 'Not added: ${r.length} items (${r[0].reason})',
};

/// Where shares wait: what [IncomingShare] offers, faked in tests.
abstract interface class ShareSource {
  Stream<void> get changes;
  Future<List<ShareReceipt>> pending();
  Future<void> acknowledge(String id);
}

/// Text and files shared into the app from other apps, staged on the phone until a chat
/// takes them or the person discards them. Never sends anything and never opens a URL.
class IncomingShare implements ShareSource {
  IncomingShare([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('dev.pocketdevdesk/share') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _changes.add(null);
    });
  }

  final MethodChannel _channel;
  final _changes = StreamController<void>.broadcast();

  /// Native says the staged shares changed (a share arrived while the app runs).
  @override
  Stream<void> get changes => _changes.stream;

  /// The shares waiting, oldest first. The disk on the native side is the truth.
  @override
  Future<List<ShareReceipt>> pending() async {
    final String? raw;
    try {
      raw = await _channel.invokeMethod<String>('pending');
    } on MissingPluginException {
      return const [];
    }
    if (raw == null) return const [];
    final Object? list;
    try {
      list = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    final seen = <String>{};
    return [
      for (final m in _maps(list))
        if (_str(m['id']).isNotEmpty && seen.add(_str(m['id'])))
          ShareReceipt.fromJson(m),
    ];
  }

  /// Deletes the staged copies of [id].
  @override
  Future<void> acknowledge(String id) async {
    try {
      await _channel.invokeMethod<void>('acknowledge', {'id': id});
    } on MissingPluginException {
      // Nothing staged without the native side.
    }
  }
}
