/// Shared utilities for normalizing and cross-checking identity fields
/// (16-digit NIK / Nomor KK and full names) against Indonesian document OCR text.
library document_identity_matcher;

/// Normalizes [raw] to a 16-digit numeric string, or returns null if the
/// extracted digits do not have length 16.
String? normalizeDigits16(String? raw) {
  if (raw == null) return null;
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  return digits.length == 16 ? digits : null;
}

String? _extractNormalized16(String candidate,
    {required bool normalizeLookalikes}) {
  if (!normalizeLookalikes) {
    return normalizeDigits16(candidate);
  }
  final compact = candidate.replaceAll(RegExp(r'[\s.\-:]'), '');
  if (compact.length != 16) return null;
  final realDigits = RegExp(r'\d').allMatches(compact).length;
  if (realDigits < 12) return null;
  final mapped = compact
      .replaceAll('O', '0')
      .replaceAll('o', '0')
      .replaceAll('D', '0')
      .replaceAll('I', '1')
      .replaceAll('l', '1')
      .replaceAll('|', '1')
      .replaceAll('S', '5')
      .replaceAll('s', '5')
      .replaceAll('B', '8')
      .replaceAll('Z', '2')
      .replaceAll('z', '2')
      .replaceAll('G', '6');
  return RegExp(r'^\d{16}$').hasMatch(mapped) ? mapped : null;
}

int _hammingDistance16(String a, String b) {
  int diff = 0;
  for (int i = 0; i < 16; i++) {
    if (a.codeUnitAt(i) != b.codeUnitAt(i)) diff++;
  }
  return diff;
}

/// Checks whether an exact 16-digit [expectedDigits] sequence appears inside
/// [rawText] (or inside [additionalCandidates]), ignoring spaces/dashes within
/// a line while rejecting matches equal to [excludedDigits] (such as Nomor KK).
///
/// When [normalizeOcrLookalikes] is true, digit-dominant 16-char tokens with
/// common OCR confusions (`O->0`, `I/l->1`, `B->8`, `S->5`) are also matched
/// against [expectedDigits].
///
/// When [allowSingleDigitBlurInPrefix] is true (use ONLY when Nomor KK and
/// full Name already matched!), tolerates at most 1 misread digit in indices
/// `0..14` (keeping the final serial digit `15` exact) to rescue compressed
/// table JPEG artifacts.
bool containsExactDigits16InDocument(
  String expectedDigits,
  String rawText, {
  String? excludedDigits,
  Iterable<String?> additionalCandidates = const [],
  bool normalizeOcrLookalikes = false,
  bool allowSingleDigitBlurInPrefix = false,
}) {
  final normalizedExpected = normalizeDigits16(expectedDigits);
  if (normalizedExpected == null) return false;

  final normalizedExcluded = normalizeDigits16(excludedDigits);

  bool matchesCandidate(String candidate) {
    if (candidate == normalizedExcluded) return false;
    if (candidate == normalizedExpected) return true;
    if (allowSingleDigitBlurInPrefix &&
        candidate.codeUnitAt(15) == normalizedExpected.codeUnitAt(15) &&
        _hammingDistance16(candidate, normalizedExpected) <= 1) {
      return true;
    }
    return false;
  }

  for (final candidate in additionalCandidates) {
    final norm = candidate == null
        ? null
        : _extractNormalized16(candidate,
            normalizeLookalikes: normalizeOcrLookalikes);
    if (norm != null && matchesCandidate(norm)) {
      return true;
    }
  }

  // Check raw contiguous 16-digit tokens first.
  final tokenMatches = RegExp(r'(?<!\d)\d{16}(?!\d)').allMatches(rawText);
  for (final m in tokenMatches) {
    if (matchesCandidate(m.group(0)!)) {
      return true;
    }
  }

  // Check each line after stripping whitespace/separators around digit groups
  // (handles OCR inserting spaces like "3171 2345 6789 0123").
  for (final line in rawText.split('\n')) {
    final collapsedLine = line.replaceAll(RegExp(r'[\s.\-:]'), '');
    final lineMatches =
        RegExp(r'(?<!\d)\d{16}(?!\d)').allMatches(collapsedLine);
    for (final m in lineMatches) {
      if (matchesCandidate(m.group(0)!)) {
        return true;
      }
    }

    if (normalizeOcrLookalikes) {
      // Check individual whitespace-separated tokens and small consecutive
      // token windows (for spaced/hyphenated NIKs like "32O1 0112 10O8 000l")
      // without letting preceding text words consume leading digits.
      final rawTokens =
          line.split(RegExp(r'[\s.\-:]+')).where((t) => t.isNotEmpty).toList();
      for (int start = 0; start < rawTokens.length; start++) {
        final buf = StringBuffer();
        for (int end = start;
            end < rawTokens.length && end < start + 5;
            end++) {
          buf.write(rawTokens[end]);
          final combined = buf.toString();
          if (combined.length > 16) break;
          if (combined.length == 16) {
            final val =
                _extractNormalized16(combined, normalizeLookalikes: true);
            if (val != null && matchesCandidate(val)) {
              return true;
            }
          }
        }
      }
    }
  }

  return false;
}

