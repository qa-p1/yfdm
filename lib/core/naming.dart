/// File and folder names from a pattern such as `{artist} - {title}`.
library;

class NameParts {
  const NameParts({
    required this.title,
    this.uploader,
    this.artist,
    this.site,
    this.date,
    this.quality,
    this.playlist,
    this.number,
    this.count,
    this.id,
  });
  final String title;
  final String? uploader;
  final String? artist;
  final String? site;

  /// 20261222
  final String? date;
  final String? quality;
  final String? playlist;
  final int? number;
  final int? count;
  final String? id;
}

/// The words a pattern may use, with what they stand for.
const nameWords = {
  'title': 'Title',
  'uploader': 'Channel or account',
  'artist': 'Artist',
  'site': 'Site',
  'date': 'Upload date',
  'quality': 'Quality',
  'playlist': 'Playlist',
  'number': 'Number in the playlist',
  'id': 'Site\'s own id',
};

/// Fills in [pattern]. A word with no value disappears together with the
/// separator next to it, so `{artist} - {title}` becomes just the title.
String fillName(String pattern, NameParts p) {
  final digits = '${p.count ?? 0}'.length;
  final d = p.date;
  final values = {
    'title': p.title,
    'uploader': p.uploader,
    'artist': p.artist ?? p.uploader,
    'site': p.site,
    'date': d != null && d.length == 8
        ? '${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6)}'
        : d,
    'quality': p.quality,
    'playlist': p.playlist,
    'number': p.number == null
        ? null
        : '${p.number}'.padLeft(digits < 2 ? 2 : digits, '0'),
    'id': p.id,
  };
  const gone = '\u0000';
  var s = pattern.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
    if (!values.containsKey(m[1])) return m[0]!;
    final v = values[m[1]]?.trim() ?? '';
    // A slash in a title must not make a folder.
    return v.isEmpty ? gone : v.replaceAll(RegExp(r'[/\\]'), '-');
  });
  s = s
      .replaceAll(RegExp('[(\\[]$gone[)\\]]'), '')
      .replaceAll(RegExp('$gone\\s*[-_.,|~]*\\s*'), '')
      .replaceAll(RegExp(r'\s*[-_,|~]+\s*$'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  return s.isEmpty ? p.title : s;
}

/// "Artist - Topic" is how YouTube names music channels.
String cleanUploader(String s) => s.replaceFirst(RegExp(r'\s+- Topic$'), '');
