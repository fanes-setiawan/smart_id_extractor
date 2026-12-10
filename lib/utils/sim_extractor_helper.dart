import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../models/sim_validation.dart';
import 'document_identity_matcher.dart';
import 'ext.dart';

/// Helper for validating whether an image / OCR text corresponds to an authentic Indonesian SIM.
class SimExtractorHelper {
  SimExtractorHelper._();

  /// Primary distinctive headers for Indonesian Driver's License
  static const List<String> simHeaderKeywords = [
    'SURAT IZIN MENGEMUDI',
    'SURAT IJIN MENGEMUDI',
    'DRIVING LICENSE',
    'KEPOLISIAN NEGARA REPUBLIK INDONESIA',
    'KEPOLISIAN DAERAH',
    'KORLANTAS',
    'POLRI',
    'INDONESIA',
    'MENGEMUDI',
    'LICENSE',
  ];

  /// Core keywords commonly present in both classic Polri SIM and bilingual Smart SIM cards
  static const List<String> simKeywords = [
    'SURAT IZIN MENGEMUDI',
    'SURAT IJIN MENGEMUDI',
    'DRIVING LICENSE',
    'INDONESIA',
    'POLRI',
    'KORLANTAS',
    'KEPOLISIAN',
    'PRIA',
    'WANITA',
    'MALE',
    'FEMALE',
    'GOL. DARAH',
    'GOL DARAH',
    'BLOOD',
    'BERLAKU S/D',
    'BERLAKU',
    'EXPIRES',
    'ALAMAT',
    'ADDRESS',
    'PEKERJAAN',
    'OCCUPATION',
    'TEMPAT',
    'TGL. LAHIR',
    'TGL LAHIR',
    'DATE OF BIRTH',
    'PELAJAR',
    'MAHASISWA',
    'KARYAWAN',
    'SWASTA',
    'JABAR',
    'JATENG',
    'JATIM',
    'JAKARTA',
    'METRO JAYA',
    'SATPAS',
    'POLDA',
    'KAPOLDA',
    'SATLANTAS',
    'SIM',
  ];

  static final RegExp _standaloneClassRegex = RegExp(
    r'^(?:GOLONGAN|GOL\.?|JENIS(?:\s+SIM)?|CATEGORY|CLASS|SIM)?\s*[:=\-]?\s*(?:SIM\s+)?(A(?:\s+UMUM)?|B\s*(?:II|I|11|2|1)?(?:\s+UMUM)?|C\s*(?:II|I|2|1)?|D\s*(?:I|1)?)\s*$',
    caseSensitive: false,
  );

  static final RegExp _inlineLabeledClassRegex = RegExp(
    r'(?:GOLONGAN|GOL\.?|JENIS(?:\s+SIM)?|SURAT\s+I[ZJ]IN\s+MENGEMUDI|DRIVING\s+LICENSE|SIM)\s*[:=\-]?\s*(A(?:\s+UMUM)?|B\s*(?:II|I|11|2|1)?(?:\s+UMUM)?|C\s*(?:II|I|2|1)?|D\s*(?:I|1)?)(?=\s|$)',
    caseSensitive: false,
  );

  static final RegExp _simNumberContextClassRegex = RegExp(
    r'(?:^|\s)(A(?:\s+UMUM)?|B\s*(?:II|I|11|2|1)(?:\s+UMUM)?|C\s*(?:II|I|2|1)?|D\s*(?:I|1)?)(?=\s|$)',
    caseSensitive: false,
  );

  static String _preprocessOcrRomanNumerals(String raw) {
    // Fix common OCR confusion on SIM badges before uppercasing (e.g. "B l" -> "B I", "B ll" -> "B II")
    return raw
        .replaceAllMapped(
          RegExp(r'\b([BCDbcd])\s*([l|!]{1,2})\b'),
          (m) => '${m.group(1)} ${'I' * m.group(2)!.length}',
        )
        .replaceAllMapped(
          RegExp(r'\b([BCDbcd])([l|!]{1,2})\b'),
          (m) => '${m.group(1)}${'I' * m.group(2)!.length}',
        );
  }

