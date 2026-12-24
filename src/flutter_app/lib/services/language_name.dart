// "English" for "en" (v2.18 Item 6). ComicInfo and the server hold the ISO
// code; the issue pages show the name, as the Desktop Reader's does. A code
// with no name here is shown as it is.
const _names = {
  'ar': 'Arabic', 'bg': 'Bulgarian', 'ca': 'Catalan', 'cs': 'Czech',
  'da': 'Danish', 'de': 'German', 'el': 'Greek', 'en': 'English',
  'es': 'Spanish', 'fi': 'Finnish', 'fr': 'French', 'he': 'Hebrew',
  'hi': 'Hindi', 'hr': 'Croatian', 'hu': 'Hungarian', 'id': 'Indonesian',
  'it': 'Italian', 'ja': 'Japanese', 'ko': 'Korean', 'nl': 'Dutch',
  'no': 'Norwegian', 'pl': 'Polish', 'pt': 'Portuguese', 'ro': 'Romanian',
  'ru': 'Russian', 'sk': 'Slovak', 'sl': 'Slovenian', 'sr': 'Serbian',
  'sv': 'Swedish', 'th': 'Thai', 'tr': 'Turkish', 'uk': 'Ukrainian',
  'vi': 'Vietnamese', 'zh': 'Chinese',
};

String languageName(String code) {
  final c = code.trim();
  final base = c.toLowerCase().split(RegExp('[-_]')).first;
  return _names[base] ?? c;
}
