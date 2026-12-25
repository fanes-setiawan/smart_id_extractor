import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:string_similarity/string_similarity.dart';

extension TextLineExt on RecognizedText {
  static const List<String> _knownLabels = [
    'nik',
    'nama',
    'tempat',
    'tgl',
    'lahir',
    'tempat/tgl',
    'tempat/tgl lahir',
    'tempat/tgllahir',
    'tempatfgl',
    'tempatfgl lahir',
    'tempatag',
    'tempatag lahir',
    'tempatagl',
    'tempatagl lahir',
    'tempatagl lahi',
    'tempattgl',
    'tempattgl lahir',
    'tempat tgl lahir',
    'tempat tgl',
    'tempat / tgl',
    'tempat/tgl',
    'jenis',
    'kelamin',
    'jenis kelamin',
    'alamat',
    'rtrwe',
    'rt/rwe',
    'rtrw',
    'rt/rw',
    'rt / rw',
    'rtbw',
    'rt',
    'rw',
    'keldesa',
    'kel/desa',
    'kevdesa',
    'kev/desa',
    'kel./desa',
    'kel / desa',
    'kelurahan',
    'desa',
    'kecamatan',
    'kecamalan',
    'kecanatan',
    'kec',
    'kel',
    'agama',
    'status',
    'perkawinan',
    'status perkawinan',
    'pekerjaan',
    'pekeriaan',
    'kewarganegaraan',
    'kewarga negaraan',
    'kewarga',
    'berlaku',
    'hingga',
    'berlaku hingga',
    'gol',
    'darah',
    'gol. darah',
    'gol darah',
  ];

  static final RegExp _gluedTempatLahirRegex = RegExp(
    r'^tempat\s*[\/\.\-]?\s*(?:tgl|fgl|ag|agl|ig|gl|i|a)?l?\s*lahir\b[\s\:\.\=\-]*',
    caseSensitive: false,
  );

  static bool _isPureLabel(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (_gluedTempatLahirRegex.hasMatch(trimmed) &&
        trimmed.replaceFirst(_gluedTempatLahirRegex, '').trim().isEmpty) {
      return true;
    }
    final cleaned = trimmed
        .toLowerCase()
        .replaceAll(':', '')
        .replaceAll('/', '')
        .replaceAll('.', '')
        .replaceAll('-', '')
        .replaceAll(' ', '')
        .trim();
    if (_knownLabels
        .any((l) => l.replaceAll(RegExp(r'[\/\.\-\s]'), '') == cleaned)) {
      return true;
    }
    return false;
  }

  String? findAndClean(TextLine line, String key) {
    // 1. Coba bersihkan jika key dan value berada di TextLine yang sama
    if (line.elements.length > key.split(" ").length) {
      final cleaned = line.text.cleanse(key);
      if (cleaned.isNotEmpty && !_isPureLabel(cleaned)) {
        return cleaned;
      }
    }
    // 2. Cari TextLine di baris yang sama persis (inline ke kanan)
    final inlineLine = findInline(line);
    if (inlineLine != null) {
      final cleaned = inlineLine.text.cleanse(key);
      if (cleaned.isNotEmpty && !_isPureLabel(cleaned)) {
        return cleaned;
      }
    }
    // 3. Fallback pembersihan teks baris
    final cleaned = line.text.cleanse(key);
    return _isPureLabel(cleaned) ? null : cleaned;
  }

  TextLine? findInline(TextLine line) {
    final lines = findInlineLines(line);
    return lines.isEmpty ? null : lines.first;
  }

  double _estimateHorizontalBaselineSlope() {
    final List<double> slopes = [];
    for (final block in blocks) {
      for (final line in block.lines) {
        if (line.elements.length < 2) continue;
        final first = line.elements.first.boundingBox;
        final last = line.elements.last.boundingBox;
        final dx =
            ((last.left + last.right) / 2) - ((first.left + first.right) / 2);
        if (dx < 140.0) continue;
        final dy =
            ((last.top + last.bottom) / 2) - ((first.top + first.bottom) / 2);
        final slope = dy / dx;
        if (slope.abs() <= 0.25) {
          slopes.add(slope);
        }
      }
    }
    if (slopes.isEmpty) return 0.0;
    slopes.sort();
    return slopes[slopes.length ~/ 2].clamp(-0.18, 0.18);
  }