  static bool _isNonClassLine(String upperLine) {
    if (RegExp(r'^[1-6]\.\s*').hasMatch(upperLine)) return true;
    return upperLine.contains('DARAH') ||
        upperLine.contains('BLOOD') ||
        upperLine.contains('NAMA') ||
        upperLine.contains('NAME') ||
        upperLine.contains('ALAMAT') ||
        upperLine.contains('ADDRESS') ||
        upperLine.contains('PEKERJAAN') ||
        upperLine.contains('OCCUPATION') ||
        upperLine.contains('LAHIR') ||
        upperLine.contains('BIRTH') ||
        upperLine.contains('BERLAKU') ||
        upperLine.contains('EXPIR') ||
        upperLine.contains('PRIA') ||
        upperLine.contains('WANITA') ||
        upperLine.contains('MALE') ||
        upperLine.contains('FEMALE') ||
        upperLine.contains('JL.') ||
        upperLine.contains('JALAN') ||
        upperLine.contains('BLOK') ||
        upperLine.contains('RT ') ||
        upperLine.contains('RW ');
  }

  /// Normalizes Indonesian SIM class strings into canonical form:
  /// `A`, `A UMUM`, `BI`, `BI UMUM`, `BII`, `BII UMUM`, `C`, `C1`, `C2`, `D`, `D1`.
  /// Returns null for empty or non-owning markers (`NONE`, `TIDAK MEMILIKI`).
  static String? normalizeGolongan(String? raw) {
    if (raw == null) return null;
    var s = _preprocessOcrRomanNumerals(raw)
        .toUpperCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.isEmpty ||
        s == 'NONE' ||
        s == 'TIDAK MEMILIKI' ||
        s == 'NULL' ||
        s == '-') {
      return null;
    }

    s = s
        .replaceFirst(
          RegExp(r'^(?:SIM|GOLONGAN|GOL\.?|JENIS(?:\s+SIM)?)\s*[:=\-]?\s*'),
          '',
        )
        .replaceAll('.', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final bool isUmum = RegExp(r'\bUMUM\b').hasMatch(s);
    final basePart = s.replaceAll(RegExp(r'\bUMUM\b'), '').trim();

    final m = RegExp(r'^([ABCD])\s*(II|11|I|2|1)?$').firstMatch(basePart);
    if (m == null) return null;

    final String letter = m.group(1)!;
    final String? sub = m.group(2);

    if (letter == 'A') {
      return isUmum ? 'A UMUM' : 'A';
    } else if (letter == 'B') {
      if (sub == 'II' || sub == '2' || sub == '11') {
        return isUmum ? 'BII UMUM' : 'BII';
      } else if (sub == 'I' || sub == '1') {
        return isUmum ? 'BI UMUM' : 'BI';
      } else {
        return isUmum ? 'B UMUM' : 'B';
      }
    } else if (letter == 'C') {
      if (sub == 'II' || sub == '2' || sub == '11') {
        return 'C2';
      } else if (sub == 'I' || sub == '1') {
        return 'C1';
      } else {
        return 'C';
      }
    } else {
      if (sub == 'I' || sub == '1') {
        return 'D1';
      } else {
        return 'D';
      }
    }
  }

  /// Human-friendly display label for SIM categories (e.g. `SIM A`, `SIM BI`, `SIM C1`).
  static String formatGolonganDisplay(String raw) {
    final norm = normalizeGolongan(raw) ?? raw.toUpperCase().trim();
    return 'SIM $norm';
  }

  static final RegExp _simNonNameKeywords = RegExp(
    r'\b(INDONESIA|SURAT|IZIN|IJIN|MENGEMUDI|DRIVING|LICENSE|POLRI|KORLANTAS|KEPOLISIAN|KEPALA|TEMPAT|LAHIR|PLACE|BIRTH|DARAH|BLOOD|PRIA|WANITA|MALE|FEMALE|ALAMAT|ADDRESS|PEKERJAAN|OCCUPATION|BERLAKU|EXPIR|DITERBITKAN|ISSUED|SATPAS|POLDA|POLRES|METRO|GOLONGAN|GOL)\b',
    caseSensitive: false,
  );

  static final RegExp _simNameLabelRegex = RegExp(
    r'^\s*(?:1\s*[.)]?\s*)?(?:NAMA(?:\s*/\s*NAME)?|NAME)\s*[:=\-]?\s*(.*)$',
    caseSensitive: false,
  );

