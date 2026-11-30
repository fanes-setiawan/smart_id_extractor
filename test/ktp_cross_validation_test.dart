import 'package:flutter_test/flutter_test.dart';
import 'package:smart_id_extractor/models/ktp_model.dart';
import 'package:smart_id_extractor/utils/ktp_region_data.dart';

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
}
