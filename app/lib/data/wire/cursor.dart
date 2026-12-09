/// A position in an agent's session log. Opaque to the app: hand it back to pocketd.
class Cursor {
  const Cursor({required this.file, required this.offset});

  factory Cursor.fromJson(Map<String, Object?> json) =>
      Cursor(file: json['file']! as String, offset: json['offset']! as int);

  final String file;
  final int offset;

  Map<String, Object?> toJson() => {'file': file, 'offset': offset};

  @override
  bool operator ==(Object other) =>
      other is Cursor && other.file == file && other.offset == offset;

  @override
  int get hashCode => Object.hash(file, offset);
}