  static String? _cleanSimNameCandidate(String raw) {
    var cleaned = raw
        .replaceAll(RegExp(r'^\s*1\s*[.)]\s*'), '')
        .replaceAll(RegExp(r'^[:=\-./\s]+|[:=\-./\s]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length < 3) return null;
    if (RegExp(r'^[0-9\-\s./]+$').hasMatch(cleaned)) return null;
    if (RegExp(r'^\s*[2-6]\s*[.)]').hasMatch(cleaned)) return null;
    if (_simNonNameKeywords.hasMatch(cleaned)) return null;
    if (RegExp(r'\b\d{2}[-/]\d{2}[-/]\d{4}\b').hasMatch(cleaned)) return null;
    return cleaned.toUpperCase();
  }

  /// Extracts the SIM holder's full name from OCR lines (`1. NAMA : ...`,
  /// Smart SIM `1. NAMA / NAME\n<VALUE>`, or classic `1. <NAME>`).
  static String? _detectNama(
    String rawText,
    RecognizedText? recognizedText,
  ) {
    final List<String> lines = _sortedOcrLines(rawText, recognizedText);

    // 1. Explicit "NAMA" / "NAME" label lines (classic or Smart SIM)
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final labelMatch = _simNameLabelRegex.firstMatch(line);
      if (labelMatch != null) {
        final inline = _cleanSimNameCandidate(labelMatch.group(1) ?? '');
        if (inline != null) return inline;

        for (int j = i + 1; j < lines.length && j <= i + 2; j++) {
          final nextCand = _cleanSimNameCandidate(lines[j]);
          if (nextCand != null) return nextCand;
        }
      }
    }

    // 2. Classic SIM numbered line ("1. VERI VARDIA") without "NAMA" keyword
    for (final rawLine in lines) {
      final line = rawLine.trim();
      final numberedMatch = RegExp(r'^1\s*[.)]\s*(.+)$').firstMatch(line);
      if (numberedMatch != null) {
        final cand = _cleanSimNameCandidate(numberedMatch.group(1)!);
        if (cand != null) return cand;
      }
    }

    return null;
  }

  static List<String> _sortedOcrLines(
    String rawText,
    RecognizedText? recognizedText,
  ) {
    if (recognizedText == null) return rawText.split('\n');
    final allLines = [
      for (final block in recognizedText.blocks) ...block.lines,
    ]..sort((a, b) {
        final dy = a.boundingBox.top.compareTo(b.boundingBox.top);
        return dy != 0 ? dy : a.boundingBox.left.compareTo(b.boundingBox.left);
      });
    return allLines.map((l) => l.text).toList();
  }

  static String? _detectGolongan(
    String rawText,
    RecognizedText? recognizedText,
  ) {
    final List<String> lines = _sortedOcrLines(rawText, recognizedText);

    // Track blood-type lines ("GOL. DARAH : B") so an isolated blood-type letter
    // is never mistaken for a SIM class.
    bool isAdjacentBloodTypeTrap(int idx, String upper) {
      if (upper != 'A' && upper != 'B' && upper != 'O' && upper != 'AB') {
        return false;
      }
      for (int k = idx - 1; k <= idx + 1; k++) {
        if (k < 0 || k >= lines.length || k == idx) continue;
        final neighbor = lines[k].toUpperCase();
        if (neighbor.contains('DARAH') ||
            neighbor.contains('BLOOD') ||
            neighbor.contains('PRIA') ||
            neighbor.contains('WANITA') ||
            neighbor.contains('MALE') ||
            neighbor.contains('FEMALE')) {
          return true;
        }
      }
      return false;
    }

    // Pass 1: Standalone badge lines (most reliable on Polri SIM & Smart SIM)
    for (int i = 0; i < lines.length; i++) {
      final prepared = _preprocessOcrRomanNumerals(lines[i]);
      final upper = prepared.toUpperCase().trim();
      if (upper.isEmpty ||
          _isNonClassLine(upper) ||
          isAdjacentBloodTypeTrap(i, upper)) {
        continue;
      }

      final match = _standaloneClassRegex.firstMatch(upper);
      if (match != null) {
        String rawClass = match.group(1)!;
        // Indonesian SIM never uses plain "B" alone (always BI/BII), whereas blood type "B"
        // frequently wraps onto its own OCR line. Skip bare standalone "B".
        if (rawClass.trim() == 'B' && !upper.contains('SIM')) {
          continue;
        }
        if (!rawClass.toUpperCase().contains('UMUM') && i + 1 < lines.length) {
          final nextUpper = lines[i + 1].toUpperCase().trim();
          if (nextUpper == 'UMUM') {
            rawClass = '$rawClass UMUM';
          }
        }
        final norm = normalizeGolongan(rawClass);
        if (norm != null) return norm;
      }
    }

    // Pass 2: Explicitly labeled lines ("SURAT IZIN MENGEMUDI C", "GOL. B I", "SIM A UMUM")
    for (final line in lines) {
      final prepared = _preprocessOcrRomanNumerals(line);
      final upper = prepared.toUpperCase().trim();
      if (upper.isEmpty || _isNonClassLine(upper)) continue;

      final match = _inlineLabeledClassRegex.firstMatch(upper);
      if (match != null) {
        final norm = normalizeGolongan(match.group(1));
        if (norm != null) return norm;
      }
    }

    // Pass 3: Class token sharing the line with SIM number ("B I 1234-5678-000123")
    for (final line in lines) {
      final prepared = _preprocessOcrRomanNumerals(line);
      final upper = prepared.toUpperCase().trim();
      if (upper.isEmpty || _isNonClassLine(upper)) continue;
      if (RegExp(r'\d{12,16}|\d{4}[-\s]\d{4}[-\s]\d{4}').hasMatch(upper)) {
        final match = _simNumberContextClassRegex.firstMatch(upper);
        if (match != null) {
          final norm = normalizeGolongan(match.group(1));
          if (norm != null) return norm;
        }
      }
    }

    return null;
  }

  /// Validates whether [rawText] represents a valid SIM.
  static SimValidationResult validateFromText(
    String rawText, {
    SimValidationOptions options = const SimValidationOptions(),
    RecognizedText? recognizedText,
  }) {
    final String cleanText = rawText.toUpperCase();

    // 1. Header detection
    bool hasHeader = false;
    for (final kw in simHeaderKeywords) {
      if (cleanText.contains(kw)) {
        hasHeader = true;
        break;
      }
    }
    if (!hasHeader) {
      hasHeader = cleanText.contains('MENGEMUDI') ||
          cleanText.contains('DRIVING') ||
          cleanText.contains('LICENSE') ||
          cleanText.contains('KORLANTAS');
    }

    // 2. Keyword matching
    final List<String> matchedKeywords = [];
    for (final kw in simKeywords) {
      if (cleanText.contains(kw) && !matchedKeywords.contains(kw)) {
        matchedKeywords.add(kw);
      }
    }
    for (final kw in options.customKeywords) {
      final upperKw = kw.toUpperCase();
      if (cleanText.contains(upperKw) && !matchedKeywords.contains(upperKw)) {
        matchedKeywords.add(upperKw);
      }
    }

    // 3. Detect SIM Class / Golongan & Holder Name
    final String? detectedGolongan = _detectGolongan(rawText, recognizedText);
    final bool hasGolongan = detectedGolongan != null;
    final String? detectedNama = _detectNama(rawText, recognizedText);

    // 4. Detect Nomor SIM (12-14 digits classic OR 16 digits NIK-SIM)
    String? detectedNomorSim;
    bool hasNomorSim = false;
    final RegExp numPattern = RegExp(
      r'\b(?:\d{4}[-\s]?\d{4}[-\s]?\d{4}[-\s]?\d{4}|\d{4}[-\s]?\d{4}[-\s]?\d{4,6}|\d{16}|\d{12,14})\b',
    );
    final numMatch = numPattern.firstMatch(rawText);
    if (numMatch != null) {
      detectedNomorSim = numMatch.group(0)?.replaceAll(RegExp(r'[-\s]'), '');
      hasNomorSim = true;
    } else if (recognizedText != null) {
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final t = line.text.toUpperCase();
          if (t.contains('NO.') || t.contains('NOMOR') || t.contains('NO ')) {
            final digits = line.text.filterNumbersOnly();
            if (digits.length >= 10 && digits.length <= 16) {
              detectedNomorSim = digits;
              hasNomorSim = true;
              break;
            }
          }
        }
        if (hasNomorSim) break;
      }
    }

