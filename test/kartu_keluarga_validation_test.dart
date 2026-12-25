import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:smart_id_extractor/utils/document_cropper.dart';
import 'package:smart_id_extractor/smart_id_extractor.dart';

void main() {
  const sampleValidKkText = '''
REPUBLIK INDONESIA
KARTU KELUARGA
No. 3201010101010001
Nama Kepala Keluarga : AHMAD DAHLAN
Alamat : JL. MERDEKA NO. 45
RT/RW : 003/005
Desa/Kelurahan : SUKAMAJU
Kecamatan : CIBINONG
Kabupaten/Kota : KABUPATEN BOGOR
Kode Pos : 16911
Provinsi : JAWA BARAT

Tabel Anggota Keluarga:
No  Nama Lengkap        NIK               Jenis Kelamin  Agama
1   AHMAD DAHLAN        3201010203800001  LAKI-LAKI      ISLAM
2   SITI AMINAH         3201014506820002  PEREMPUAN      ISLAM
3   MUHAMMAD RIZKY      3201011210080003  LAKI-LAKI      ISLAM

Status Hubungan Dalam Keluarga:
1   KEPALA KELUARGA
2   ISTERI
3   ANAK
''';

  const sampleKtpText = '''
PROVINSI DAERAH ISTIMEWA YOGYAKARTA
KABUPATEN GUNUNGKIDUL
NIK : 3403071401030001
Nama : FANES SETIAWAN
Tempat/Tgl Lahir : GUNUNGKIDUL, 14-01-2003
Jenis Kelamin : LAKI-LAKI
Alamat : BLEKONANG
RT/RW : 001/007
Agama : ISLAM
Status Perkawinan : BELUM KAWIN
Pekerjaan : PELAJAR/MAHASISWA
Kewarganegaraan : WNI
Berlaku Hingga : SEUMUR HIDUP
''';

  const samplePassportText = '''
P<IDNSETIAWAN<<FANES<<<<<<<<<<<<<<<<<<<<<<<<
A1234567<3IDN0301148M31013143403071401030001
''';

  group('Kartu Keluarga Validation Tests', () {
    test('Validates authentic Kartu Keluarga with default options successfully',
        () {
      final result =
          KtpExtractor.validateKartuKeluargaFromText(sampleValidKkText);

      expect(result.isValid, isTrue);
      expect(result.hasHeader, isTrue);
      expect(result.hasNomorKk, isTrue);
      expect(result.nomorKk, equals('3201010101010001'));
      expect(result.hasKepalaKeluarga, isTrue);
      expect(result.hasAddress, isTrue);
      expect(result.missingRequirements, isEmpty);
      expect(result.confidence, greaterThanOrEqualTo(0.85));

      // Check extracted fields
      final data = result.data;
      expect(data, isNotNull);
      expect(data?.nomorKk, equals('3201010101010001'));
      expect(data?.namaKepalaKeluarga, equals('AHMAD DAHLAN'));
      expect(data?.alamat, equals('JL. MERDEKA NO. 45'));
      expect(data?.rt, equals('003'));
      expect(data?.rw, equals('005'));
      expect(data?.desaKelurahan, equals('SUKAMAJU'));
      expect(data?.kecamatan, equals('CIBINONG'));
      expect(data?.kabupatenKota, equals('BOGOR'));
      expect(data?.provinsi, equals('JAWA BARAT'));
      expect(data?.kodePos, equals('16911'));

      // Check extracted family members
      expect(data?.anggotaKeluarga.length, greaterThanOrEqualTo(2));
      expect(
        data?.anggotaKeluarga.any((m) => m.nik == '3201010203800001'),
        isTrue,
      );
    });

    test('Fails validation when Nomor KK is missing and requireNomorKk is true',
        () {
      const textWithoutKkNumber = '''
REPUBLIK INDONESIA
KARTU KELUARGA
Nama Kepala Keluarga : AHMAD DAHLAN
Alamat : JL. MERDEKA NO. 45
RT/RW : 003/005
Desa/Kelurahan : SUKAMAJU
Kecamatan : CIBINONG
''';

      final result = KtpExtractor.validateKartuKeluargaFromText(
        textWithoutKkNumber,
        options: const KartuKeluargaValidationOptions(requireNomorKk: true),
      );

      expect(result.isValid, isFalse);
      expect(result.hasNomorKk, isFalse);
      expect(result.nomorKk, isNull);
      expect(
        result.missingRequirements
            .any((m) => m.contains('Nomor Kartu Keluarga')),
        isTrue,
      );
    });

    test('Passes validation without Nomor KK when requireNomorKk is false', () {
      const textWithoutKkNumber = '''
REPUBLIK INDONESIA
KARTU KELUARGA
Nama Kepala Keluarga : AHMAD DAHLAN
Alamat : JL. MERDEKA NO. 45
RT/RW : 003/005
Desa/Kelurahan : SUKAMAJU
Kecamatan : CIBINONG
''';

      final result = KtpExtractor.validateKartuKeluargaFromText(
        textWithoutKkNumber,
        options: const KartuKeluargaValidationOptions(
          requireNomorKk: false,
          requireHeader: true,
          minKeywordMatches: 2,
        ),
      );

      expect(result.isValid, isTrue);
      expect(result.hasNomorKk, isFalse);
      expect(result.nomorKk, isNull);
    });

    test('Fails validation when header KARTU KELUARGA is missing', () {
      const textWithoutHeader = '''
No. 3201010101010001
Nama Kepala Keluarga : AHMAD DAHLAN
Alamat : JL. MERDEKA NO. 45
RT/RW : 003/005
Desa/Kelurahan : SUKAMAJU
''';

      final result = KtpExtractor.validateKartuKeluargaFromText(
        textWithoutHeader,
        options: const KartuKeluargaValidationOptions(requireHeader: true),
      );

      expect(result.isValid, isFalse);
      expect(result.hasHeader, isFalse);
      expect(
        result.missingRequirements.any((m) => m.contains('KARTU KELUARGA')),
        isTrue,
      );
    });

    test('Rejects KTP document as Kartu Keluarga', () {
      final result = KtpExtractor.validateKartuKeluargaFromText(sampleKtpText);

      expect(result.isValid, isFalse);
      expect(result.hasHeader, isFalse);
      expect(result.missingRequirements, isNotEmpty);
    });

    test('Rejects Passport document as Kartu Keluarga', () {
      final result =
          KtpExtractor.validateKartuKeluargaFromText(samplePassportText);

      expect(result.isValid, isFalse);
      expect(result.hasHeader, isFalse);
      expect(result.hasNomorKk, isFalse);
      expect(result.missingRequirements, isNotEmpty);
    });

    test('Custom keyword requirement validation', () {
      const kkWithoutCustomWord = sampleValidKkText;

      final result = KtpExtractor.validateKartuKeluargaFromText(
        kkWithoutCustomWord,
        options: const KartuKeluargaValidationOptions(
          customKeywords: ['KEMENDAGRI', 'TTE'],
        ),
      );

      expect(result.isValid, isFalse);
      expect(
        result.missingRequirements.any((m) => m.contains('KEMENDAGRI')),
        isTrue,
      );
      expect(
        result.missingRequirements.any((m) => m.contains('TTE')),
        isTrue,
      );
    });

    test('extractKartuKeluargaFromText extracts full model correctly', () {
      final model =
          KtpExtractor.extractKartuKeluargaFromText(sampleValidKkText);

      expect(model.nomorKk, equals('3201010101010001'));
      expect(model.namaKepalaKeluarga, equals('AHMAD DAHLAN'));
      expect(model.alamat, equals('JL. MERDEKA NO. 45'));
      expect(model.rt, equals('003'));
      expect(model.rw, equals('005'));
      expect(model.kecamatan, equals('CIBINONG'));
      expect(model.provinsi, equals('JAWA BARAT'));
    });

    test(
        'DocumentCropper excludes surrounding browser and keyboard noise for KK',
        () {
      TextLine mk(
          String text, double left, double top, double right, double bottom) {
        return TextLine(
          text: text,
          elements: const [],
          boundingBox: Rect.fromLTRB(left, top, right, bottom),
          recognizedLanguages: const ['id'],
          cornerPoints: [
            Point<int>(left.round(), top.round()),
            Point<int>(right.round(), top.round()),
            Point<int>(right.round(), bottom.round()),
            Point<int>(left.round(), bottom.round()),
          ],
          confidence: 0.9,
          angle: 0.0,
        );
      }

      final lines = [
        mk('Edit View History Bookmarks', 40, 20, 900, 50),
        mk('https://disdukcapil.bulelengkab.go.id/apa-itu-kartu-keluarga-kk',
            40, 60, 920, 90),
        mk('Dinas Kependudukan dan Pencatatan Sipil Beranda Profil', 40, 110,
            940, 150),
        mk('KARTU KELUARGA', 340, 240, 660, 275),
        mk('No. 3272071604130001', 360, 280, 640, 305),
        mk('Nama Kepala Keluarga : ANDRIANTO', 80, 320, 420, 340),
        mk('Alamat : KP. PARUNG', 80, 345, 360, 365),
        mk('Kabupaten/Kota : KOTA SUKABUMI', 620, 320, 920, 340),
        mk('Provinsi : JAWA BARAT', 620, 345, 920, 365),
        mk('NAMA LENGKAP NIK JENIS KELAMIN AGAMA PEKERJAAN', 80, 390, 920, 415),
        mk('ANDRIANTO 3272071604130001 LAKI-LAKI ISLAM', 80, 420, 920, 445),
        mk('KEPALA KELUARGA', 380, 620, 540, 645),
        mk('DIKELUARKAN TANGGAL', 80, 620, 260, 645),
        mk('Apa itu Kartu Keluarga (KK)?', 360, 740, 640, 770),
        mk('2 3 4 5 6 7 8', 100, 920, 900, 960),
        mk('W E R T Y U I', 120, 980, 880, 1020),
      ];

      final recognized = RecognizedText(
        text: lines.map((l) => l.text).join('\n'),
        blocks: [
          TextBlock(
            text: lines.map((l) => l.text).join('\n'),
            lines: lines,
            boundingBox: const Rect.fromLTRB(40, 20, 940, 1020),
            recognizedLanguages: const ['id'],
            cornerPoints: const [
              Point<int>(40, 20),
              Point<int>(940, 20),
              Point<int>(940, 1020),
              Point<int>(40, 1020),
            ],
          ),
        ],
      );

      final bounds = DocumentCropper.computeDocumentUvBounds(
        recognized,
        SmartDocumentType.kartuKeluarga,
      );

      expect(bounds, isNotNull);
      expect(bounds!.top, greaterThan(180));
      expect(bounds.bottom, lessThan(720));
      expect(bounds.left, lessThan(80));
      expect(bounds.right, greaterThan(920));
    });
  });

  group('Kartu Keluarga Identity Cross-Validation Tests', () {
    test('Passes when Nomor KK, NIK, and Nama all match registered data', () {
      final result = KtpExtractor.validateKartuKeluargaFromText(
        sampleValidKkText,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3201014506820002',
          expectedName: 'SITI AMINAH',
        ),
      );

      expect(result.isValid, isTrue);
      expect(result.isNomorKkMatch, isTrue);
      expect(result.isNikPresent, isTrue);
      expect(result.isNamePresent, isTrue);
      expect(result.missingRequirements, isEmpty);
    });

    test('Fails when Nomor KK on document differs from registered Nomor KK',
        () {
      final result = KtpExtractor.validateKartuKeluargaFromText(
        sampleValidKkText,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3171999900001111',
          expectedNik: '3201014506820002',
          expectedName: 'SITI AMINAH',
        ),
      );

      expect(result.isValid, isFalse);
      expect(result.isNomorKkMatch, isFalse);
      expect(result.missingRequirements.any((m) => m.contains('Nomor KK')),
          isTrue);
    });

    test('Fails when NIK from KTP is not listed in the KK', () {
      final result = KtpExtractor.validateKartuKeluargaFromText(
        sampleValidKkText,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3171234567890123',
          expectedName: 'SITI AMINAH',
        ),
      );

      expect(result.isValid, isFalse);
      expect(result.isNomorKkMatch, isTrue);
      expect(result.isNikPresent, isFalse);
      expect(result.isNamePresent, isTrue);
    });

    test(
        'Fails when Nama matches no contiguous row even if parts appear in different rows',
        () {
      const multiRowText = '''
REPUBLIK INDONESIA
KARTU KELUARGA
No. 3201010101010001
Nama Kepala Keluarga : BUDI SETIAWAN
Alamat : JL. MERDEKA
RT/RW : 001/002
1   BUDI SETIAWAN     3201010203800001  LAKI-LAKI
2   MIRA DEWI         3201014506820002  PEREMPUAN
''';
      final result = KtpExtractor.validateKartuKeluargaFromText(
        multiRowText,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3201014506820002',
          expectedName: 'MIRA SETIAWAN',
        ),
      );

      expect(result.isValid, isFalse);
      expect(result.isNamePresent, isFalse);
    });

    test(
        'Handles column-separated OCR text, wrapped names, and -NO surnames safely',
        () {
      const columnSeparatedKk = '''
REPUBLIK INDONESIA
KARTU KELUARGA
No. 3201 0101 0101 0001
Nama Kepala Keluarga : SUTRISNO HADI
Alamat : JL. MELATI
RT/RW : 001/002
DESA : SUKAMAJU
Nama Lengkap
SUTRISNO
HADI
FANES
SETIANAN
NIK
3201010203800001
3403 0714 0103 0001
''';
      final result = KtpExtractor.validateKartuKeluargaFromText(
        columnSeparatedKk,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3403071401030001',
          expectedName: 'FANES SETIAWAN',
        ),
      );

      expect(result.nomorKk, equals('3201010101010001'));
      expect(result.isValid, isTrue);
      expect(result.isNomorKkMatch, isTrue);
      expect(result.isNikPresent, isTrue);
      expect(result.isNamePresent, isTrue);
    });

    test(
        'Rescues faint OCR NIK digit lookalikes (O->0, l/I->1) and name titles/abbreviations when NIK matches',
        () {
      const fadedAndAbbreviatedKk = '''
REPUBLIK INDONESIA
KARTU KELUARGA
No. 3201010101010001
Nama Kepala Keluarga : AHMAD DAHLAN
Alamat : JL. MERDEKA NO. 45
RT/RW : 003/005
1   MUHAMMAD RIZKY PRATAMA   32O1011210O8000l   LAKI-LAKI
2   AHMAD SUHERMAN           3201010203800001   LAKI-LAKI
''';
      final result1 = KtpExtractor.validateKartuKeluargaFromText(
        fadedAndAbbreviatedKk,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3201011210080001',
          expectedName: 'H. M. RIZKY PRATAMA, S.KOM',
        ),
      );
      expect(result1.isValid, isTrue);
      expect(result1.isNikPresent, isTrue);
      expect(result1.isNamePresent, isTrue);

      final result2 = KtpExtractor.validateKartuKeluargaFromText(
        fadedAndAbbreviatedKk,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3201010203800001',
          expectedName: 'AHMAD S.',
        ),
      );
      expect(result2.isValid, isTrue);
      expect(result2.isNikPresent, isTrue);
      expect(result2.isNamePresent, isTrue);
    });

    test(
        'Still rejects unrelated name even when NIK matches and abbreviation mode is active',
        () {
      final result = KtpExtractor.validateKartuKeluargaFromText(
        sampleValidKkText,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3201010101010001',
          expectedNik: '3201014506820002',
          expectedName: 'DEWI LESTARI',
        ),
      );

      expect(result.isValid, isFalse);
      expect(result.isNikPresent, isTrue);
      expect(result.isNamePresent, isFalse);
    });

    test(
        'Rescues 1-digit JPEG blur in NIK prefix only when Nomor KK & strict Name both match',
        () {
      const blurredTableKk = '''
REPUBLIK INDONESIA
KARTU KELUARGA
No. 3506042602600010
Nama Kepala Keluarga : SULISTYONO
Alamat : JL. RAYA DSN PURWOKERTO
RT/RW : 002/003
1   SULISTYONO       3506042602600001   LAKI-LAKI
2   DIMAS SETIAWAN   3506041208980001   LAKI-LAKI
''';
      final rescued = KtpExtractor.validateKartuKeluargaFromText(
        blurredTableKk,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3506042602600010',
          expectedNik: '3506041208990001',
          expectedName: 'DIMAS SETIAWAN',
        ),
      );
      expect(rescued.isValid, isTrue);
      expect(rescued.isNikPresent, isTrue);

      // Must NOT rescue if final serial digit (0001 vs 0002) differs or Name is wrong
      final wrongSerial = KtpExtractor.validateKartuKeluargaFromText(
        blurredTableKk,
        options: const KartuKeluargaValidationOptions(
          expectedNomorKk: '3506042602600010',
          expectedNik: '3506041208980002',
          expectedName: 'DIMAS SETIAWAN',
        ),
      );
      expect(wrongSerial.isValid, isFalse);
      expect(wrongSerial.isNikPresent, isFalse);
    });
  });
}
