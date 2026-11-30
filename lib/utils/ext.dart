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
    'tempattgl',
    'tempat tgl lahir',
    'jenis',
    'kelamin',
    'jenis kelamin',
    'alamat',
    'rtrw',
    'rt/rw',
    'rt',
    'rw',
    'keldesa',
    'kel/desa',
    'kelurahan',
    'desa',
    'kecamatan',
    'kecamalan',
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

  static bool _isPureLabel(String text) {
    final cleaned = text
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
    final double top = line.boundingBox.top;
    final double bottom = line.boundingBox.bottom;
    final double height = bottom - top;
    // Gunakan toleransi vertikal yang fleksibel terhadap kemiringan/variasi baris KTP (~50% tinggi teks)
    final double verticalTolerance = (height * 0.50).clamp(6.0, 20.0);
    final double minLeft = line.boundingBox.left + 5;

    final List<TextLine> result = [];

    for (final block in blocks) {
      for (final textLine in block.lines) {
        final centerY =
            (textLine.boundingBox.bottom + textLine.boundingBox.top) / 2;
        final lineCenterY = (top + bottom) / 2;

        if ((centerY - lineCenterY).abs() <= verticalTolerance &&
            textLine.text != line.text &&
            textLine.boundingBox.left >= minLeft &&
            !_isPureLabel(textLine.text)) {
          result.add(textLine);
        }
      }
    }

    if (result.isEmpty) return null;

    // Ambil textLine paling dekat ke kanan label
    return result.reduce((a, b) {
      final leftA = a.boundingBox.left;
      final leftB = b.boundingBox.left;
      return leftA < leftB ? a : b;
    });
  }

  /// Menemukan nilai field KTP dengan strategi berlapis:
  /// 1. Cek teks di sebelah kanan (inline) secara spasial terlebih dahulu
  /// 2. Cek apakah value ada di baris yang sama setelah membuang kata kunci key
  String? findKtpFieldValue(TextLine line, String key) {
    // 1. Cek apakah ada TextLine di sebelah kanan label pada baris yang sama (inline)
    final inlineLine = findInline(line);
    if (inlineLine != null) {
      final cleanedInline = inlineLine.text.cleanKtpValue();
      if (cleanedInline.isNotEmpty && !_isPureLabel(cleanedInline)) {
        return cleanedInline;
      }
    }

    // 2. Jika key dan value berada di satu TextLine yang sama (misal "Nama : FANES SETIAWAN")
    // Bersihkan kata kunci spesifik 'key' dari awal
    final rawText = line.text.trim();
    final lowerRaw = rawText.toLowerCase();
    final lowerKey = key.toLowerCase();

    if (lowerRaw.startsWith(lowerKey)) {
      final remainder = rawText.substring(key.length);
      final cleaned = remainder.cleanKtpValue();
      if (cleaned.isNotEmpty && !_isPureLabel(cleaned)) {
        return cleaned;
      }
    }

    // Fallback pembersihan label prefix umum
    final cleanedSameLine = line.text.removeKtpLabelPrefix().cleanKtpValue();
    if (cleanedSameLine.isNotEmpty && !_isPureLabel(cleanedSameLine)) {
      return cleanedSameLine;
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
    'tempat/tgl',
    'tempattgl',
    'tempat lahir',
    'tgl lahir',
    'kel/desa',
    'kel./desa',
    'kel / desa',
    'kelurahan',
    'keldesa',
    'kecamatan',
    'kecamalan',
    'pekerjaan',
    'pekeriaan',
    'alamat',
    'rt/rw',
    'rt / rw',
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
            firstChar == '.') {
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
  /// - DDMMYY tanggal lahir (DD 1-31 untuk pria, 41-71 untuk wanita karena +40)
  /// - Bulan lahir 01-12
  /// - 4-digit nomor urut (tidak boleh 0000)
  ///
  /// Menolak noise teks OCR yang kebetulan memiliki 16 digit angka.
  bool get isPlausibleNik {
    if (!RegExp(r'^\d{16}$').hasMatch(this)) return false;
    final int province = int.parse(substring(0, 2));
    final int day = int.parse(substring(6, 8));
    final int month = int.parse(substring(8, 10));
    final bool dayOk = (day >= 1 && day <= 31) || (day >= 41 && day <= 71);
    return province >= 11 &&
        dayOk &&
        month >= 1 &&
        month <= 12 &&
        substring(12) != '0000';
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
    final dateRegex = RegExp(r'(\d{1,2})[\-\/\.](\d{1,2})[\-\/\.](\d{4})');
    final match = dateRegex.firstMatch(normalized);

    if (match != null) {
      final dayStr = match.group(1)!.padLeft(2, '0');
      final monthStr = match.group(2)!.padLeft(2, '0');
      final yearStr = match.group(3)!;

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

  /// Ekstraksi & normalisasi cerdas pasangan RT/RW dari teks baris OCR.
  ///
  /// Sangat ringan (zero memory overhead) menggunakan regex terarah:
  /// - Menangani pemisah standar: '/', '\', '|', '-', ':', atau spasi ('001/007', '001 007')
  /// - Menangani teks 6 digit yang menempel tanpa pemisah ('001007' -> '001' / '007')
  /// - Menangani karakter ambigu OCR numerik ('O'/'D' -> '0', 'I'/'l'/'|' -> '1', 'B' -> '8')
  /// - Memastikan padding 3 digit standar e-KTP (misal '1/7' -> '001' / '007')
  /// - Koreksi edge-case angka 0 vs 1 (misal '000' yang tidak ada di RT Indonesia)
  Map<String, String>? parseRtRwCandidate() {
    String raw = removeKtpLabelPrefix().cleanKtpValue();
    if (raw.isEmpty) return null;

    // Bersihkan kata label 'rt' atau 'rw' yang muncul di tengah teks (misal: "RT 003 RW 008" -> "003 / 008")
    raw = raw
        .replaceAll(RegExp(r'\brt\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\brw\b', caseSensitive: false), '/');

    // Normalisasi karakter OCR yang sering tertukar di area nomor RT/RW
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

    // 1. Pola dengan pemisah: 1-3 digit (pemisah) 1-3 digit
    // Contoh: "001/007", "001 / 007", "001-007", "001 007", "1/7"
    final sepMatch = RegExp(r'\b(\d{1,3})\s*[\/\\\|\:\-\.\s]\s*(\d{1,3})\b')
        .firstMatch(normalized);
    if (sepMatch != null) {
      String rt = sepMatch.group(1)!;
      String rw = sepMatch.group(2)!;

      // Koreksi jika RT terbaca 000 padahal RW valid (tidak ada RT 000 di administrasi RI)
      if (rt == '000' || rt == '00' || rt == '0') {
        rt = '001';
      }

      return {
        'rt': rt.padLeft(3, '0'),
        'rw': rw.padLeft(3, '0'),
      };
    }

    // 2. Pola 6 digit angka menempel tanpa pemisah (misal: "001007")
    final stickMatch = RegExp(r'\b(\d{3})(\d{3})\b').firstMatch(normalized);
    if (stickMatch != null) {
      String rt = stickMatch.group(1)!;
      String rw = stickMatch.group(2)!;

      if (rt == '000') rt = '001';

      return {
        'rt': rt,
        'rw': rw,
      };
    }

    // 3. Pola 4 digit angka menempel (misal: "0107" -> RT 01 RW 07)
    final stick4Match = RegExp(r'\b(\d{2})(\d{2})\b').firstMatch(normalized);
    if (stick4Match != null) {
      String rt = stick4Match.group(1)!;
      String rw = stick4Match.group(2)!;

      if (rt == '00') rt = '01';

      return {
        'rt': rt.padLeft(3, '0'),
        'rw': rw.padLeft(3, '0'),
      };
    }

    return null;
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
