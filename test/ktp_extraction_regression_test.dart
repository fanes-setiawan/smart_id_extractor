import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:smart_id_extractor/smart_id_extractor.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/utils/ext.dart';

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
        merged.validationNotes
            .contains('Peringatan: RT/RW tidak terbaca lengkap'),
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

    test(
        'Heals noisy province/city OCR typos and blocks spaced birth date from RT/RW',
        () {
      final recognized = _buildRecognized([
        _line('DAERAHISTIMEWA YOGYAKARIA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUE', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('FANES SETIAWAN', left: 240, top: 125),
        _line('Tempat/Tgl Lahir : GUNUNGKIDUL, 14 011 2003',
            left: 40, top: 155, width: 420),
        _line('Jenis kelamin : LAKI-LAKI', left: 40, top: 185, width: 260),
      ]);

      final model = KtpExtractor.extractFromOcr(recognized);

      expect(model.province, 'DAERAH ISTIMEWA YOGYAKARTA');
      expect(model.city, 'KABUPATEN GUNUNGKIDUL');
      expect(model.birthDay, '14-01-2003');
      expect(model.rt, isNull);
      expect(model.rw, isNull);
    });

    test(
        'pickBestAndMerge prefers high-confidence NIK-ready candidate over broken crop',
        () {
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
      expect(result.isStructurallyValid, isTrue);
      // clearPass omits mandatory address/placeBirth/region fields and brokenCrop conflicts on name
      expect(result.isDukcapilReady, isFalse);
    });

    test(
        'Heals QL LAHIRP prefix and recovers clipped District initial from Sub-District',
        () {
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

    test(
        'validateKtpReadability strictly rejects blurry/incomplete KTP with clear messages',
        () {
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
        rawText:
            'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nNIK 3403071401030001\nNama FANES SETIAWAN',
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
        rawText:
            'PROVINSI DAERAH ISTIMEWA YOGYAKARTA\nNIK 3403071401030001\nNama FANES SETIAWAN',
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

    test(
        'DocumentCropper.createZoomedKtpBands generates 4 zoomed bands for landscape KTP and skips portrait',
        () async {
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
        for (final f in [
          landscapeFile,
          portraitFile,
          ...landscapeBands,
          ...portraitBands
        ]) {
          if (await f.exists()) {
            await f.delete();
          }
        }
      }
    });

    test(
        'Name candidate ignores stray colon-gap token while preserving real S-initial names',
        () {
      // Stray single-character colon artifact before aligned value column
      final colonArtifact = _buildRecognized([
        _line('PROVINSI JAWA TENGAH', left: 200, top: 20),
        _line('KABUPATEN KLATEN', left: 240, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3310121005920001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('S', left: 210, top: 125, width: 12),
        _line('PUTRA PRATAMA', left: 240, top: 125),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('DUSUN SARI', left: 240, top: 215),
      ]);
      final modelArtifact = KtpExtractor.extractFromOcr(colonArtifact);
      expect(modelArtifact.name, 'PUTRA PRATAMA');
      expect(modelArtifact.fieldsNeedingVerification, contains('name'));

      // Real Indonesian names starting with S must never lose their S
      final realSName = _buildRecognized([
        _line('PROVINSI JAWA TENGAH', left: 200, top: 20),
        _line('KABUPATEN KLATEN', left: 240, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3310121005920001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('SLAMET RIYADI', left: 240, top: 125),
      ]);
      expect(KtpExtractor.extractFromOcr(realSName).name, 'SLAMET RIYADI');

      // Leading lowercase OCR artifact attached to uppercase word is cleaned
      expect('sANDI WIJAYA'.cleanKtpName(), 'ANDI WIJAYA');

      // Multi-pass consensus resolves minority leading-noise name and flags 1-vs-1 tie
      const noisyPass = KtpModel(
        nik: '3310121005920001',
        name: 'SPUTRA PRATAMA',
        birthDay: '10-05-1992',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.90,
        isDukcapilReady: true,
      );
      const cleanPassA = KtpModel(
        nik: '3310121005920001',
        name: 'PUTRA PRATAMA',
        birthDay: '10-05-1992',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.90,
        isDukcapilReady: true,
      );
      const cleanPassB = KtpModel(
        nik: '3310121005920001',
        name: 'PUTRA PRATAMA',
        birthDay: '10-05-1992',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.90,
        isDukcapilReady: true,
      );
      final consensus =
          KtpExtractor.pickBestAndMerge([noisyPass, cleanPassA, cleanPassB]);
      expect(consensus.name, 'PUTRA PRATAMA');

      final tieConflict =
          KtpExtractor.pickBestAndMerge([noisyPass, cleanPassA]);
      expect(tieConflict.fieldsNeedingVerification, contains('name'));
      expect(tieConflict.confidenceScore, lessThan(1.0));
    });

    test(
        'Address preserves Roman numeral III across split tokens, multiline wrap, and multi-pass',
        () {
      // Split tokens on same row ("DUSUN SARI" + "III")
      final splitSameRow = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 200, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3201011005920001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('DUSUN SARI', left: 240, top: 215, width: 120),
        _line('III', left: 370, top: 215, width: 30),
        _line('RT/RW', left: 60, top: 245, width: 90),
        _line('001/007', left: 240, top: 245),
      ]);
      expect(
          KtpExtractor.extractFromOcr(splitSameRow).address, 'DUSUN SARI III');

      // Adjacent split Roman tokens ("DUSUN SARI I" + "II")
      final splitRomanParts = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 200, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3201011005920001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('DUSUN SARI I', left: 240, top: 215, width: 125),
        _line('II', left: 368, top: 215, width: 20),
        _line('RT/RW', left: 60, top: 245, width: 90),
        _line('001/007', left: 240, top: 245),
      ]);
      expect(
        KtpExtractor.extractFromOcr(splitRomanParts).address,
        'DUSUN SARI III',
      );

      // Multi-line wrapped address before RT/RW
      final wrappedAddress = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 200, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3201011005920001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('JL. MERDEKA', left: 240, top: 215, width: 140),
        _line('BLOK III', left: 240, top: 240, width: 100),
        _line('RT/RW', left: 60, top: 270, width: 90),
        _line('002/004', left: 240, top: 270),
      ]);
      expect(
        KtpExtractor.extractFromOcr(wrappedAddress).address,
        'JL. MERDEKA BLOK III',
      );

      // Multi-pass picks complete Roman numeral III over truncated I
      const truncatedPass = KtpModel(
        nik: '3201011005920001',
        name: 'ANDI PRATAMA',
        address: 'DUSUN SARI I',
        birthDay: '10-05-1992',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.90,
        isDukcapilReady: true,
      );
      const completePass = KtpModel(
        nik: '3201011005920001',
        name: 'ANDI PRATAMA',
        address: 'DUSUN SARI III',
        birthDay: '10-05-1992',
        gender: 'LAKI-LAKI',
        confidenceScore: 0.85,
        isDukcapilReady: true,
      );
      final merged =
          KtpExtractor.pickBestAndMerge([truncatedPass, completePass]);
      expect(merged.address, 'DUSUN SARI III');
    });

    test(
        'Normalizes LAK-LAKI and variant gender OCR typos using valid dictionary',
        () {
      for (final variant in [
        'LAK-LAKI',
        'LAK - LAKI',
        'LAK–LAKI',
        'LAK1-LAKI',
        'LAKI-LAK',
      ]) {
        final recognized = _buildRecognized([
          _line('PROVINSI JAWA TIMUR', left: 200, top: 20),
          _line('KOTA SURABAYA', left: 240, top: 50),
          _line('NIK', left: 40, top: 90, width: 80),
          _line('3578011005920001', left: 240, top: 90),
          _line('Nama', left: 40, top: 125, width: 80),
          _line('BUDI SANTOSO', left: 240, top: 125),
          _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
          _line('SURABAYA, 10-05-1992', left: 240, top: 155),
          _line('Jenis Kelamin', left: 40, top: 185, width: 130),
          _line(variant, left: 240, top: 185),
          _line('Alamat', left: 40, top: 215, width: 90),
          _line('JL. PEMUDA NO. 5', left: 240, top: 215),
          _line('RT/RW', left: 60, top: 245, width: 90),
          _line('001/002', left: 240, top: 245),
        ]);
        final model = KtpExtractor.extractFromOcr(recognized);
        expect(model.gender, 'LAKI-LAKI', reason: 'Variant: $variant');
        expect(model.confidenceScore, lessThan(1.0));
        expect(model.fieldConfidences['gender'], lessThan(0.90));
      }
    });

    test(
        'Multiple dates in document do not leak signature or expiry date into birthDay',
        () {
      // Case 1: Tempat/Tgl Lahir readable alongside signature date & Berlaku Hingga date
      final withAllDates = _buildRecognized([
        _line('PROVINSI JAWA TENGAH', left: 200, top: 20),
        _line('KABUPATEN SLEMAN', left: 240, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3404011005920001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('ARI WIBOWO', left: 240, top: 125),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('SLEMAN, 10-05-1992', left: 240, top: 155),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line('22-02-2017', left: 240, top: 455, width: 150),
        _line('SLEMAN', left: 740, top: 425, width: 160),
        _line('31-01-2020', left: 740, top: 455, width: 160),
      ]);
      final modelAll = KtpExtractor.extractFromOcr(withAllDates);
      expect(modelAll.birthDay, '10-05-1992');
      expect(modelAll.validUntil, '22-02-2017');

      // Case 2: Tempat/Tgl Lahir missing & NIK unreadable -> signature/expiry dates must NOT become birthDay
      final unreadableBirthAndNik = _buildRecognized([
        _line('PROVINSI JAWA TENGAH', left: 200, top: 20),
        _line('KABUPATEN SLEMAN', left: 240, top: 50),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('ARI WIBOWO', left: 240, top: 125),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line('22-02-2017', left: 240, top: 455, width: 150),
        _line('31-01-2020', left: 740, top: 455, width: 160),
      ]);
      final modelNoBirth = KtpExtractor.extractFromOcr(unreadableBirthAndNik);
      expect(modelNoBirth.birthDay, isNull);
      expect(modelNoBirth.validUntil, '22-02-2017');
    });

    test(
        'Ignores external OCR noise outside identity fields and separates confidence metrics',
        () {
      final noisyExternal = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('BUDI SANTOSO', left: 240, top: 125),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('GUNUNGKIDUL, 14-01-2003', left: 240, top: 155),
        _line('Jenis Kelamin', left: 40, top: 185, width: 130),
        _line('LAKI-LAKI', left: 240, top: 185),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('BLEKONANG III', left: 240, top: 215),
        _line('Pekerjaan', left: 40, top: 395, width: 110),
        _line('BELUM/TIDAK BEKERJA', left: 240, top: 395),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line('SEUMUR HIDUP', left: 240, top: 455),
        // Noise outside right/bottom identity column
        _line('ARIU', left: 740, top: 360, width: 80),
        _line('ENOUDUH KART', left: 720, top: 390, width: 180),
        _line('GUNUNGKIDUL', left: 740, top: 425, width: 170),
        _line('31-01-2020', left: 740, top: 455, width: 150),
      ]);

      final model = KtpExtractor.extractFromOcr(noisyExternal);

      // Noise must never bleed into identity fields or trigger false-positive religion/marital
      expect(model.name, 'BUDI SANTOSO');
      expect(model.address, 'BLEKONANG III');
      expect(model.birthDay, '14-01-2003');
      expect(model.religion,
          isNull); // Must not guess KRISTEN from KABUPATEN or BUDDHA from BUDI
      expect(model.marital,
          isNull); // Must not guess BELUM KAWIN from BELUM/TIDAK BEKERJA
      expect(model.occupation, 'BELUM/TIDAK BEKERJA');

      // Separated confidence & verification flags: missing RT/RW prevents 100% score
      expect(model.confidenceScore, lessThan(1.0));
      expect(model.pipelineConfidence, lessThan(1.0));
      expect(model.textConfidence, closeTo(0.90, 0.05));
      expect(model.fieldValidationConfidence, lessThan(1.0));
      expect(model.addressMatchConfidence, lessThan(1.0));
      expect(model.fieldsNeedingVerification, contains('rtRw'));
    });

    test(
        'Final audit: mergeModels flags multi-pass conflicts and NIK region never overwrites mismatched address/city',
        () {
      // 1. mergeModels flags conflicting name & non-prefix address, but allows clean extension
      const passA = KtpModel(
        nik: '3403071401030001',
        name: 'SPUTRA PRATAMA',
        address: 'JL. MERDEKA NO. 1',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        rt: '001',
        rw: '002',
      );
      const passB = KtpModel(
        nik: '3403071401030001',
        name: 'PUTRA PRATAMA',
        address: 'JL. SUDIRMAN NO. 9',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        rt: '001',
        rw: '002',
      );
      final mergedConflict = KtpExtractor.mergeModels(passA, passB);
      expect(mergedConflict.fieldsNeedingVerification, contains('name'));
      expect(mergedConflict.fieldsNeedingVerification, contains('address'));
      expect(mergedConflict.confidenceScore, lessThan(1.0));

      // 2. Domicile city/province/address differing from NIK prefix is NOT overwritten
      final movedCitizen = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 200, top: 20),
        _line('KOTA BANDUNG', left: 240, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90), // DIY Gunungkidul NIK
        _line('Nama', left: 40, top: 125, width: 80),
        _line('ANDI WIJAYA', left: 240, top: 125),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('BANDUNG, 14-01-2003', left: 240, top: 155),
        _line('Jenis Kelamin', left: 40, top: 185, width: 130),
        _line('LAKI-LAKI', left: 240, top: 185),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('JL. DAGO NO. 12', left: 240, top: 215),
        _line('RT/RW', left: 60, top: 245, width: 90),
        _line('003/004', left: 240, top: 245),
      ]);
      final movedModel = KtpExtractor.extractFromOcr(movedCitizen);
      expect(movedModel.province, 'JAWA BARAT');
      expect(movedModel.city, 'KOTA BANDUNG');
      expect(movedModel.address, 'JL. DAGO NO. 12');
      expect(movedModel.fieldsNeedingVerification, contains('province'));
      expect(
        movedModel.validationNotes,
        contains('Peringatan: Teks provinsi berbeda dengan kode wilayah NIK'),
      );
    });

    test(
        'Bug 1 (P0): Marital status handles BELMKAWIN and BEL LMKAWIN without flipping to KAWIN',
        () {
      for (final rawMarital in [
        'Status Perkawinan: BELMKAWIN',
        'Status Perkawinan: BELUMKAWIN',
        'Perkawinan BEL LMKAWIN',
        'BELM KAWIN',
      ]) {
        final recognized = _buildRecognized([
          _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
          _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
          _line('NIK', left: 40, top: 90, width: 80),
          _line('3403071401030001', left: 240, top: 90),
          _line('Nama', left: 40, top: 125, width: 80),
          _line('FANES SETIAWAN', left: 240, top: 125),
          _line(rawMarital, left: 40, top: 365, width: 280),
          _line('Pekerjaan', left: 40, top: 395, width: 110),
          _line('BELUM/TIDAK BEKERJA', left: 240, top: 395),
        ]);
        final model = KtpExtractor.extractFromOcr(recognized);
        expect(model.marital, 'BELUM KAWIN', reason: 'Input: $rawMarital');
        expect(model.occupation, 'BELUM/TIDAK BEKERJA');
      }

      // Valid KAWIN still extracts as KAWIN
      final married = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 180, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3201011401900001', left: 240, top: 90),
        _line('Status Perkawinan: KAWIN', left: 40, top: 365, width: 260),
      ]);
      expect(KtpExtractor.extractFromOcr(married).marital, 'KAWIN');
    });

    test(
        'Bug 2 (P0): NIK fallback runs before birthDay/gender decode and parses spaced date 14-01 2003',
        () {
      // Case A: NIK only recovered via fallback (e.g. D -> 0) and birthDay/gender missing in OCR text
      final nikViaFallback = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('IK', left: 40, top: 90, width: 40),
        _line('3403071401030D01', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('FANES SETIAWAN', left: 240, top: 125),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('BLEKONANG II', left: 240, top: 215),
      ]);
      final modelFallback = KtpExtractor.extractFromOcr(nikViaFallback);
      expect(modelFallback.nik, '3403071401030001');
      expect(modelFallback.birthDay, '14-01-2003');
      expect(modelFallback.gender, 'LAKI-LAKI');
      expect(modelFallback.fieldsNeedingVerification, contains('nik'));
      expect(modelFallback.fieldsNeedingVerification, contains('birthDay'));
      expect(modelFallback.fieldsNeedingVerification, contains('gender'));

      // Case B: Spaced birth date "14-01 2003" inside Tempat/Tgl Lahir context
      final spacedBirthDate = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('giLahirGUNUNGKIDUL, 14-01 2003', left: 240, top: 155),
      ]);
      final modelSpaced = KtpExtractor.extractFromOcr(spacedBirthDate);
      expect(modelSpaced.birthDay, '14-01-2003');
      expect(modelSpaced.placeBirth, 'GUNUNGKIDUL');

      // Case C: Implausible 16-digit NIK must NOT decode birthDay/gender
      final invalidNik = _buildRecognized([
        _line('NIK', left: 40, top: 90, width: 80),
        _line('0151044157140441', left: 240, top: 90),
        _line('Nama', left: 40, top: 125, width: 80),
        _line('ANDI WIJAYA', left: 240, top: 125),
      ]);
      final modelInvalid = KtpExtractor.extractFromOcr(invalidNik);
      expect(modelInvalid.birthDay, isNull);
      expect(modelInvalid.gender, isNull);
    });

    test(
        'Bug 3 (P0): Address stops before RT/RW digits (# 00100) and garbled Kel/Kec rows while keeping valid numbers/Romans',
        () {
      // Address must NOT absorb '# 00100' when RT/RW label is damaged ('RIRWE')
      final rtRwFragmentBelow = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('BLEKONANG', left: 240, top: 215, width: 130),
        _line('# 00100', left: 240, top: 242, width: 90),
        _line('KelDeSE', left: 60, top: 270, width: 90),
        _line('TEPUS', left: 240, top: 270),
      ]);
      expect(
          KtpExtractor.extractFromOcr(rtRwFragmentBelow).address, 'BLEKONANG');

      // Address must NOT absorb subDistrict/district ('EPUS') when label 'KelDeSE' is garbled
      final garbledLabelRow = _buildRecognized([
        _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
        _line('KABUPATEN GUNUNGKIDUL', left: 260, top: 50),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3403071401030001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('BLEKONANG III', left: 240, top: 215, width: 160),
        _line('KelDeSE', left: 60, top: 242, width: 90),
        _line('EPUS', left: 240, top: 242, width: 80),
      ]);
      expect(
        KtpExtractor.extractFromOcr(garbledLabelRow).address,
        'BLEKONANG III',
      );

      // Valid multi-line address with street number + Roman numeral still joins properly
      final validMultiLineAddress = _buildRecognized([
        _line('PROVINSI JAWA BARAT', left: 180, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3201011401900001', left: 240, top: 90),
        _line('Alamat', left: 40, top: 215, width: 90),
        _line('JL. MERDEKA NO. 10', left: 240, top: 215, width: 190),
        _line('BLOK III', left: 240, top: 240, width: 100),
        _line('RT/RW', left: 60, top: 270, width: 90),
        _line('001/002', left: 240, top: 270),
      ]);
      expect(
        KtpExtractor.extractFromOcr(validMultiLineAddress).address,
        'JL. MERDEKA NO. 10 BLOK III',
      );
    });

    test(
        'Bug 4 (P1): Place of birth strips giLahir/GLAHI typos without corrupting GIANYAR',
        () {
      for (final rawBirth in [
        'GILAHIRGUNUNGKIDUL, 14-01-2003',
        'giLahirGUNUNGKIDUL, 14-01-2003',
        'GLAHI GUNUNGKIDUL, 14-01-2003',
      ]) {
        final recognized = _buildRecognized([
          _line('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', left: 180, top: 20),
          _line('NIK', left: 40, top: 90, width: 80),
          _line('3403071401030001', left: 240, top: 90),
          _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
          _line(rawBirth, left: 240, top: 155, width: 320),
        ]);
        expect(
          KtpExtractor.extractFromOcr(recognized).placeBirth,
          'GUNUNGKIDUL',
          reason: 'Input: $rawBirth',
        );
      }

      // Real city starting with GI must NOT be truncated
      final gianyar = _buildRecognized([
        _line('PROVINSI BALI', left: 180, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('5104011005920001', left: 240, top: 90),
        _line('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
        _line('GIANYAR, 10-05-1992', left: 240, top: 155, width: 250),
      ]);
      expect(KtpExtractor.extractFromOcr(gianyar).placeBirth, 'GIANYAR');
    });

    test(
        'Bug 5 (P1): ValidUntil prefers SEUMUR HIDUP on Hingga line and rejects signature date 31-01-2020',
        () {
      // Single-pass: "Hingga SEUMUR HIDUP" followed by signature date "31-01-2020" below
      final splitHinggaPass = _buildRecognized([
        _line('IK', left: 40, top: 90, width: 40),
        _line('3403071401030001', left: 240, top: 90),
        _line('Hingga SEUMUR HIDUP', left: 40, top: 455, width: 250),
        _line('GUNUNGKIDUL', left: 740, top: 465, width: 160),
        _line('31-01-2020', left: 740, top: 482, width: 140),
      ]);
      expect(
        KtpExtractor.extractFromOcr(splitHinggaPass).validUntil,
        'SEUMUR HIDUP',
      );

      // Multi-pass merge: SEUMUR HIDUP from fallback beats signature date 31-01-2020 in primary
      const primaryWithSigDate = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        validUntil: '31-01-2020',
      );
      const fallbackWithSeumur = KtpModel(
        nik: '3403071401030001',
        validUntil: 'SEUMUR HIDUP',
      );
      expect(
        KtpExtractor.pickBestAndMerge(
          [primaryWithSigDate, fallbackWithSeumur],
        ).validUntil,
        'SEUMUR HIDUP',
      );

      // Legacy KTP with explicit date inline on Berlaku Hingga row still preserves date
      final legacyDatedKtp = _buildRecognized([
        _line('PROVINSI DKI JAKARTA', left: 200, top: 20),
        _line('NIK', left: 40, top: 90, width: 80),
        _line('3171231802860001', left: 240, top: 90),
        _line('Berlaku Hingga', left: 40, top: 455, width: 140),
        _line(': 22-02-2017', left: 240, top: 455, width: 150),
        _line('02-12-2012', left: 760, top: 455, width: 140),
      ]);
      expect(
          KtpExtractor.extractFromOcr(legacyDatedKtp).validUntil, '22-02-2017');
    });

    test(
        'Audit isDukcapilReady: distinguishes isStructurallyValid from isDukcapilReady across all 8 readiness cases',
        () {
      List<TextLine> fullKtpLines({
        String province = 'PROVINSI JAWA TENGAH',
        String city = 'KABUPATEN PEKALONGAN',
        String nik = '3326091003780012',
        String name = 'AMAT FAOZI',
        String birth = 'PEKALONGAN, 10-03-1978',
        String gender = 'LAKI-LAKI',
        String address = 'DUSUN KAUMAN',
        String rtRw = '002/005',
        String subDistrict = 'KESESI',
        String district = 'KESESI',
        bool includeOptional = true,
        double confidence = 0.92,
      }) {
        TextLine cline(String text,
            {required double left, required double top, double width = 200}) {
          return TextLine(
            text: text,
            elements: const [],
            boundingBox: Rect.fromLTWH(left, top, width, 22),
            recognizedLanguages: const ['id'],
            cornerPoints: [
              Point<int>(left.round(), top.round()),
              Point<int>((left + width).round(), top.round()),
              Point<int>((left + width).round(), (top + 22).round()),
              Point<int>(left.round(), (top + 22).round()),
            ],
            confidence: confidence,
            angle: 0.0,
          );
        }

        return [
          if (province.isNotEmpty) cline(province, left: 200, top: 20),
          if (city.isNotEmpty) cline(city, left: 240, top: 50),
          cline('NIK', left: 40, top: 90, width: 80),
          if (nik.isNotEmpty) cline(nik, left: 240, top: 90),
          cline('Nama', left: 40, top: 125, width: 80),
          if (name.isNotEmpty) cline(name, left: 240, top: 125),
          cline('Tempat/Tgl Lahir', left: 40, top: 155, width: 150),
          if (birth.isNotEmpty) cline(birth, left: 240, top: 155, width: 260),
          cline('Jenis Kelamin', left: 40, top: 185, width: 130),
          if (gender.isNotEmpty) cline(gender, left: 240, top: 185, width: 140),
          if (address.isNotEmpty) ...[
            cline('Alamat', left: 40, top: 215, width: 90),
            cline(address, left: 240, top: 215),
          ],
          if (rtRw.isNotEmpty) ...[
            cline('RT/RW', left: 60, top: 245, width: 90),
            cline(rtRw, left: 240, top: 245),
          ],
          if (subDistrict.isNotEmpty) ...[
            cline('Kel/Desa', left: 60, top: 275, width: 100),
            cline(subDistrict, left: 240, top: 275),
          ],
          if (district.isNotEmpty) ...[
            cline('Kecamatan', left: 60, top: 305, width: 110),
            cline(district, left: 240, top: 305),
          ],
          if (includeOptional) ...[
            cline('Agama', left: 40, top: 335, width: 100),
            cline('ISLAM', left: 240, top: 335),
            cline('Status Perkawinan: KAWIN', left: 40, top: 365, width: 260),
            cline('Pekerjaan', left: 40, top: 395, width: 110),
            cline('PEDAGANG', left: 240, top: 395),
            cline('Kewarganegaraan : WNI', left: 40, top: 425, width: 240),
            cline('Berlaku Hingga: SEUMUR HIDUP',
                left: 40, top: 455, width: 280),
          ],
        ];
      }

      // 1. Wrong NIK digit (3329093003780012 vs printed birth date 10-03-1978,
      //    or Sample #1 low-conf NIK & birthDay both misread consistently as 30)
      final nikMismatch = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(
          nik: '3329093003780012',
          birth: 'PEKALONGAN, 10-03-1978',
        )),
      );
      expect(nikMismatch.isStructurallyValid, isTrue);
      expect(nikMismatch.isDukcapilReady, isFalse);
      expect(nikMismatch.fieldsNeedingVerification,
          containsAll(['nik', 'birthDay']));

      final sample1LowConf = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(
          nik: '3329093003780012',
          birth: 'PEKALONGAN 8, 30-03-1978',
          confidence: 0.55,
        )),
      );
      expect(sample1LowConf.placeBirth, 'PEKALONGAN');
      expect(sample1LowConf.isStructurallyValid, isTrue);
      expect(sample1LowConf.isDukcapilReady, isFalse);
      expect(
        sample1LowConf.fieldsNeedingVerification,
        containsAll(['nik', 'birthDay', 'placeBirth']),
      );

      // 2. Wrong birth date but structurally valid calendar format
      final birthMismatch = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(
          nik: '3326091003780012',
          birth: 'PEKALONGAN, 15-04-1978',
        )),
      );
      expect(birthMismatch.isStructurallyValid, isTrue);
      expect(birthMismatch.isDukcapilReady, isFalse);
      expect(birthMismatch.fieldsNeedingVerification, contains('birthDay'));

      // 3. NIK produced via ambiguous O/0, l/1, or fallback L/6 normalization
      for (final noisyNik in [
        '3326O91003780012',
        '332609l003780012',
        '2105042L049500O1',
      ]) {
        final normNikModel = KtpExtractor.extractFromOcr(
          _buildRecognized(fullKtpLines(
            province: noisyNik.startsWith('21')
                ? 'PROVINSI KEPULAUAN RIAU'
                : 'PROVINSI JAWA TENGAH',
            city: noisyNik.startsWith('21')
                ? 'KABUPATEN KEPULAUAN ANAMBAS'
                : 'KABUPATEN PEKALONGAN',
            nik: noisyNik,
            birth: noisyNik.startsWith('21')
                ? 'MENGKAIT, 26-04-1995'
                : 'PEKALONGAN, 10-03-1978',
          )),
        );
        expect(normNikModel.isStructurallyValid, isTrue, reason: noisyNik);
        expect(normNikModel.isDukcapilReady, isFalse, reason: noisyNik);
        expect(
          normNikModel.fieldsNeedingVerification,
          contains('nik'),
          reason: noisyNik,
        );
      }

      // 4. Birth date derived via NIK decode fallback (no date in Tempat/Tgl Lahir)
      final decodedBirthModel = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(birth: 'PEKALONGAN')),
      );
      expect(decodedBirthModel.birthDay, '10-03-1978');
      expect(decodedBirthModel.isStructurallyValid, isTrue);
      expect(decodedBirthModel.isDukcapilReady, isFalse);
      expect(decodedBirthModel.fieldsNeedingVerification, contains('birthDay'));

      // 5. Multi-pass OCR conflict (e.g. different NIK or Name across passes)
      final passA =
          KtpExtractor.extractFromOcr(_buildRecognized(fullKtpLines()));
      final passB = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(nik: '3326093003780012')),
      );
      final conflictMerged = KtpExtractor.pickBestAndMerge([passA, passB]);
      expect(conflictMerged.isStructurallyValid, isTrue);
      expect(conflictMerged.isDukcapilReady, isFalse);
      expect(conflictMerged.fieldsNeedingVerification, contains('nik'));
      expect(
        conflictMerged.validationNotes,
        contains(
            'Peringatan: Kandidat NIK berbeda antar pass OCR; perlu verifikasi'),
      );

      // 6. Mandatory field missing (e.g. address missing, or name missing)
      final missingAddress = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(address: '')),
      );
      expect(missingAddress.isStructurallyValid, isTrue);
      expect(missingAddress.isDukcapilReady, isFalse);

      final missingName = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(name: '')),
      );
      expect(missingName.isStructurallyValid, isFalse);
      expect(missingName.isDukcapilReady, isFalse);

      // 7. Optional fields missing (religion/marital/occupation/nationality/validUntil/bloodType)
      final missingOptional = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(includeOptional: false)),
      );
      expect(missingOptional.isStructurallyValid, isTrue);
      expect(missingOptional.isDukcapilReady, isTrue);

      // 8. Fully valid data without verification needs
      final cleanReady = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines()),
      );
      expect(cleanReady.fieldsNeedingVerification, isEmpty);
      expect(cleanReady.isStructurallyValid, isTrue);
      expect(cleanReady.isDukcapilReady, isTrue);

      // 9. Multi-pass conflict on name and address separately also blocks Dukcapil readiness
      final nameDiffPass = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(name: 'AMAD FAOZI')),
      );
      final nameConflict =
          KtpExtractor.pickBestAndMerge([cleanReady, nameDiffPass]);
      expect(nameConflict.isStructurallyValid, isTrue);
      expect(nameConflict.isDukcapilReady, isFalse);
      expect(nameConflict.fieldsNeedingVerification, contains('name'));

      final addrDiffPass = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(address: 'JL. MERDEKA NO. 9')),
      );
      final addrConflict =
          KtpExtractor.pickBestAndMerge([cleanReady, addrDiffPass]);
      expect(addrConflict.isStructurallyValid, isTrue);
      expect(addrConflict.isDukcapilReady, isFalse);
      expect(addrConflict.fieldsNeedingVerification, contains('address'));

      // 10. Multi-pass merge + consensus override preserves carried NIK normalization warning & readiness flags
      final normalizedPass = KtpExtractor.extractFromOcr(
        _buildRecognized(fullKtpLines(nik: '3326O91003780012')),
      );
      final otherNamePass = KtpExtractor.extractFromOcr(
        _buildRecognized(
            fullKtpLines(nik: '3326O91003780012', name: 'AMAD FAOZI')),
      );
      final mergedWithOverride =
          KtpExtractor.pickBestAndMerge([normalizedPass, otherNamePass]);
      expect(mergedWithOverride.isStructurallyValid, isTrue);
      expect(mergedWithOverride.isDukcapilReady, isFalse);
      expect(
        mergedWithOverride.fieldsNeedingVerification,
        containsAll(['nik', 'name']),
      );
      expect(
        mergedWithOverride.validationNotes,
        contains(
            'Peringatan: NIK hasil normalisasi/fallback OCR; perlu verifikasi'),
      );
    });

    test(
        'Final audit validateKtpReadability: decouples photo quality from isDukcapilReady and rejects blurry/dark/cropped photos',
        () {
      // Blurry / dark OCR read: structurally valid core and fields populated via fallback/low conf,
      // yet low textConfidence (< 0.60) / fieldValidationConfidence (< 0.65) must be rejected.
      const blurryOrDarkModel = KtpModel(
        nik: '3326091003780012',
        name: 'AMAT FAOZI',
        placeBirth: 'PEKALONGAN',
        birthDay: '10-03-1978',
        gender: 'LAKI-LAKI',
        address: 'DUSUN KAUMAN',
        rt: '002',
        rw: '005',
        subDistrict: 'KESESI',
        district: 'KESESI',
        province: 'JAWA TENGAH',
        city: 'KABUPATEN PEKALONGAN',
        religion: 'ISLAM',
        marital: 'KAWIN',
        occupation: 'PEDAGANG',
        nationality: 'WNI',
        validUntil: 'SEUMUR HIDUP',
        confidenceScore: 0.90,
        pipelineConfidence: 1.0,
        textConfidence: 0.52,
        fieldValidationConfidence: 0.58,
        isStructurallyValid: true,
        isDukcapilReady: false,
        rawText: 'PROVINSI JAWA TENGAH\nNIK 3326091003780012\nNama AMAT FAOZI',
      );
      expect(
        KtpExtractor.validateKtpReadability(blurryOrDarkModel).isValid,
        isFalse,
      );

      // Dark / cropped bottom edge: structurally valid core, < 3 secondary fields readable
      const croppedBottomModel = KtpModel(
        nik: '3326091003780012',
        name: 'AMAT FAOZI',
        placeBirth: 'PEKALONGAN',
        birthDay: '10-03-1978',
        gender: 'LAKI-LAKI',
        address: 'DUSUN KAUMAN',
        rt: '002',
        rw: '005',
        subDistrict: 'KESESI',
        district: 'KESESI',
        province: 'JAWA TENGAH',
        city: 'KABUPATEN PEKALONGAN',
        religion: 'ISLAM',
        confidenceScore: 0.95,
        pipelineConfidence: 0.92,
        textConfidence: 0.88,
        fieldValidationConfidence: 0.86,
        isStructurallyValid: true,
        isDukcapilReady: false,
        rawText: 'PROVINSI JAWA TENGAH\nNIK 3326091003780012\nNama AMAT FAOZI',
      );
      expect(
        KtpExtractor.validateKtpReadability(croppedBottomModel).isValid,
        isFalse,
      );

      // Clear bright uncropped photo where only NIK was O/0 normalized (isDukcapilReady == false):
      // photo readability passes so user isn't forced into endless photo retakes,
      // while isDukcapilReady stays false for form verification.
      const clearPhotoNeedsNikCheck = KtpModel(
        nik: '3326091003780012',
        name: 'AMAT FAOZI',
        placeBirth: 'PEKALONGAN',
        birthDay: '10-03-1978',
        gender: 'LAKI-LAKI',
        address: 'DUSUN KAUMAN',
        rt: '002',
        rw: '005',
        subDistrict: 'KESESI',
        district: 'KESESI',
        province: 'JAWA TENGAH',
        city: 'KABUPATEN PEKALONGAN',
        religion: 'ISLAM',
        marital: 'KAWIN',
        occupation: 'PEDAGANG',
        nationality: 'WNI',
        validUntil: 'SEUMUR HIDUP',
        confidenceScore: 0.95,
        pipelineConfidence: 1.0,
        textConfidence: 0.90,
        fieldValidationConfidence: 0.85,
        fieldsNeedingVerification: ['nik'],
        isStructurallyValid: true,
        isDukcapilReady: false,
        rawText: 'PROVINSI JAWA TENGAH\nNIK 3326091003780012\nNama AMAT FAOZI',
      );
      expect(
        KtpExtractor.validateKtpReadability(clearPhotoNeedsNikCheck).isValid,
        isTrue,
      );

      // Equatable equality considers isStructurallyValid and isDukcapilReady
      expect(
        const KtpModel(nik: '3326091003780012', isStructurallyValid: true),
        isNot(equals(const KtpModel(
            nik: '3326091003780012', isStructurallyValid: false))),
      );
    });
  });

  group('High-Res Crop Geometry & Field Isolation Regression Tests', () {
    TextLine rectLine(String text, double l, double t, double r, double b,
        {double conf = 0.78}) {
      return TextLine(
        text: text,
        elements: const [],
        boundingBox: Rect.fromLTRB(l, t, r, b),
        recognizedLanguages: const ['id'],
        cornerPoints: [
          Point<int>(l.round(), t.round()),
          Point<int>(r.round(), t.round()),
          Point<int>(r.round(), b.round()),
          Point<int>(l.round(), b.round()),
        ],
        confidence: conf,
        angle: 0.0,
      );
    }

    test(
        'High-res 2374x1497 slightly tilted crop maps Name, PlaceBirth, Address, RT/RW without bleeding',
        () {
      final recognized = _buildRecognized([
        rectLine('NIK', 89, 214, 250, 293, conf: 0.82),
        rectLine('Nama', 86, 358, 245, 420, conf: 0.82),
        rectLine('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', 394, 33, 1940, 198,
            conf: 0.73),
        rectLine('KABUPATEN GUNUNGKIDUL', 658, 138, 1644, 257, conf: 0.81),
        rectLine('Jenis kelamin', 84, 497, 450, 567, conf: 0.78),
        rectLine('Alamat', 88, 564, 280, 625, conf: 0.79),
        rectLine('Tempatfgl LahirGUNUNGKIDL, 14-01-2003', 116, 426, 1420, 547,
            conf: 0.77),
        rectLine('RT/RW', 218, 636, 420, 698, conf: 0.60),
        rectLine('Kel/Desa', 217, 706, 473, 773, conf: 0.73),
        rectLine('340307140103000l', 572, 245, 1520, 375, conf: 0.64),
        rectLine('Agama', 80, 844, 276, 907, conf: 0.88),
        rectLine('FANES SETIAWAN', 597, 390, 1157, 467, conf: 0.73),
        rectLine('LAKELAKI', 647, 523, 930, 590, conf: 0.52),
        rectLine(':BLEKONANG Ill', 602, 592, 1074, 662, conf: 0.63),
        rectLine('001/007', 659, 660, 856, 718, conf: 0.65),
        rectLine('TEPUS', 660, 725, 848, 786, conf: 0.52),
        rectLine('KecamatanTEPUS', 218, 779, 838, 852, conf: 0.75),
        rectLine('ISAME', 642, 857, 856, 917, conf: 0.43),
        rectLine('Status Perkawinan: BEUMKANIN', 80, 910, 1067, 985,
            conf: 0.80),
        rectLine('Pekerjaan', 81, 976, 362, 1044, conf: 0.89),
        rectLine('Kewarganegaraan: WNE', 81, 1046, 785, 1118, conf: 0.81),
        rectLine('Gol. Darah B', 1132, 548, 1513, 611, conf: 0.71),
        rectLine('PELAJAR/MAHASISWA', 599, 988, 1289, 1054, conf: 0.75),
        rectLine('Berlaku HinggaSEUMUR HIDUP', 110, 1111, 1118, 1187,
            conf: 0.80),
        rectLine('GUNUNGKIDUL', 1749, 1037, 2150, 1089, conf: 0.80),
        rectLine('31-01-2020', 1823, 1094, 2092, 1140, conf: 0.83),
      ]);

      final result = KtpExtractor.extractFromOcr(recognized);
      expect(result.nik, '3403071401030001');
      expect(result.name, 'FANES SETIAWAN');
      expect(result.placeBirth, isNot('LAKELAKI'));
      expect(result.placeBirth, isNot('3403071401030001'));
      expect(result.placeBirth, 'GUNUNGKIDL');
      expect(result.birthDay, '14-01-2003');
      expect(result.gender, 'LAKI-LAKI');
      expect(result.address, isNotNull);
      expect(result.address, contains('BLEKONANG'));
      expect(result.address, isNot(contains('PROVINSI')));
      expect(result.rt, '001');
      expect(result.rw, '007');
      expect(result.subDistrict, 'TEPUS');
      expect(result.district, 'TEPUS');
      expect(result.fieldsNeedingVerification, containsAll(['nik', 'gender']));
      expect(result.isDukcapilReady, isFalse);
    });

    test('Province text is never assigned to name', () {
      final recognized = _buildRecognized([
        rectLine('Nama', 80, 180, 220, 220),
        rectLine('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', 80, 240, 720, 280),
        rectLine('KABUPATEN GUNUNGKIDUL', 80, 290, 520, 330),
        rectLine('NIK', 80, 120, 180, 160),
        rectLine('3403071401030001', 260, 120, 560, 160),
      ]);

      final result = KtpExtractor.extractFromOcr(recognized);
      expect(result.name, isNull);
      expect(result.isDukcapilReady, isFalse);
    });

    test('16-digit NIK is never assigned to placeBirth', () {
      final recognized = _buildRecognized([
        rectLine('NIK', 80, 100, 180, 130),
        rectLine('TempatAg Lahir', 80, 180, 280, 210),
        rectLine('3403071401030001', 80, 220, 420, 255),
      ]);

      final result = KtpExtractor.extractFromOcr(recognized);
      expect(result.placeBirth, isNull);
      expect(result.isDukcapilReady, isFalse);
    });

    test('TEMPAT LAHIR / TEMPATAG LAHIR label is never assigned as value', () {
      final recognized = _buildRecognized([
        rectLine('TempatAg Lahir', 80, 180, 280, 210),
        rectLine('Kel/Desa', 80, 220, 240, 250),
        rectLine('TempatAg Lahir', 260, 255, 500, 285),
        rectLine('Kecamatan', 80, 300, 260, 330),
        rectLine('TEPUS', 280, 300, 420, 330),
      ]);

      final result = KtpExtractor.extractFromOcr(recognized);
      expect(result.placeBirth, isNull);
      expect(result.subDistrict, isNull);
      expect(result.isDukcapilReady, isFalse);
    });

    test('Address is never filled with repeated province header text', () {
      final recognized = _buildRecognized([
        rectLine('Alamat', 80, 220, 220, 250),
        rectLine('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', 80, 260, 720, 290),
        rectLine('PROVINSI DAERAH ISTIMEWA YOGYAKARTA', 80, 295, 720, 325),
        rectLine('NIK', 80, 100, 180, 130),
        rectLine('3403071401030001', 260, 100, 560, 130),
      ]);

      final result = KtpExtractor.extractFromOcr(recognized);
      expect(result.address, isNull);
      expect(result.isDukcapilReady, isFalse);

      // Multi-pass merge also never replaces a valid address with header noise
      const cleanPass = KtpModel(
        nik: '3403071401030001',
        name: 'FANES SETIAWAN',
        placeBirth: 'GUNUNGKIDUL',
        birthDay: '14-01-2003',
        gender: 'LAKI-LAKI',
        address: 'BLEKONANG III',
      );
      const noisyPass = KtpModel(
        nik: '3403071401030001',
        name: 'PROVINSI DAERAH ISTIMEWA YOGYAKARTA',
        placeBirth: '3403071401030001',
        address:
            'PROVINSI DAERAH ISTIMEWA YOGYAKARTA PROVINSI DAERAH ISTIMEWA YOGYAKARTA',
      );
      final merged = KtpExtractor.pickBestAndMerge([noisyPass, cleanPass]);
      expect(merged.name, 'FANES SETIAWAN');
      expect(merged.placeBirth, 'GUNUNGKIDUL');
      expect(merged.address, 'BLEKONANG III');
    });
  });
}
