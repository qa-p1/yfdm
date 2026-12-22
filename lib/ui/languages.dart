/// Languages offered for subtitles when there is no link to read them from.
const languages = {
  'en': 'English',
  'hi': 'Hindi',
  'es': 'Spanish',
  'pt': 'Portuguese',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'nl': 'Dutch',
  'ru': 'Russian',
  'uk': 'Ukrainian',
  'pl': 'Polish',
  'tr': 'Turkish',
  'ar': 'Arabic',
  'fa': 'Persian',
  'he': 'Hebrew',
  'ur': 'Urdu',
  'pa': 'Punjabi',
  'bn': 'Bengali',
  'gu': 'Gujarati',
  'mr': 'Marathi',
  'ta': 'Tamil',
  'te': 'Telugu',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
  'id': 'Indonesian',
  'ms': 'Malay',
  'th': 'Thai',
  'vi': 'Vietnamese',
  'sv': 'Swedish',
  'no': 'Norwegian',
  'da': 'Danish',
  'fi': 'Finnish',
  'cs': 'Czech',
  'el': 'Greek',
  'hu': 'Hungarian',
  'ro': 'Romanian',
};

/// "German" for `de`, `de-DE` or `~de`.
String languageName(String code) {
  final auto = code.startsWith('~');
  final c = auto ? code.substring(1) : code;
  final name = languages[c] ?? languages[c.split('-').first] ?? c;
  return auto ? '$name (automatic)' : name;
}
