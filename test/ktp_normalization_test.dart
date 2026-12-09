import 'package:flutter_test/flutter_test.dart';
import 'package:smart_id_extractor/utils/ext.dart';

void main() {
  group('KTP OCR Normalization & Helper Tests (Phase 1)', () {
    // -------------------------------------------------------------------------
    // 1. NIK Candidate Extraction Tests
    // -------------------------------------------------------------------------
    group('NIK Candidate Extraction', () {
      test(
          'Extracts valid NIK candidate with ambiguous OCR characters (O -> 0, I/l/| -> 1)',
          () {
        expect('3271O12345678901'.toNikCandidate(), '3271012345678901');
        expect('3271o12345678901'.toNikCandidate(), '3271012345678901');
        expect('3271I12345678901'.toNikCandidate(), '3271112345678901');
        expect('3271i12345678901'.toNikCandidate(), '3271112345678901');
        expect('3271l12345678901'.toNikCandidate(), '3271112345678901');
        expect('3271|12345678901'.toNikCandidate(), '3271112345678901');
      });

      test('Extracts NIK candidate even if prefixed with NIK label', () {
        expect('NIK 3271012345678901'.toNikCandidate(), '3271012345678901');
        expect('NIK: 3271012345678901'.toNikCandidate(), '3271012345678901');
        expect('NIK : 3271O12345678901'.toNikCandidate(), '3271012345678901');
      });

      test('Does NOT automatically convert B, S, Z, D, A, e in NIK candidate',
          () {
        // Characters like B, S, Z, D, A, e should NOT be converted into digits
        expect('3271B12345678901'.toNikCandidate(), isNull);
        expect('3271S12345678901'.toNikCandidate(), isNull);
        expect('3271Z12345678901'.toNikCandidate(), isNull);
        expect('3271D12345678901'.toNikCandidate(), isNull);
        expect('3271A12345678901'.toNikCandidate(), isNull);
        expect('3271e12345678901'.toNikCandidate(), isNull);
      });

      test('Rejects candidate if digit count is less than or more than 16', () {
        expect('327101234567890'.toNikCandidate(), isNull); // 15 digits
        expect('32710123456789012'.toNikCandidate(), isNull); // 17 digits
        expect(''.toNikCandidate(), isNull);
        expect('   '.toNikCandidate(), isNull);
        expect('NO DIGITS HERE'.toNikCandidate(), isNull);
      });

      test(
          'isValidNikCandidate returns true only for valid 16-digit candidates',
          () {
        expect('3271O12345678901'.isValidNikCandidate(), isTrue);
        expect('327101234567890'.isValidNikCandidate(), isFalse);
        expect(''.isValidNikCandidate(), isFalse);
      });
    });

    // -------------------------------------------------------------------------
    // 2. Preservation of Original OCR Text (Name, Birth Place, Address, etc.)
    // -------------------------------------------------------------------------
    group('Preserve Original OCR Text', () {
      test('Preserves Name without aggressive number-to-letter conversion', () {
        const rawName = 'BUDI SETIAWAN';
        expect(rawName.cleanKtpValue(), 'BUDI SETIAWAN');

        // Names with letters like O, I, S, B, Z should remain intact
        const nameSpecial = 'SITI NURHALIZA DWI SAPUTRA';
        expect(nameSpecial.cleanKtpValue(), 'SITI NURHALIZA DWI SAPUTRA');
      });

      test('Preserves Birth Place text', () {
        expect('SUKABUMI'.cleanKtpValue(), 'SUKABUMI');
        expect('BANDUNG'.cleanKtpValue(), 'BANDUNG');
        expect('JAKARTA'.cleanKtpValue(), 'JAKARTA');
        expect('YOGYAKARTA'.cleanKtpValue(), 'YOGYAKARTA');
      });

      test('Preserves Address with numbers and street names', () {
        expect('JL. MERDEKA NO. 10'.cleanKtpValue(), 'JL. MERDEKA NO. 10');
        expect(
          'JL. RAYA NO. 25 RT 001/002'.cleanKtpValue(),
          'JL. RAYA NO. 25 RT 001/002',
        );
      });

      test('Preserves RT/RW formatting and general text', () {
        expect('001/002'.cleanKtpValue(), '001/002');
        expect('01/02'.cleanKtpValue(), '01/02');
        expect('001 / 002'.cleanKtpValue(), '001 / 002');
        expect('O123456789'.cleanKtpValue(), 'O123456789');
      });

      test('Handles empty and whitespace strings gracefully', () {
        expect(''.cleanKtpValue(), '');
        expect('   '.cleanKtpValue(), '');
        expect(''.toNikCandidate(), isNull);
        expect(''.toBirthDateCandidate(), isNull);
      });
    });

    // -------------------------------------------------------------------------
    // 3. Birth Date Candidate Tests
    // -------------------------------------------------------------------------
    group('Birth Date Candidate Extraction', () {
      test('Extracts valid birth date with standard separators (-, /, .)', () {
        expect('17-08-1990'.toBirthDateCandidate(), '17-08-1990');
        expect('17/08/1990'.toBirthDateCandidate(), '17-08-1990');
        expect('17.08.1990'.toBirthDateCandidate(), '17-08-1990');
      });

      test(
          'Extracts birth date with ambiguous OCR characters (O -> 0, I/l -> 1)',
          () {
        expect('17-O8-199O'.toBirthDateCandidate(), '17-08-1990');
        expect('l7-08-1990'.toBirthDateCandidate(), '17-08-1990');
        expect('I7-08-1990'.toBirthDateCandidate(), '17-08-1990');
      });

      test('Rejects invalid calendar dates', () {
        expect(
            '32-08-1990'.toBirthDateCandidate(), isNull); // Day 32 is invalid
        expect(
            '17-13-1990'.toBirthDateCandidate(), isNull); // Month 13 is invalid
        expect(
            '31-02-1990'.toBirthDateCandidate(), isNull); // Feb 31 is invalid
        expect('17-08-1850'.toBirthDateCandidate(), isNull); // Year < 1900
      });
    });

    // -------------------------------------------------------------------------
    // 4. KTP Label Removal Tests
    // -------------------------------------------------------------------------
    group('KTP Label Prefix Removal', () {
      test('Removes labels with and without colon or other delimiters', () {
        expect('Nama Fanes'.removeKtpLabelPrefix(), 'Fanes');
        expect('Nama: Fanes'.removeKtpLabelPrefix(), 'Fanes');
        expect('Nama : Fanes'.removeKtpLabelPrefix(), 'Fanes');
        expect('NAMA : BUDI SETIAWAN'.removeKtpLabelPrefix(), 'BUDI SETIAWAN');

        expect(
            'NIK 3271012345678901'.removeKtpLabelPrefix(), '3271012345678901');
        expect(
            'NIK: 3271012345678901'.removeKtpLabelPrefix(), '3271012345678901');

        expect('Alamat Jl. Merdeka No. 10'.removeKtpLabelPrefix(),
            'Jl. Merdeka No. 10');
        expect('Alamat: Jl. Merdeka No. 10'.removeKtpLabelPrefix(),
            'Jl. Merdeka No. 10');

        expect('Agama ISLAM'.removeKtpLabelPrefix(), 'ISLAM');
        expect('Agama : ISLAM'.removeKtpLabelPrefix(), 'ISLAM');

        expect('Pekerjaan KARYAWAN SWASTA'.removeKtpLabelPrefix(),
            'KARYAWAN SWASTA');
        expect('Pekerjaan: KARYAWAN SWASTA'.removeKtpLabelPrefix(),
            'KARYAWAN SWASTA');

        expect('Jenis Kelamin LAKI-LAKI'.removeKtpLabelPrefix(), 'LAKI-LAKI');
        expect('Jenis Kelamin: LAKI-LAKI'.removeKtpLabelPrefix(), 'LAKI-LAKI');

        expect('Status Perkawinan KAWIN'.removeKtpLabelPrefix(), 'KAWIN');
        expect('Status Perkawinan: KAWIN'.removeKtpLabelPrefix(), 'KAWIN');

        expect('Tempat/Tgl Lahir JAKARTA, 01-01-1990'.removeKtpLabelPrefix(),
            'JAKARTA, 01-01-1990');
        expect('Tempat/Tgl Lahir: JAKARTA, 01-01-1990'.removeKtpLabelPrefix(),
            'JAKARTA, 01-01-1990');
      });

      test(
          'Does NOT remove words that are part of value and not labels at start',
          () {
        // "Nama" inside a text or not a prefix label
        expect('KANTOR KECAMATAN'.removeKtpLabelPrefix(), 'KANTOR KECAMATAN');
        expect('JALAN AGAMA NO 5'.removeKtpLabelPrefix(), 'JALAN AGAMA NO 5');
        // Word starting with similar characters but not followed by delimiter
        expect('NIKOLAS'.removeKtpLabelPrefix(), 'NIKOLAS');
        expect('NAMAMI'.removeKtpLabelPrefix(), 'NAMAMI');
        expect('ALAMATIA'.removeKtpLabelPrefix(), 'ALAMATIA');
      });

      test(
          'Preserves value capitalization and whitespace cleaning in cleanKtpValue',
          () {
        expect('Nama:   Ahmad   Dahlan  '.cleanKtpValue(), 'Ahmad Dahlan');
        expect('Alamat:  JL. JEND. SUDIRMAN NO. 12  '.cleanKtpValue(),
            'JL. JEND. SUDIRMAN NO. 12');
      });

      test('Cleans KTP Name properly with cleanKtpName', () {
        expect('FANESs SETIAWAN'.cleanKtpName(), 'FANES SETIAWAN');
        expect('Nama: FANESs SETIAWAN'.cleanKtpName(), 'FANES SETIAWAN');
        expect('NAMA : BUDI SETIAWAN'.cleanKtpName(), 'BUDI SETIAWAN');
        expect('Ahmad123 Dahlan'.cleanKtpName(), 'AHMAD DAHLAN');
      });

      test('Removes BerlakuHingga label correctly', () {
        expect(
            'BerlakuHingga SEUMUR HIDUP'.removeKtpLabelPrefix().cleanKtpValue(),
            'SEUMUR HIDUP');
        expect(
            'Berlaku Hingga: SEUMUR HIDUP'
                .removeKtpLabelPrefix()
                .cleanKtpValue(),
            'SEUMUR HIDUP');
      });
    });

    // -------------------------------------------------------------------------
    // 5. Backward Compatibility of Legacy Functions
    // -------------------------------------------------------------------------
    group('Legacy Functions Compatibility', () {
      test('filterNumbersOnly still works as originally designed', () {
        expect('3271O12345678901'.filterNumbersOnly(), '3271012345678901');
        expect('B123'.filterNumbersOnly(), '8123');
        expect('S5'.filterNumbersOnly(), '55');
      });

      test('removeAlphabet still works', () {
        expect('ABC123DEF456'.removeAlphabet(), '123456');
      });

      test('cleanse still works', () {
        expect('Provinsi Jawa Barat'.cleanse('provinsi'), 'Jawa Barat');
      });

      test('filterNumberToAlphabet still works', () {
        expect('014578'.filterNumberToAlphabet(), 'OIASTB');
      });

      test('filterAlphabetToNumber still works', () {
        expect('OoIlBbSzDAeLT'.filterAlphabetToNumber(), '0011865204267');
      });

      test('correctWord still works', () {
        final words = ['LAKI-LAKI', 'PEREMPUAN'];
        expect('LAKI-LAK1'.correctWord(words), 'LAKI-LAKI');
      });
    });

    // -------------------------------------------------------------------------
    // 6. Generic Indonesian KTP Typo & Glue Robustness Tests
    // -------------------------------------------------------------------------
    group('Generic KTP OCR Noise & Typo Tolerance', () {
      test(
          'Glued district label (e.g. KECAMATANEPUS or KECAMALAN...) cleans correctly',
          () {
        expect(
          'KECAMATANEPUS'
              .replaceFirst(
                  RegExp(r'^(kecamatan|kecamalan|kec)[\s\.\:\=]*',
                      caseSensitive: false),
                  '')
              .trim(),
          'EPUS',
        );
        expect(
          'Kecamatan: SUKAMAJU'
              .replaceFirst(
                  RegExp(r'^(kecamatan|kecamalan|kec)[\s\.\:\=]*',
                      caseSensitive: false),
                  '')
              .trim(),
          'SUKAMAJU',
        );
      });

      test(
          'Glued subdistrict label (e.g. KeVDesaEPIS or Kel/Desa...) cleans correctly',
          () {
        expect(
          'KeVDesaEPIS'
              .replaceFirst(
                  RegExp(
                      r'^(kel\/desa|keldesa|kev\/desa|kevdesa|kelurahan|desa|kel|kev)[\s\:\.\=]*',
                      caseSensitive: false),
                  '')
              .trim(),
          'EPIS',
        );
        expect(
          'Kel/Desa : MEKARJAYA'
              .replaceFirst(
                  RegExp(
                      r'^(kel\/desa|keldesa|kev\/desa|kevdesa|kelurahan|desa|kel|kev)[\s\:\.\=]*',
                      caseSensitive: false),
                  '')
              .trim(),
          'MEKARJAYA',
        );
      });

      test('Marital status handles BELUMKAWIN without slicing into KAWIN', () {
        const text = 'Status Perkawinan: BELUMKAWIN';
        final cleaned =
            text.removeKtpLabelPrefix().cleanKtpValue().toUpperCase();
        String? status;
        if (cleaned.contains('BELUM KAWIN') ||
            cleaned.contains('BELUMKAWIN') ||
            cleaned.contains('BELUM')) {
          status = 'BELUM KAWIN';
        } else if (cleaned.contains('KAWIN')) {
          status = 'KAWIN';
        }
        expect(status, 'BELUM KAWIN');
      });

      test(
          'Birth place stripping removes OCR label typos like /TAL, VTAL, GL LAHIR',
          () {
        String raw = '/TAL LAHIRBANDUNG';
        raw = raw
            .replaceFirst(
                RegExp(
                    r'^[\/\\\:\s\.\-]*(vtal|vial|vital|tal|tgilahir|tglahir|gl|tgl|tgi|tempat|lahir|tgllahir|tempat\/tgl)+[\s\.\:\/\-–]*(lahir)?[\s\.\:\/\-–]*',
                    caseSensitive: false),
                '')
            .trim();
        raw = raw
            .replaceFirst(
                RegExp(r'^(tgilahir|tglahir|lahir)[\s\.\:]*',
                    caseSensitive: false),
                '')
            .trim();
        expect(raw, 'BANDUNG');
      });

      test(
          'Optimized parseRtRwCandidate extracts various RT/RW formats accurately',
          () {
        // Standar dengan garis miring
        expect(
            'RT/RW: 001/007'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});
        expect('001 / 007'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});

        // Delimiter spasi, minus, titik dua, titik
        expect(
            'RT/RW 002-005'.parseRtRwCandidate(), {'rt': '002', 'rw': '005'});
        expect(
            'RT 003 RW 008'.parseRtRwCandidate(), {'rt': '003', 'rw': '008'});
        expect('001.007'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});

        // Typo OCR umum (O -> 0, I/l -> 1, D -> 0, B -> 8)
        expect('OO1/OO7'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});
        expect('I/T'.parseRtRwCandidate(), isNull); // Bukan RT/RW
        expect('l/7'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});
        expect('O1/O7'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});

        // 6 digit angka menempel tanpa garis miring (sering terjadi saat garis miring KTP tipis/pudar)
        expect('001007'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});
        expect(
            'RT/RW : 004012'.parseRtRwCandidate(), {'rt': '004', 'rw': '012'});

        // Koreksi RT 000 yang tidak valid di administrasi RI (misal terbaca 000/007)
        expect('000/007'.parseRtRwCandidate(), {'rt': '001', 'rw': '007'});

        // Menolak RW terpotong 0/00/000 pada parseRtRwCandidate agar tidak menghasilkan 000 palsu
        expect('001/00'.parseRtRwCandidate(), isNull);
        expect('001/000'.parseRtRwCandidate(), isNull);
        expect('000/000'.parseRtRwCandidate(), isNull);

        // parseRtRwPartial menyelamatkan RT valid sambil membiarkan RW null
        expect('001/00'.parseRtRwPartial(), {'rt': '001', 'rw': null});
        expect('001/007'.parseRtRwPartial(), {'rt': '001', 'rw': '007'});
        expect('000/000'.parseRtRwPartial(), isNull);
      });
    });
  });
}