    // 5. Negative document discrimination
    final List<String> missingRequirements = [];

    final bool isLikelyKtp = cleanText.contains('KARTU TANDA PENDUDUK') ||
        (cleanText.contains('NIK') &&
            cleanText.contains('PROVINSI') &&
            !cleanText.contains('MENGEMUDI') &&
            !cleanText.contains('DRIVING') &&
            !cleanText.contains('POLRI'));
    final bool isLikelyKk = cleanText.contains('KARTU KELUARGA');

    if (isLikelyKtp) {
      missingRequirements.add(
          'Dokumen terdeteksi sebagai Kartu Tanda Penduduk (e-KTP), bukan SIM.');
    }
    if (isLikelyKk) {
      missingRequirements
          .add('Dokumen terdeteksi sebagai Kartu Keluarga (KK), bukan SIM.');
    }

    if (!hasHeader && hasNomorSim && !isLikelyKtp && !isLikelyKk) {
      hasHeader = true;
    }

    if (options.requireHeader && !hasHeader) {
      missingRequirements.add('Foto yang Anda unggah bukan dokumen SIM');
    }

    final String? normalizedExpected =
        normalizeGolongan(options.expectedGolongan);
    bool? isGolonganMatch;

    if (normalizedExpected != null) {
      if (!hasGolongan) {
        isGolonganMatch = false;
        missingRequirements.add(
          'Golongan SIM tidak terdeteksi. Pastikan kartu yang difoto adalah ${formatGolonganDisplay(normalizedExpected)}.',
        );
      } else {
        isGolonganMatch = detectedGolongan == normalizedExpected;
        if (!isGolonganMatch) {
          missingRequirements.add(
            'Golongan SIM tidak sesuai: terdaftar ${formatGolonganDisplay(normalizedExpected)}, terbaca ${formatGolonganDisplay(detectedGolongan)}.',
          );
        }
      }
    } else if (options.requireGolongan && !hasGolongan) {
      missingRequirements
          .add('Golongan SIM (A/B/C/D) tidak terdeteksi jelas pada kartu SIM.');
    }