  static double _projectedCenterY(
    TextLine anchor,
    TextLine target,
    double slope,
  ) {
    final anchorY = (anchor.boundingBox.top + anchor.boundingBox.bottom) / 2;
    if (slope == 0.0) return anchorY;
    final anchorX = (anchor.boundingBox.left + anchor.boundingBox.right) / 2;
    final targetX = (target.boundingBox.left + target.boundingBox.right) / 2;
    return anchorY + slope * (targetX - anchorX);
  }

  /// Returns all non-label [TextLine]s aligned horizontally to the right of [line]
  /// on the same row, sorted left-to-right and stopping before huge horizontal jumps
  /// into the right-side photo/signature area.
  List<TextLine> findInlineLines(TextLine line, {double? maxRight}) {
    final double top = line.boundingBox.top;
    final double bottom = line.boundingBox.bottom;
    final double height = (bottom - top).abs().clamp(8.0, 200.0);
    final double slope = _estimateHorizontalBaselineSlope();
    // Scale tolerance proportionally with font height so high-res rectified cards
    // (where text height is 60-90px) tolerate residual tilt without losing pairs.
    final double verticalTolerance =
        (height * (slope.abs() > 0.005 ? 0.65 : 0.78))
            .clamp(8.0, height * 0.90);
    final double minLeft = line.boundingBox.left + 5;
    final bool anchorIsGolDarah = line.text.toLowerCase().contains('gol');

    final List<TextLine> labelAnchors = [];
    for (final block in blocks) {
      for (final other in block.lines) {
        if (identical(other, line)) continue;
        final trimmed = other.text.trim();
        if (trimmed.isEmpty) continue;
        final lowerOther = trimmed.toLowerCase();
        if (lowerOther.contains('gol. darah') ||
            lowerOther.contains('gol darah')) {
          continue;
        }
        // Restrict labelAnchors to the left label column near [line.left]
        if ((other.boundingBox.left - line.boundingBox.left).abs() >
            height * 4.0) {
          continue;
        }
        if (_isPureLabel(trimmed) ||
            trimmed.removeKtpLabelPrefix().length < trimmed.length) {
          labelAnchors.add(other);
        }
      }
    }

    final List<TextLine> candidates = [];

    for (final block in blocks) {
      for (final textLine in block.lines) {
        if (identical(textLine, line) || textLine.text == line.text) continue;
        if (textLine.boundingBox.left < minLeft) continue;
        if (maxRight != null && textLine.boundingBox.left > maxRight) continue;
        if (_isPureLabel(textLine.text)) continue;
        if (!anchorIsGolDarah &&
            RegExp(r'^gol\.?\s*darah', caseSensitive: false)
                .hasMatch(textLine.text.trim())) {
          continue;
        }

        final centerY =
            (textLine.boundingBox.bottom + textLine.boundingBox.top) / 2;
        final expectedY = _projectedCenterY(line, textLine, slope);
        final thisDist = (centerY - expectedY).abs();
        if (thisDist > verticalTolerance) continue;

        // Nearest-label row ownership: do not steal a token that clearly sits on
        // an adjacent KTP label row above/below [line].
        bool ownedByCloserLabel = false;
        for (final otherLabel in labelAnchors) {
          if (textLine.boundingBox.left <= otherLabel.boundingBox.left) {
            continue;
          }
          final otherExpectedY = _projectedCenterY(otherLabel, textLine, slope);
          final otherDist = (centerY - otherExpectedY).abs();
          if (otherDist + 4.0 < thisDist) {
            ownedByCloserLabel = true;
            break;
          }
        }
        if (ownedByCloserLabel) continue;

        candidates.add(textLine);
      }
    }

    if (candidates.isEmpty) return const [];

    candidates.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));

    // Reject if even the first candidate sits far away in the signature/photo area
    final double firstGap =
        candidates.first.boundingBox.left - line.boundingBox.right;
    final double maxInitialGap =
        (height * 16.0) > 420.0 ? (height * 16.0) : 420.0;
    if (firstGap > maxInitialGap) {
      return const [];
    }

    final List<TextLine> grouped = [candidates.first];
    final double maxJoinGap = (height * 3.0) > 55.0 ? (height * 3.0) : 55.0;
    for (int i = 1; i < candidates.length; i++) {
      final prev = grouped.last;
      final next = candidates[i];
      final gap = next.boundingBox.left - prev.boundingBox.right;
      if (gap > maxJoinGap) break;
      grouped.add(next);
    }
    return grouped;
  }

  /// Joins split [TextLine] tokens on the same row while discarding stray colon-gap
  /// single-character noise and preserving contiguous Roman numerals (e.g. `I` + `II` -> `III`).
  String joinInlineLines(
    List<TextLine> lines, {
    double? valueColumnLeft,
    double? lineHeight,
  }) {
    if (lines.isEmpty) return '';
    int start = 0;
    final double h = lineHeight ?? 20.0;
    if (lines.length >= 2) {
      final firstText = lines.first.text.trim();
      final bool isSinglePunct = firstText.length == 1 &&
          RegExp(r'^[:;\.\-\|\!,]$').hasMatch(firstText);
      final bool isColonOffsetNoise = firstText.length == 1 &&
          valueColumnLeft != null &&
          lines.first.boundingBox.left <
              valueColumnLeft - ((h * 0.45) > 8.0 ? (h * 0.45) : 8.0) &&
          lines[1].boundingBox.left >= valueColumnLeft - 10.0;
      if (isSinglePunct || isColonOffsetNoise) {
        start = 1;
      }
    }

    final buffer = StringBuffer(lines[start].text.trim());
    for (int i = start + 1; i < lines.length; i++) {
      final prev = lines[i - 1];
      final curr = lines[i];
      final currText = curr.text.trim();
      if (currText.isEmpty) continue;
      final prevText = buffer.toString();
      final gap = curr.boundingBox.left - prev.boundingBox.right;
      final bool mergeRoman = gap <= h * 0.40 &&
          prevText.endsWith('I') &&
          RegExp(r'^I+$').hasMatch(currText);
      if (!mergeRoman) {
        buffer.write(' ');
      }
      buffer.write(currText);
    }
    return buffer.toString().trim();
  }

  bool _rowHasKtpLabel(
    double centerY,
    double tolerance,
    TextLine excludeLine, {
    double? valueColumnLeft,
    double? height,
  }) {
    final double h = height ?? 20.0;
    final double leftColThreshold = valueColumnLeft != null
        ? valueColumnLeft - ((h * 0.8) > 15.0 ? (h * 0.8) : 15.0)
        : -1;
    for (final block in blocks) {
      for (final other in block.lines) {
        if (identical(other, excludeLine)) continue;
        final otherCenterY =
            (other.boundingBox.top + other.boundingBox.bottom) / 2;
        if ((otherCenterY - centerY).abs() <= tolerance) {
          final trimmed = other.text.trim();
          if (_isPureLabel(trimmed) ||
              trimmed.removeKtpLabelPrefix().length < trimmed.length) {
            return true;
          }
          if (valueColumnLeft != null &&
              trimmed.isNotEmpty &&
              other.boundingBox.left < leftColThreshold) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Finds a wrapped/next-row value directly beneath [line] when no value appears
  /// on the label's own row, ensuring another KTP field row is not mistakenly captured.
  TextLine? findNextRowValue(
    TextLine line, {
    double? valueColumnLeft,
    double? maxRight,
  }) {
    final double height = (line.boundingBox.bottom - line.boundingBox.top)
        .abs()
        .clamp(8.0, 200.0);
    final double minTop = line.boundingBox.bottom - height * 0.25;
    final double maxTop = line.boundingBox.bottom + height * 1.45;
    final double minLeft = valueColumnLeft != null
        ? valueColumnLeft - height * 1.5
        : line.boundingBox.left;
    final double rowLabelTol = (height * 0.55).clamp(6.0, height * 0.85);

    final List<TextLine> candidates = [];
    for (final block in blocks) {
      for (final other in block.lines) {
        if (other.text == line.text) continue;
        final t = other.boundingBox.top;
        if (t <= minTop || t > maxTop) continue;
        if (other.boundingBox.left < minLeft) continue;
        if (maxRight != null && other.boundingBox.left > maxRight) continue;
        if (_isPureLabel(other.text)) continue;
        final otherTrimmed = other.text.trim();
        if (otherTrimmed.removeKtpLabelPrefix().length < otherTrimmed.length) {
          continue;
        }
        final centerY = (other.boundingBox.top + other.boundingBox.bottom) / 2;
        if (_rowHasKtpLabel(
          centerY,
          rowLabelTol,
          line,
          valueColumnLeft: valueColumnLeft,
          height: height,
        )) {
          continue;
        }
        candidates.add(other);
      }
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final dy = a.boundingBox.top.compareTo(b.boundingBox.top);
      return dy != 0 ? dy : a.boundingBox.left.compareTo(b.boundingBox.left);
    });
    return candidates.first;
  }

  /// Menemukan nilai field KTP dengan strategi berlapis:
  /// 1. Cek apakah value sudah berada di baris yang sama setelah membuang label key
  /// 2. Jika baris hanya berisi label, cari TextLine di sebelah kanan secara spasial
  /// 3. Opsional cek baris tepat di bawah label jika value terbungkus ke baris berikutnya
  String? findKtpFieldValue(
    TextLine line,
    String key, {
    double? valueColumnLeft,
    double? maxRight,
    bool allowNextRow = true,
  }) {
    final rawText = line.text.trim();
    final lowerRaw = rawText.toLowerCase();
    final lowerKey = key.toLowerCase();

    if (lowerRaw.startsWith(lowerKey)) {
      final remainder = rawText.substring(key.length);
      final hasBoundary =
          remainder.isEmpty || RegExp(r'^[:=\-\s\.]').hasMatch(remainder);
      if (hasBoundary) {
        final cleaned = remainder.cleanKtpValue();
        if (cleaned.isNotEmpty && !_isPureLabel(cleaned)) {
          return cleaned;
        }
      }
    }

    final strippedSameLine = rawText.removeKtpLabelPrefix();
    if (strippedSameLine.length < rawText.length) {
      final cleanedSameLine = strippedSameLine.cleanKtpValue();
      if (cleanedSameLine.isNotEmpty && !_isPureLabel(cleanedSameLine)) {
        return cleanedSameLine;
      }
    }

    final inlineLines = findInlineLines(line, maxRight: maxRight);
    if (inlineLines.isNotEmpty) {
      final double h = (line.boundingBox.bottom - line.boundingBox.top)
          .abs()
          .clamp(8.0, 200.0);
      final joined = joinInlineLines(
        inlineLines,
        valueColumnLeft: valueColumnLeft,
        lineHeight: h,
      );
      final cleanedInline = joined.cleanKtpValue();
      if (cleanedInline.isNotEmpty && !_isPureLabel(cleanedInline)) {
        return cleanedInline;
      }
    }

    if (allowNextRow) {
      final nextLine = findNextRowValue(
        line,
        valueColumnLeft: valueColumnLeft,
        maxRight: maxRight,
      );
      if (nextLine != null) {
        final cleanedNext = nextLine.text.cleanKtpValue();
        if (cleanedNext.isNotEmpty && !_isPureLabel(cleanedNext)) {
          return cleanedNext;
        }
      }
    }

    return null;
  }
}

extension StringExtension on String {
  String filterNumbersOnly() {
    final String corrected = replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('I', '1')
        .replaceAll('l', '1')
        .replaceAll('B', '8')
        .replaceAll('b', '6')
        .replaceAll('S', '5')
        .replaceAll('Z', '2')
        .replaceAll('z', '2')
        .replaceAll('D', '0')
        .replaceAll('A', '4')
        .replaceAll('e', '2')
        .replaceAll('L', '6')
        .replaceAll('T', '7');

    return corrected.removeAlphabet();
  }

  String removeAlphabet() {
    return replaceAll(RegExp(r'[^0-9]'), '');
  }

  String cleanse(String text, {bool ignoreCase = true}) {
    String cleaned = this;

    // Replace text with an empty string, respecting case sensitivity
    if (ignoreCase) {
      cleaned = cleaned.replaceAll(
          RegExp(RegExp.escape(text), caseSensitive: false), '');
    } else {
      cleaned = cleaned.replaceAll(text, '');
    }

    // Remove colons, equal signs, and trim whitespace
    cleaned = cleaned.replaceAll(':', '').replaceAll('=', '').trim();
    if (cleaned.startsWith('-')) {
      cleaned = cleaned.substring(1).trim();
    }

    return cleaned;
  }

  String filterNumberToAlphabet() {
    return replaceAll('0', 'O')
        .replaceAll('1', 'I')
        .replaceAll('4', 'A')
        .replaceAll('5', 'S')
        .replaceAll('7', 'T')
        .replaceAll('8', 'B');
  }

  String filterAlphabetToNumber() {
    return replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('I', '1')
        .replaceAll('l', '1')
        .replaceAll('B', '8')
        .replaceAll('b', '6')
        .replaceAll('S', '5')
        .replaceAll('Z', '2')
        .replaceAll('z', '2')
        .replaceAll('D', '0')
        .replaceAll('A', '4')
        .replaceAll('e', '2')
        .replaceAll('L', '6')
        .replaceAll('T', '7');
  }

  String? correctWord(List<String> expectedWords, {bool safetyBack = false}) {
    /// define zero initial and increase when add similar from word
    /// this is same with confidence in AI
    double highestSimilarity = 0.0;
    String closestWord = this;

    for (final word in expectedWords) {
      final double similarity = similarityTo(word);
      if (similarity > highestSimilarity) {
        highestSimilarity = similarity;
        closestWord = word;
      }
    }

    if (!safetyBack && highestSimilarity < 0.5) {
      return null;
    }
    return closestWord;
  }

  String cleanMrzText() {
    return toUpperCase()
        .replaceAll('«', '<')
        .replaceAll('»', '<')
        .replaceAll('‹', '<')
        .replaceAll('›', '<')
        .replaceAll('〈', '<')
        .replaceAll('〉', '<')
        .replaceAll('＜', '<')
        .replaceAll('＞', '<')
        .replaceAll(RegExp(r'[^A-Z0-9<]'), '')
        .replaceAll('0', 'O')
        .replaceAll('1', 'I')
        .replaceAll('8', 'B')
        .replaceAll('5', 'S');
  }

  String normalizeMrzLine() {
    String normalized = cleanMrzText();
    if (normalized.length < 44) {
      normalized = normalized.padRight(44, '<');
    } else if (normalized.length > 44) {
      normalized = normalized.substring(0, 44);
    }
    return normalized;
  }

  List<String> extractMrzLines(String fullText) {
    if (kDebugMode) {
      print("extract");
    }
    final lines = fullText
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    List<String> mrzLines = [];

    for (String line in lines) {
      final cleanedLine = line.cleanMrzText();

      // MRZ Line 1: Must start with P< for passport
      bool isMrzLine1 = cleanedLine.startsWith('P<') ||
          cleanedLine.startsWith('P«') ||
          cleanedLine.startsWith('P‹') ||
          cleanedLine.startsWith('P〈') ||
          cleanedLine.startsWith('P＜');

      // MRZ Line 2: Must have at least 3 consecutive < characters or variants
      bool isMrzLine2 = RegExp(r'[<«»‹›〈〉＜＞]{3,}').hasMatch(cleanedLine) &&
          cleanedLine.length >= 40 &&
          !cleanedLine.startsWith('P') &&
          RegExp(r'[A-Z0-9]{6,}').hasMatch(cleanedLine);

      if (isMrzLine1 || (isMrzLine2 && cleanedLine.length >= 36)) {
        if (kDebugMode) {
          print("line : $line");
          print("cleanedLine : $cleanedLine");
          print("isMrzLine1: $isMrzLine1, isMrzLine2: $isMrzLine2");
        }
        mrzLines.add(cleanedLine.normalizeMrzLine());
      }
    }

    if (mrzLines.length >= 2) {
      if (kDebugMode) {
        print("mrzline > 2 : ${mrzLines.toString()}");
      }
      return mrzLines.take(2).toList();
    }

    return mrzLines;
  }

  // ===========================================================================
  // KTP OCR NORMALIZATION & LABEL REMOVAL (PHASE 1)
  // ===========================================================================

  /// Daftar label standar pada KTP Indonesia (termasuk variasi OCR).
  static const List<String> _ktpStandardLabels = [
    'tempat/tgl lahir',
    'tempat/tgl. lahir',
    'tempat/tanggal lahir',
    'tempat / tgl lahir',
    'tempat tgl lahir',
    'tempatfgl lahir',
    'tempatag lahir',
    'tempatagl lahir',
    'tempatagl lahi',
    'status perkawinan',
    'kewarganegaraan',
    'kewarga negaraan',
    'berlaku hingga',
    'berlakuhingga',
    'berlaku s/d',
    'berlaku sd',
    'jenis kelamin',
    'golongan darah',
    'gol. darah',
    'gol darah',
    'tempattgl lahir',
    'tempat/tgllahir',
    'tempat tgl',
    'tempat/tgl',
    'tempatfgl',
    'tempatag',
    'tempatagl',
    'tempattgl',
    'tempat lahir',
    'tgl lahir',
    'kel/desa',
    'kel./desa',
    'kel / desa',
    'kev/desa',
    'kevdesa',
    'kelurahan',
    'keldesa',
    'kecamatan',
    'kecamalan',
    'kecanatan',
    'pekerjaan',
    'pekeriaan',
    'berlaku',
    'hingga',
    'alamat',
    'rt/rwe',
    'rtrwe',
    'rt/rw',
    'rt / rw',
    'rtbw',
    'rtrw',
    'agama',
    'nama',
    'desa',
    'nik',
    'rt',
    'rw',
    'kel',
    'kec',
  ];

  /// Menghapus label KTP jika berada di awal teks baris OCR.
  ///
  /// Hanya menghapus jika label berada di awal teks (prefix) dan diikuti oleh
  /// delimiter seperti ':', '=', '-', spasi, atau batas kata.
  /// Tidak menggunakan replace global untuk mencegah terhapusnya kata di tengah
  /// atau bagian dari nilai (misal: "Nama" di tengah kalimat atau kata nama orang).
  String removeKtpLabelPrefix() {
    String trimmed = trim();
    if (trimmed.isEmpty) return trimmed;

    // Tangani label Tempat/Tgl Lahir yang menempel langsung dengan nilai kota (mis. "Tempatfgl LahirGUNUNGKIDL, ...")
    final gluedTempat = TextLineExt._gluedTempatLahirRegex.firstMatch(trimmed);
    if (gluedTempat != null) {
      final remainder = trimmed.substring(gluedTempat.end).trim();
      return remainder.replaceFirst(RegExp(r'^[:=\-\s\.]+'), '').trim();
    }

    final lower = trimmed.toLowerCase();

    // Sort label berdasarkan panjang kata menurun agar frasa panjang dicocokkan terlebih dahulu
    for (final label in _ktpStandardLabels) {
      if (lower.startsWith(label)) {
        final remainder = trimmed.substring(label.length);

        // Jika setelah label masih tersisa teks, pastikan dibatasi oleh tanda baca atau spasi
        if (remainder.isEmpty) {
          return '';
        }

        final firstChar = remainder[0];
        if (firstChar == ':' ||
            firstChar == '=' ||
            firstChar == '-' ||
            firstChar == ' ' ||
            firstChar == '\t' ||
            firstChar == '.' ||
            ((label == 'berlaku hingga' ||
                    label == 'berlakuhingga' ||
                    label == 'kecamatan') &&
                RegExp(r'[A-Z0-9]').hasMatch(firstChar))) {
          // Bersihkan sisa delimiter di awal nilai
          String cleanedValue = remainder;
          while (cleanedValue.isNotEmpty &&
              (cleanedValue[0] == ':' ||
                  cleanedValue[0] == '=' ||
                  cleanedValue[0] == '-' ||
                  cleanedValue[0] == ' ' ||
                  cleanedValue[0] == '\t' ||
                  cleanedValue[0] == '.')) {
            cleanedValue = cleanedValue.substring(1);
          }
          return cleanedValue.trim();
        }
      }
    }

    return trimmed;
  }

  /// Membuat kandidat NIK 16 digit yang aman dari teks hasil OCR.
  ///
  /// Hanya mengoreksi karakter ambigu yang sangat umum dalam konteks numerik:
  /// - 'O', 'o' -> '0'
  /// - 'I', 'i', 'l', '|' -> '1'
  ///
  /// Tidak mengubah karakter B, S, Z, D, A, e secara otomatis demi menjaga
  /// integritas data dan mencegah false positive dari teks non-angka.
  ///
  /// Mengembalikan kandidat 16 digit jika ditemukan, atau null jika tidak valid.
  String? toNikCandidate() {
    final rawTrimmed = trim();
    if (rawTrimmed.isEmpty) return null;

    // Bersihkan prefix label NIK terlebih dahulu jika ada
    final withoutLabel = rawTrimmed.removeKtpLabelPrefix();

    // Lakukan normalisasi karakter ambigu OCR yang aman untuk angka:
    // O/o -> 0, I/i/l/| -> 1
    final normalized = withoutLabel
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('I', '1')
        .replaceAll('i', '1')
        .replaceAll('l', '1')
        .replaceAll('|', '1');

    // Ekstrak digit saja
    String digitsOnly = normalized.replaceAll(RegExp(r'[^0-9]'), '');

    // NIK Indonesia harus tepat 16 digit
    if (digitsOnly.length == 16) {
      return digitsOnly;
    }

    return null;
  }

  /// Mengecek apakah teks memiliki potensi/kandidat NIK 16 digit yang valid.
  bool isValidNikCandidate() {
    return toNikCandidate() != null;
  }

  /// Structural Indonesian NIK check:
  /// - 6-digit wilayah (provinsi 11-99)
  /// - DDMMYY tanggal lahir (DD 1-31 untuk pria, 41-71 untuk wanita karena +40,
  ///   dengan batas jumlah hari per bulan)
  /// - Bulan lahir 01-12
  /// - 4-digit nomor urut (tidak boleh 0000)
  ///
  /// Menolak noise teks OCR yang kebetulan memiliki 16 digit angka.
  bool get isPlausibleNik {
    if (!RegExp(r'^\d{16}$').hasMatch(this)) return false;
    final int province = int.parse(substring(0, 2));
    final int rawDay = int.parse(substring(6, 8));
    final int month = int.parse(substring(8, 10));
    final bool dayOk =
        (rawDay >= 1 && rawDay <= 31) || (rawDay >= 41 && rawDay <= 71);
    if (province < 11 || !dayOk || month < 1 || month > 12) return false;
    if (substring(12) == '0000') return false;
    final int day = rawDay > 40 ? rawDay - 40 : rawDay;
    const maxDays = [0, 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    return day <= maxDays[month];
  }

  /// Normalisasi kandidat tanggal lahir KTP (format DD-MM-YYYY, DD/MM/YYYY, DD.MM.YYYY).
  ///
  /// Hanya mengoreksi karakter OCR ambigu ('O'/'o' -> '0', 'I'/'i'/'l'/'|' -> '1')
  /// dalam konteks segmentasi tanggal numerik.
  /// Melakukan validasi kalender dasar (hari 1-31, bulan 1-12, tahun 1900-2099).
  String? toBirthDateCandidate() {
    final rawTrimmed = trim();
    if (rawTrimmed.isEmpty) return null;

    // Bersihkan label jika ada
    final text = rawTrimmed.removeKtpLabelPrefix();

    // Normalisasi karakter ambigu angka
    final normalized = text
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('I', '1')
        .replaceAll('i', '1')
        .replaceAll('l', '1')
        .replaceAll('|', '1');

    // Regex mencocokkan pola tanggal DD-MM-YYYY / DD/MM/YYYY / DD.MM.YYYY
    // serta variasi spasi tunggal ketika salah satu pemisah terbaca spasi (mis. "14-01 2003").
    final dateRegex = RegExp(
      r'(\d{1,2})[\-\/\.](\d{1,2})[\-\/\.\s](\d{4})|(\d{1,2})[\-\/\.\s](\d{1,2})[\-\/\.](\d{4})',
    );
    final match = dateRegex.firstMatch(normalized);

    if (match != null) {
      final dayStr = (match.group(1) ?? match.group(4))!.padLeft(2, '0');
      final monthStr = (match.group(2) ?? match.group(5))!.padLeft(2, '0');
      final yearStr = (match.group(3) ?? match.group(6))!;

      final day = int.tryParse(dayStr) ?? 0;
      final month = int.tryParse(monthStr) ?? 0;
      final year = int.tryParse(yearStr) ?? 0;

      // Validasi kalender sederhana
      if (month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31 &&
          year >= 1900 &&
          year <= 2099) {
        // Cek validitas hari terhadap bulan
        const daysInMonths = [
          0,
          31,
          29,
          31,
          30,
          31,
          30,
          31,
          31,
          30,
          31,
          30,
          31
        ];
        if (day <= daysInMonths[month]) {
          return '$dayStr-$monthStr-$yearStr';
        }
      }
    }

    return null;
  }

  ({String? rt, String? rw})? _extractRawRtRwSegments() {
    String raw = removeKtpLabelPrefix().cleanKtpValue();
    if (raw.isEmpty) return null;

    raw = raw
        .replaceAll(RegExp(r'\brt\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\brw\b', caseSensitive: false), '/');

    final normalized = raw
        .replaceAll('O', '0')
        .replaceAll('o', '0')
        .replaceAll('D', '0')
        .replaceAll('Q', '0')
        .replaceAll('I', '1')
        .replaceAll('i', '1')
        .replaceAll('l', '1')
        .replaceAll('|', '1')
        .replaceAll(']', '1')
        .replaceAll('[', '1')
        .replaceAll('!', '1')
        .replaceAll('B', '8')
        .replaceAll('S', '5')
        .replaceAll('s', '5');

    final sepMatch = RegExp(r'\b(\d{1,3})\s*[\/\\\|\:\-\.\s]\s*(\d{1,3})\b')
        .firstMatch(normalized);
    if (sepMatch != null) {
      return (rt: sepMatch.group(1)!, rw: sepMatch.group(2)!);
    }

    final stickMatch = RegExp(r'\b(\d{3})(\d{3})\b').firstMatch(normalized);
    if (stickMatch != null) {
      return (rt: stickMatch.group(1)!, rw: stickMatch.group(2)!);
    }

    final stick4Match = RegExp(r'\b(\d{2})(\d{2})\b').firstMatch(normalized);
    if (stick4Match != null) {
      return (rt: stick4Match.group(1)!, rw: stick4Match.group(2)!);
    }

    return null;
  }

  /// Ekstraksi & normalisasi cerdas pasangan RT/RW dari teks baris OCR.
  ///
  /// Menolak nilai RW 0/00/000 (sering terjadi saat digit terakhir RW terpotong)
  /// agar tidak dipad secara diam-diam menjadi RW "000" yang tidak valid.
  Map<String, String>? parseRtRwCandidate() {
    final seg = _extractRawRtRwSegments();
    if (seg == null) return null;

    final int? rwNum = int.tryParse(seg.rw ?? '');
    if (rwNum == null || rwNum == 0) {
      return null;
    }

    final int? rtNum = int.tryParse(seg.rt ?? '');
    final String rt =
        (rtNum == null || rtNum == 0) ? '001' : seg.rt!.padLeft(3, '0');

    return {
      'rt': rt,
      'rw': seg.rw!.padLeft(3, '0'),
    };
  }

  /// Ekstraksi parsial RT/RW yang tetap menyelamatkan RT valid ketika RW terpotong (mis. "001/00"),
  /// sambil membiarkan RW bernilai null alih-alih menghasilkan "000".
  Map<String, String?>? parseRtRwPartial() {
    final seg = _extractRawRtRwSegments();
    if (seg == null) return null;

    final int? rtNum = int.tryParse(seg.rt ?? '');
    final int? rwNum = int.tryParse(seg.rw ?? '');
    if ((rtNum == null || rtNum == 0) && (rwNum == null || rwNum == 0)) {
      return null;
    }

    final String? rt = (rtNum != null && rtNum > 0)
        ? seg.rt!.padLeft(3, '0')
        : (rwNum != null && rwNum > 0 ? '001' : null);
    final String? rw =
        (rwNum != null && rwNum > 0) ? seg.rw!.padLeft(3, '0') : null;

    if (rt == null && rw == null) return null;
    return {'rt': rt, 'rw': rw};
  }

  /// Membersihkan teks umum KTP (seperti Nama, Alamat, Tempat Lahir) dengan aman:
  /// - Menghapus prefix label KTP jika ada
  /// - Menghapus whitespace berlebih
  /// - Menormalisasi angka romawi umum pada alamat KTP (misal dusun/RW: 'IHI' -> 'III')
  /// - Mempertahankan nilai asli tanpa konversi angka/huruf global
  String cleanKtpValue() {
    final cleaned = removeKtpLabelPrefix();
    // Hilangkan karakter delimiter awal yang tersisa (titik dua, sama dengan, dsb)
    String result = cleaned
        .replaceAll(RegExp(r'^[:=\-\s\.]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    // Koreksi typo angka romawi umum di akhir kata alamat/dusun (contoh OCR membaca huruf H sebagai II: 'IHI' -> 'III')
    result = result.replaceAllMapped(
      RegExp(r'\b(IHI|IH|HI)\b', caseSensitive: false),
      (match) {
        final m = match.group(1)!.toUpperCase();
        if (m == 'IHI') return 'III';
        if (m == 'IH' || m == 'HI') return 'II';
        return m;
      },
    );

    return result;
  }

  /// Membersihkan teks Nama KTP:
  /// - Menghapus prefix label 'Nama'
  /// - Membersihkan karakter delimiter di awal (:, =, -, .)
  /// - Menghilangkan noise karakter tunggal (seperti 's' di 'FANESs' akibat watermark/artefak)
  /// - Menghilangkan angka jika ada yang tercampur di nama
  /// - Menghasilkan uppercase standar KTP
  String cleanKtpName() {
    String cleaned = cleanKtpValue();
    if (cleaned.isEmpty) return cleaned;

    // Pisahkan per kata untuk membersihkan noise OCR pada nama
    final words = cleaned.split(RegExp(r'\s+'));
    final cleanedWords = <String>[];

    for (var word in words) {
      // Hapus karakter non-alfabet
      word = word.replaceAll(RegExp(r'[^a-zA-Z]'), '');
      if (word.isEmpty) continue;

      // Tangani kasus artefak huruf kecil di awal kata kapital (misal "sFANES" -> "FANES")
      if (word.length > 3 &&
          word[0] == word[0].toLowerCase() &&
          word[0] != word[0].toUpperCase() &&
          word.substring(1) == word.substring(1).toUpperCase()) {
        word = word.substring(1);
      }

      // Tangani kasus artefak huruf kecil di akhir kata kapital (misal "FANESs" -> "FANES")
      if (word.length > 2 &&
          word.substring(0, word.length - 1) ==
              word.substring(0, word.length - 1).toUpperCase() &&
          word[word.length - 1] == word[word.length - 1].toLowerCase()) {
        word = word.substring(0, word.length - 1);
      }

      cleanedWords.add(word.toUpperCase());
    }

    return cleanedWords.join(' ');
  }
}
