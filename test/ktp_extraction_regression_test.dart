import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';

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

void main() {
  group('KtpExtractor Regression Tests', () {
    test('Jakarta KTP picks JAKARTA BARAT instead of PROVINSI DKI JAKARTA', () {
      final recognized = _buildRecognized([
        _line('PROVINSI DKI JAKARTA', left: 260, top: 20),
        _line('JAKARTA BARAT', left: 320, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line(':3171234567890123', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 90),
        _line('MIRA SETIAWAN', left: 240, top: 125),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line(': JAKARTA, 18-02-1986', left: 240, top: 155),
        _line('Jenis Kelamin', left: 40, top: 185, width: 130),
        _line(': PEREMPUAN', left: 240, top: 185, width: 140),
        _line('Gol. Darah : B', left: 520, top: 185, width: 120),
        _line('Alamat', left: 40, top: 215, width: 100),
        _line('JL. PASTI CEPAT A7/66', left: 240, top: 215),
        _line('RT/RW', left: 60, top: 245, width: 90),
        _line('007/008', left: 240, top: 245),
        _line('Kel/Desa', left: 60, top: 275, width: 100),
        _line(': PEGADUNGAN', left: 240, top: 275),
        _line('Kecamatan', left: 60, top: 305, width: 110),
        _line('KALIDERES', left: 240, top: 305),
        _line('Agama', left: 40, top: 335, width: 100),
        _line(':ISLAM', left: 240, top: 335),
        _line('Status Perkawinan: KAWIN', left: 40, top: 365, width: 260),
        _line('Pekerjaan', left: 40, top: 395, width: 110),
        _line(': PEGAWAI SWASTA', left: 240, top: 395),
        _line('Kewarganegaraan : WNI', left: 40, top: 425, width: 240),
        _line('JAKARTA BARAT', left: 740, top: 425, width: 180),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line(':22-02- 2017', left: 240, top: 455, width: 160),
        _line('02-12-2012', left: 760, top: 455, width: 140),
      ]);

      final model = KtpExtractor.extractFromOcr(recognized);

      expect(model.province, 'DKI JAKARTA');
      expect(model.city, 'JAKARTA BARAT');
      expect(model.nik, '3171234567890123');
      expect(model.name, 'MIRA SETIAWAN');
      expect(model.placeBirth, 'JAKARTA');
      expect(model.birthDay, '18-02-1986');
      expect(model.gender, 'PEREMPUAN');
      expect(model.bloodType, 'B');
      expect(model.address, 'JL. PASTI CEPAT A7/66');
      expect(model.rt, '007');
      expect(model.rw, '008');
      expect(model.subDistrict, 'PEGADUNGAN');
      expect(model.district, 'KALIDERES');
      expect(model.religion, 'ISLAM');
      expect(model.marital, 'KAWIN');
      expect(model.occupation, 'PEGAWAI SWASTA');
      expect(model.nationality, 'WNI');
      expect(model.validUntil, '22-02-2017');
    });

    test(
        'Gunungkidul KTP preserves WNI from WNE near signature date and avoids fake RW 000',
        () {
      final recognized = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 280, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 90),
        _line('FANES SETIAWAN', left: 240, top: 125),
        _line('TempatTgl LahirGUNUNGKIDUL, 14-01-2003',
            left: 40, top: 155, width: 380),
        _line('Jenis kelamin', left: 40, top: 185, width: 130),
        _line('LAKILAKI', left: 240, top: 185, width: 120),
        _line('Gol. Darah :B', left: 520, top: 185, width: 120),
        _line('Alamat', left: 40, top: 215, width: 100),
        _line('BLEKONANG II', left: 240, top: 215),
        _line('RT/RWE', left: 60, top: 245, width: 90),
        _line('001/00', left: 240, top: 245, width: 110),
        _line('Kel/Desa', left: 60, top: 275, width: 100),
        _line('TEPUS', left: 240, top: 275),
        _line('Kecamatan TEPUS', left: 60, top: 305, width: 220),
        _line('Agama', left: 40, top: 335, width: 100),
        _line('SLAME', left: 240, top: 335),
        _line('Status Perkawinan: BELUMKAWIN', left: 40, top: 365, width: 290),
        _line('Pekerjaan', left: 40, top: 395, width: 110),
        _line('PELAJAR/MAHASISWA', left: 240, top: 395),
        _line('Kewarganegaraan: WNE', left: 40, top: 425, width: 230),
        _line('GUNUNGKIDUL', left: 740, top: 425, width: 180),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line('SEUMUR HIDUP', left: 240, top: 455, width: 170),
        _line('31-01-2020', left: 760, top: 425, width: 140),
      ]);

      final model = KtpExtractor.extractFromOcr(recognized);

      expect(model.nik, '3403071401030001');
      expect(model.name, 'FANES SETIAWAN');
      expect(model.placeBirth, 'GUNUNGKIDUL');
      expect(model.birthDay, '14-01-2003');
      expect(model.gender, 'LAKI-LAKI');
      expect(model.address, 'BLEKONANG II');
      expect(model.rt, '001');
      expect(model.rw, isNull);
      expect(model.subDistrict, 'TEPUS');
      expect(model.district, 'TEPUS');
      expect(model.province, 'DAERAH ISTIMEWA YOGYAKARTA');
      expect(model.city, 'KABUPATEN GUNUNGKIDUL');
      expect(model.religion, 'ISLAM');
      expect(model.marital, 'BELUM KAWIN');
      expect(model.occupation, 'PELAJAR/MAHASISWA');
      expect(model.nationality, 'WNI');
      expect(model.validUntil, 'SEUMUR HIDUP');
      expect(model.isDukcapilReady, isTrue);
      expect(
        model.validationNotes,
        contains('Peringatan: RT/RW tidak terbaca lengkap'),
      );
    });

    test('mergeModels recovers missing edge fields from secondary pass', () {
      const primary = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        birthDay: '14-01-2003',
        placeBirth: 'GUNUNGKIDUL',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG II',
        rt: '001',
        rw: null,
        subDistrict: 'TEPUS',
        district: 'TEPUS',
        province: 'DAERAH ISTIMEWA YOGYAKARTA',
        city: 'KABUPATEN GUNUNGKIDUL',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        occupation: 'PELAJAR/MAHASISWA',
        nationality: null,
        validUntil: 'SEUMUR HIDUP',
      );

      const fallback = KtpModel(
        nik: '3403071401030001',
        rt: '001',
        rw: '007',
        nationality: 'WNI',
      );

      final merged = KtpExtractor.mergeModels(primary, fallback);

      expect(merged.rt, '001');
      expect(merged.rw, '007');
      expect(merged.nationality, 'WNI');
      expect(merged.name, 'FANES SETIAWAN');
      expect(merged.city, 'KABUPATEN GUNUNGKIDUL');
      expect(merged.isDukcapilReady, isTrue);
      expect(
        merged.validationNotes.contains('Peringatan: RT/RW tidak terbaca lengkap'),
        isFalse,
      );
    });

    test('Nationwide Indonesian cities and regencies extract accurately', () {
      final sumut = _buildRecognized([
        _line('PROVINSI SUMATERA UTARA', left: 200, top: 20),
        _line('KAB. DELI SERDANG', left: 240, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('1207261505950002', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('ANDI PRATAMA', left: 240, top: 125),
      ]);
      final mSumut = KtpExtractor.extractFromOcr(sumut);
      expect(mSumut.province, 'SUMATERA UTARA');
      expect(mSumut.city, 'KABUPATEN DELI SERDANG');

      final sulsel = _buildRecognized([
        _line('SULAWESI SELATAN', left: 220, top: 20),
        _line('K0TA MAKASSAR', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('7371102003940001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('RAHMAT HIDAYAT', left: 240, top: 125),
      ]);
      final mSulsel = KtpExtractor.extractFromOcr(sulsel);
      expect(mSulsel.province, 'SULAWESI SELATAN');
      expect(mSulsel.city, 'KOTA MAKASSAR');
    });

    test('Heals noisy province/city OCR typos and blocks spaced birth date from RT/RW', () {
      final recognized = _buildRecognized([
        _line('DAERAHISTIMEWA YOGYAKARIA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUE', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('FANES SETIAWAN', left: 240, top: 125),
        _line('Tempat/Tgl Lahir : GUNUNGKIDUL, 14 011 2003', left: 40, top: 155, width: 420),
        _line('Jenis kelamin : LAKI-LAKI', left: 40, top: 185, width: 260),
      ]);

      final model = KtpExtractor.extractFromOcr(recognized);

      expect(model.province, 'DAERAH ISTIMEWA YOGYAKARTA');
      expect(model.city, 'KABUPATEN GUNUNGKIDUL');
      expect(model.birthDay, '14-01-2003');
      expect(model.rt, isNull);
      expect(model.rw, isNull);
    });

    test('pickBestAndMerge prefers high-confidence NIK-ready candidate over broken crop', () {
      const brokenCrop = KtpModel(
        nik: null,
        name: 'EANES SETIAWANE',
        birthDay: '14 011 2003',
        religion: 'KRISTEN',
        marital: 'KAWIN',
        rt: '014',
        rw: '011',
        confidenceScore: 0.20,
        isDukcapilReady: false,
      );

      const clearPass = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        rt: '001',
        rw: '007',
        confidenceScore: 0.90,
        isDukcapilReady: true,
      );

      final result = KtpExtractor.pickBestAndMerge([brokenCrop, clearPass]);

      expect(result.nik, '3403071401030001');
      expect(result.name, 'FANES SETIAWAN');
      expect(result.birthDay, '14-01-2003');
      expect(result.religion, 'ISLAM');
      expect(result.marital, 'BELUM KAWIN');
      expect(result.rt, '001');
      expect(result.rw, '007');
      expect(result.isDukcapilReady, isTrue);
    });

    test('Heals QL LAHIRP prefix and recovers clipped District initial from Sub-District', () {
      final recognized = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('FANES SETIAWAN', left: 240, top: 125),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('QL LAHIRPGUNUNGKIDUL, 14-01-2003', left: 240, top: 155),
        _line('Jenis Kelamin', left: 40, top: 185, width: 130),
        _line('LAKI-LAKI', left: 240, top: 185),
        _line('Alamat', left: 40, top: 215, width: 100),
        _line('BLEKONANG II', left: 240, top: 215),
        _line('RT/RW', left: 60, top: 245, width: 90),
        _line('001/007', left: 240, top: 245),
        _line('Kel/Desa', left: 60, top: 275, width: 100),
        _line('TEPUS', left: 240, top: 275),
        _line('Kecamatan', left: 60, top: 305, width: 110),
        _line('EPUS', left: 240, top: 305),
      ]);

      final model = KtpExtractor.extractFromOcr(recognized);

      expect(model.placeBirth, 'GUNUNGKIDUL');
      expect(model.district, 'TEPUS');
      expect(model.subDistrict, 'TEPUS');
    });

    test('validateKtpReadability strictly rejects blurry/incomplete KTP with clear messages', () {
      const nonKtp = KtpModel(rawText: 'Halo dunia');
      final resNonKtp = KtpExtractor.validateKtpReadability(nonKtp);
      expect(resNonKtp.isValid, isFalse);
      expect(resNonKtp.errorMessage, contains('bukan e-KTP valid'));

      const badNik = KtpModel(
        nik: '9999000000000000',
        rawText: 'PROVINSI\nNIK 9999000000000000',
      );
      final resBadNik = KtpExtractor.validateKtpReadability(badNik);
      expect(resBadNik.isValid, isFalse);
      expect(resBadNik.errorMessage, contains('kurang jelas terbaca'));

      const partialMissing = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        placeBirth: 'GUNUNGKIDUL',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG II',
        rt: '001',
        rw: null,
        subDistrict: 'TEPUS',
        district: null,
        province: 'DAERAH ISTIMEWA YOGYAKARTA',
        city: 'KABUPATEN GUNUNGKIDUL',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        occupation: 'PELAJAR/MAHASISWA',
        nationality: 'WNI',
        validUntil: 'SEUMUR HIDUP',
        confidenceScore: 0.90,
        isDukcapilReady: true,
        rawText: 'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nNIK 3403071401030001\nNama FANES SETIAWAN',
      );
      final resPartial = KtpExtractor.validateKtpReadability(partialMissing);
      expect(resPartial.isValid, isFalse);
      expect(resPartial.unreadableFields, equals(['RT/RW', 'Kecamatan']));
      expect(resPartial.errorMessage, contains('RT/RW, Kecamatan'));

      // Missing Nama with expectedName reports unreadable Nama rather than mismatch
      const unreadableName = KtpModel(
        nik: '3403071401030001',
        name: null,
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.65,
        isDukcapilReady: false,
        rawText: 'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nNIK 3403071401030001',
      );
      final resUnreadableName = KtpExtractor.validateKtpReadability(
        unreadableName,
        options: const KtpValidationOptions(
          expectedNik: '3403071401030001',
          expectedName: 'FANES SETIAWAN',
        ),
      );
      expect(resUnreadableName.isValid, isFalse);
      expect(resUnreadableName.errorMessage, contains('Nama tidak terbaca'));

      // Complete & clear KTP passes strict validation
      const completeKtp = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        placeBirth: 'GUNUNGKIDUL',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG II',
        rt: '001',
        rw: '007',
        subDistrict: 'TEPUS',
        district: 'TEPUS',
        province: 'DAERAH ISTIMEWA YOGYAKARTA',
        city: 'KABUPATEN GUNUNGKIDUL',
        religion: 'ISLAM',
        marital: 'BELUM KAWIN',
        occupation: 'PELAJAR/MAHASISWA',
        nationality: 'WNI',
        validUntil: 'SEUMUR HIDUP',
        confidenceScore: 1.0,
        isDukcapilReady: true,
        rawText: 'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nNIK 3403071401030001\nNama FANES SETIAWAN',
      );
      final resValid = KtpExtractor.validateKtpReadability(
        completeKtp,
        options: const KtpValidationOptions(
          expectedNik: '3403071401030001',
          expectedName: 'FANES SETIAWAN',
        ),
      );
      expect(resValid.isValid, isTrue);
      expect(resValid.errorMessage, isNull);
    });

    test('DocumentCropper.createZoomedKtpBands generates 4 zoomed bands for landscape KTP and skips portrait', () async {
      final landscapeImg = img.Image(width: 950, height: 600);
      final landscapeFile = File(
        '${Directory.systemTemp.path}/test_ktp_landscape_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await landscapeFile.writeAsBytes(img.encodeJpg(landscapeImg));

      final portraitImg = img.Image(width: 600, height: 950);
      final portraitFile = File(
        '${Directory.systemTemp.path}/test_ktp_portrait_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await portraitFile.writeAsBytes(img.encodeJpg(portraitImg));

      final landscapeBands =
          await DocumentCropper.createZoomedKtpBands(landscapeFile);
      final portraitBands =
          await DocumentCropper.createZoomedKtpBands(portraitFile);

      try {
        expect(landscapeBands.length, 4);
        for (final f in landscapeBands) {
          expect(await f.exists(), isTrue);
        }
        expect(portraitBands, isEmpty);
      } finally {
        for (final f in [landscapeFile, portraitFile, ...landscapeBands, ...portraitBands]) {
          if (await f.exists()) {
            await f.delete();
          }
        }
      }
    });
  });
}