    final String? expectedNameTrimmed = options.expectedName?.trim();
    bool? isNameMatch;
    if (expectedNameTrimmed != null && expectedNameTrimmed.isNotEmpty) {
      isNameMatch = matchesNameInDocument(
        expectedNameTrimmed,
        rawText,
        additionalCandidates: [detectedNama],
        allowAbbreviationAndTitles: true,
      );
      if (!isNameMatch) {
        missingRequirements.add(
          detectedNama != null
              ? 'Nama pada SIM ($detectedNama) tidak sesuai dengan nama KTP Anda.'
              : 'Nama pada SIM tidak terbaca atau tidak sesuai dengan nama KTP Anda.',
        );
      }
    }

    if (options.requireNomorSim && !hasNomorSim) {
      missingRequirements.add(
          'Nomor SIM tidak terdeteksi. Pastikan kartu SIM terbaca tajam tanpa blur.');
    }

    if (matchedKeywords.length < options.minKeywordMatches) {
      missingRequirements.add(
        'Foto bukan dokumen SIM yang valid. Pastikan SIM asli & tidak silau.',
      );
    }

    final bool isValid = missingRequirements.isEmpty;

    double score = 0.0;
    if (hasHeader) score += 0.40;
    if (hasGolongan) score += 0.20;
    if (hasNomorSim) score += 0.20;
    score += (matchedKeywords.length / 8.0).clamp(0.0, 0.20);
    if (!isValid) score = (score * 0.4).clamp(0.0, 0.49);

    final String? failureReason = isValid ? null : missingRequirements.first;

    return SimValidationResult(
      isValid: isValid,
      confidence: double.parse(score.toStringAsFixed(2)),
      hasHeader: hasHeader,
      hasGolongan: hasGolongan,
      golongan: detectedGolongan,
      expectedGolongan: normalizedExpected,
      isGolonganMatch: isGolonganMatch,
      hasNomorSim: hasNomorSim,
      nomorSim: detectedNomorSim,
      nama: detectedNama,
      expectedName: expectedNameTrimmed,
      isNameMatch: isNameMatch,
      matchedKeywordsCount: matchedKeywords.length,
      matchedKeywords: matchedKeywords,
      missingRequirements: missingRequirements,
      failureReason: failureReason,
    );
  }
}
