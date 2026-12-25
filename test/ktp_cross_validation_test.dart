import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/ktp_region_data.dart';

TextLine _line(
  String text, {
  required double left,
  required double top,
  double width = 200,
  double height = 22,
}) {
  return TextLine(
    text: text,
    elements: const [],
    boundingBox: Rect.fromLTWH(left, top, width, height),
    recognizedLanguages: const ['id'],
    cornerPoints: [
      Point<int>(left.round(), top.round()),
      Point<int>((left + width).round(), top.round()),
      Point<int>((left + width).round(), (top + height).round()),
      Point<int>(left.round(), (top + height).round()),
    ],
    confidence: 0.9,
    angle: 0.0,
  );
}

RecognizedText _buildRecognized(List<TextLine> lines) {
  final fullText = lines.map((l) => l.text).join('\n');
  final block = TextBlock(
    text: fullText,
    lines: lines,
    boundingBox: const Rect.fromLTWH(0, 0, 1000, 630),
    recognizedLanguages: const ['id'],
    cornerPoints: const [
      Point<int>(0, 0),
      Point<int>(1000, 0),
      Point<int>(1000, 630),
      Point<int>(0, 630),
    ],
  );
  return RecognizedText(text: fullText, blocks: [block]);
}

KtpModel _extractSample({
  required String nik,
  required String gender,
  required String birthDate,
}) {
  final recognized = _buildRecognized([
    _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 260, top: 20),
    _line('KABUPATEN GUNUNGKIDUL', left: 300, top: 50),
    _line('NIK', left: 40, top: 90, width: 80),
    _line(': $nik', left: 240, top: 90),
    _line('Nama', left: 40, top: 125, width: 90),
    _line(': FANES SETIAWAN', left: 240, top: 125),
    _line('Tempat/Tgl Lahir', left: 40, top: 160, width: 160),
    _line(': YOGYAKARTA, $birthDate', left: 240, top: 160),
    _line('Jenis Kelamin', left: 40, top: 195, width: 140),
    _line(': $gender', left: 240, top: 195),
    _line('Alamat', left: 40, top: 230, width: 90),
    _line(': JL. MERDEKA NO. 1', left: 240, top: 230),
    _line('RT/RW', left: 40, top: 265, width: 90),
    _line(': 001/002', left: 240, top: 265),
  ]);
  return KtpExtractor.extractFromOcr(recognized);
}

void main() {
  group('Smart Cross-Validation (KtpRegionData)', () {
    test('Resolves province code correctly from NIK', () {
      expect(
          KtpRegionData.getProvinceByCode('34'), 'DAERAH ISTIMEWA YOGYAKARTA');
      expect(KtpRegionData.getProvinceByCode('32'), 'JAWA BARAT');
      expect(KtpRegionData.getProvinceByCode('31'), 'DKI JAKARTA');
      expect(KtpRegionData.getProvinceByCode('35'), 'JAWA TIMUR');
      expect(KtpRegionData.getProvinceByCode('51'), 'BALI');
    });

    test('Resolves regency / city code correctly from NIK', () {
      expect(KtpRegionData.getRegencyByCode('3403'), 'KABUPATEN GUNUNGKIDUL');
      expect(KtpRegionData.getRegencyByCode('3404'), 'KABUPATEN SLEMAN');
      expect(KtpRegionData.getRegencyByCode('3201'), 'KABUPATEN BOGOR');
      expect(KtpRegionData.getRegencyByCode('3171'),
          'KOTA ADMINISTRASI JAKARTA SELATAN');
    });

    test('Matches OCR province with NIK province code', () {
      expect(
        KtpRegionData.isProvinceMatching(
            '3403071401030001', 'DAERAH ISTIMEWA YOGYAKARTA'),
        isTrue,
      );
      expect(
        KtpRegionData.isProvinceMatching(
            '3403071401030001', 'PROVINSI DAERAH ISTIMEWA YOGYAKARTA'),
        isTrue,
      );
      expect(
        KtpRegionData.isProvinceMatching(
            '3201010101900001', 'PROVINSI JAWA BARAT'),
        isTrue,
      );
      expect(
        KtpRegionData.isProvinceMatching('3201010101900001', 'JAWA TIMUR'),
        isFalse,
      );
    });

    test('KtpModel holds confidenceScore and isDukcapilReady flags', () {
      const model = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.95,
        isDukcapilReady: true,
      );

      expect(model.confidenceScore, 0.95);
      expect(model.isDukcapilReady, isTrue);
    });
  });

  group('NIK Cross-Validation Notes & Boundary Tests', () {
    test('Gender matches NIK produces no gender mismatch note', () {
      final model = _extractSample(
        nik: '3403071401030001',
        gender: 'LAKI-LAKI',
        birthDate: '14-01-2003',
      );
      expect(model.gender, 'LAKI-LAKI');
      expect(
        model.validationNotes.any((n) => n.contains('Jenis kelamin')),
        isFalse,
      );
      expect(model.confidenceScore, 1.0);
    });

    test('Gender mismatches NIK adds validationNote without auto-correcting',
        () {
      final model = _extractSample(
        nik: '3403071401030001', // day 14 -> LAKI-LAKI
        gender: 'PEREMPUAN',
        birthDate: '14-01-2003',
      );
      expect(model.gender, 'PEREMPUAN');
      expect(
        model.validationNotes.any((n) =>
            n.contains('Jenis kelamin (PEREMPUAN) tidak sesuai dengan NIK')),
        isTrue,
      );
      expect(model.confidenceScore, 0.90);
    });

    test('Birth date matches NIK produces no birth date mismatch note', () {
      final model = _extractSample(
        nik: '3403075401030001', // day 54 -> 14, PEREMPUAN
        gender: 'PEREMPUAN',
        birthDate: '14-01-2003',
      );
      expect(model.birthDay, '14-01-2003');
      expect(
        model.validationNotes.any((n) => n.contains('Tanggal lahir')),
        isFalse,
      );
      expect(model.confidenceScore, 1.0);
    });

    test(
        'Birth date mismatches NIK adds validationNote without auto-correcting',
        () {
      final model = _extractSample(
        nik: '3403071401030001', // expected 14-01
        gender: 'LAKI-LAKI',
        birthDate: '20-02-2003',
      );
      expect(model.birthDay, '20-02-2003');
      expect(
        model.validationNotes.any((n) =>
            n.contains('Tanggal lahir (20-02-2003) tidak sesuai dengan NIK')),
        isTrue,
      );
      expect(model.confidenceScore, 0.90);
    });

    test(
        'Confidence score at exact 0.80 boundary when both gender and birthDate mismatch',
        () {
      final model = _extractSample(
        nik: '3403071401030001',
        gender: 'PEREMPUAN',
        birthDate: '20-02-2003',
      );
      // 1.00 - 0.10 (gender) - 0.10 (birthDate) = 0.80
      expect(model.confidenceScore, 0.80);
      expect(model.gender, 'PEREMPUAN');
      expect(model.birthDay, '20-02-2003');
      expect(
        model.validationNotes.any((n) => n.contains('Jenis kelamin')),
        isTrue,
      );
      expect(
        model.validationNotes.any((n) => n.contains('Tanggal lahir')),
        isTrue,
      );
    });
  });
}