/// Normalizes an Indonesian person name to clean uppercase alphanumeric words.
List<String> tokenizeNormalizedName(String raw) {
  final cleaned = raw
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return const [];
  return cleaned.split(' ').where((w) => w.isNotEmpty).toList();
}

String _normalizeOcrNameLookalikes(String word) {
  return word
      .replaceAll('0', 'O')
      .replaceAll('1', 'I')
      .replaceAll('5', 'S')
      .replaceAll('8', 'B')
      .replaceAll('4', 'A');
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;

  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);

  for (int i = 0; i < a.length; i++) {
    curr[0] = i + 1;
    for (int j = 0; j < b.length; j++) {
      final cost = a[i] == b[j] ? 0 : 1;
      final del = prev[j + 1] + 1;
      final ins = curr[j] + 1;
      final sub = prev[j] + cost;
      curr[j + 1] =
          del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

const Set<String> _indonesianTitleTokens = {
  'DRS',
  'DRG',
  'DR',
  'IR',
  'PROF',
  'HJ',
  'H',
  'KH',
  'UST',
  'ST',
  'SE',
  'SH',
  'SI',
  'SS',
  'SP',
  'SPD',
  'MPD',
  'MKES',
  'MSI',
  'SKOM',
  'MKOM',
  'SAP',
  'MAP',
  'SAG',
  'MAG',
  'AMD',
  'KEP',
  'NERS',
  'FARM',
  'APT',
  'SOS',
  'KOM',
  'HUM',
  'PSI',
  'MSC',
  'MBA',
  'PHD',
};

const Set<String> _dottedDegreePairs = {
  'S KOM',
  'S PD',
  'S E',
  'S H',
  'S T',
  'S I',
  'S S',
  'S P',
  'S SOS',
  'S PSI',
  'S AG',
  'S AP',
  'S HUM',
  'S FARM',
  'S KEP',
  'M PD',
  'M KOM',
  'M KES',
  'M SI',
  'M AP',
  'M AG',
  'M SC',
  'M BA',
  'A MD',
  'PH D',
};

List<String> _stripTitlesIfSafe(List<String> tokens) {
  final List<String> stripped = [];
  for (int i = 0; i < tokens.length; i++) {
    if (i + 1 < tokens.length &&
        _dottedDegreePairs.contains('${tokens[i]} ${tokens[i + 1]}')) {
      i++; // Skip both tokens of a split dotted degree (e.g. "S" "KOM", "S" "E")
      continue;
    }
    if (_indonesianTitleTokens.contains(tokens[i])) {
      continue;
    }
    stripped.add(tokens[i]);
  }
  return stripped.isNotEmpty ? stripped : tokens;
}

bool _wordMatchesAbbreviation(String expected, String candidate) {
  final e = _normalizeOcrNameLookalikes(expected);
  final c = _normalizeOcrNameLookalikes(candidate);
  if (e == c) return true;

  // Common Indonesian prefix abbreviations (e.g. M / MOH / MOCH <-> MUHAMMAD / MOHAMMAD)
  const muhGroup = {'M', 'MUH', 'MOH', 'MOCH'};
  if ((muhGroup.contains(e) &&
          (c.startsWith('MUH') ||
              c.startsWith('MOH') ||
              c.startsWith('MOC'))) ||
      (muhGroup.contains(c) &&
          (e.startsWith('MUH') ||
              e.startsWith('MOH') ||
              e.startsWith('MOC')))) {
    return true;
  }

  if ((e == 'ABD' && c.startsWith('ABD')) ||
      (c == 'ABD' && e.startsWith('ABD'))) {
    return true;
  }

  // Single-letter initial matching when allowAbbreviationAndTitles is active.
  if (e.length == 1 && c.startsWith(e)) return true;
  if (c.length == 1 && e.startsWith(c)) return true;

  return false;
}

bool _wordMatches(
  String expected,
  String candidate, {
  bool allowAbbreviation = false,
}) {
  final e = _normalizeOcrNameLookalikes(expected);
  final c = _normalizeOcrNameLookalikes(candidate);
  if (e == c) return true;
  if (allowAbbreviation && _wordMatchesAbbreviation(e, c)) return true;
  if (e.length >= 5 && c.length >= 4 && (e.length - c.length).abs() <= 1) {
    return _levenshtein(e, c) <= 1;
  }
  return false;
}

/// Checks whether [expectedName] appears as an ordered, contiguous (or near-contiguous)
/// name sequence in [rawText] or any entry of [additionalCandidates].
///
/// Prevents false positives from unrelated rows (e.g., matching a first name on
/// row 1 and a surname on row 2) while tolerating single-character OCR noise on
/// longer name tokens.
///
/// When [allowAbbreviationAndTitles] is true (recommended only after exact NIK
/// verification), Indonesian honorifics/academic titles are ignored and common
/// Indonesian abbreviations/initials (such as `M.` <-> `MUHAMMAD` or
/// `AHMAD S.` <-> `AHMAD SUHERMAN`) are accepted.
bool matchesNameInDocument(
  String expectedName,
  String rawText, {
  Iterable<String?> additionalCandidates = const [],
  bool allowAbbreviationAndTitles = false,
}) {
  final rawExpectedTokens = tokenizeNormalizedName(expectedName);
  final expectedTokens = allowAbbreviationAndTitles
      ? _stripTitlesIfSafe(rawExpectedTokens)
      : rawExpectedTokens;
  if (expectedTokens.isEmpty) return true;

  final List<String> sources = [
    for (final c in additionalCandidates)
      if (c != null && c.trim().isNotEmpty) c,
    rawText,
  ];

  for (final source in sources) {
    final rawDocWords = tokenizeNormalizedName(source);
    final docWords = allowAbbreviationAndTitles
        ? _stripTitlesIfSafe(rawDocWords)
        : rawDocWords;
    if (docWords.length < expectedTokens.length) continue;

    final int maxSpan = expectedTokens.length + 2;
    for (int start = 0; start < docWords.length; start++) {
      if (!_wordMatches(
        expectedTokens[0],
        docWords[start],
        allowAbbreviation: allowAbbreviationAndTitles,
      )) {
        continue;
      }

      if (expectedTokens.length == 1) {
        return true;
      }

      int expectedIdx = 1;
      int totalExpectedChars = expectedTokens[0].length;
      int totalEditDistance = (allowAbbreviationAndTitles &&
              _wordMatchesAbbreviation(expectedTokens[0], docWords[start]))
          ? 0
          : _levenshtein(
              _normalizeOcrNameLookalikes(expectedTokens[0]),
              _normalizeOcrNameLookalikes(docWords[start]),
            );

      final int endLimit = (start + maxSpan) < docWords.length
          ? (start + maxSpan)
          : docWords.length;
      for (int pos = start + 1;
          pos < endLimit && expectedIdx < expectedTokens.length;
          pos++) {
        final target = expectedTokens[expectedIdx];
        if (_wordMatches(
          target,
          docWords[pos],
          allowAbbreviation: allowAbbreviationAndTitles,
        )) {
          totalExpectedChars += target.length;
          if (!(allowAbbreviationAndTitles &&
              _wordMatchesAbbreviation(target, docWords[pos]))) {
            totalEditDistance += _levenshtein(
              _normalizeOcrNameLookalikes(target),
              _normalizeOcrNameLookalikes(docWords[pos]),
            );
          }
          expectedIdx++;
        }
      }

      if (expectedIdx == expectedTokens.length) {
        final similarity = totalExpectedChars > 0
            ? 1.0 - (totalEditDistance / totalExpectedChars)
            : 1.0;
        if (similarity >= 0.80) {
          return true;
        }
      }
    }

    // Fallback: handle OCR spacing drift (e.g. "REFDIANDRI" read as "REFDI ANDRI"
    // or "SRI UTAMI" merged into "SRIUTAMI") on consecutive tokens.
    final expectedCompact =
        _normalizeOcrNameLookalikes(expectedTokens.join(''));
    if (expectedCompact.length >= 6) {
      for (int start = 0; start < docWords.length; start++) {
        final buf = StringBuffer();
        final maxJoin = (expectedTokens.length + 2).clamp(2, 5);
        for (int end = start;
            end < docWords.length && end < start + maxJoin;
            end++) {
          buf.write(_normalizeOcrNameLookalikes(docWords[end]));
          final candCompact = buf.toString();
          if (candCompact.length > expectedCompact.length + 2) break;
          if (candCompact.length >= expectedCompact.length - 1) {
            if (candCompact == expectedCompact) return true;
            if (expectedCompact.length >= 8 &&
                _levenshtein(expectedCompact, candCompact) <= 1) {
              return true;
            }
          }
        }
      }
    }
  }

  return false;
}
