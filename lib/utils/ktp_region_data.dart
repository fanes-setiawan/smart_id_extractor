/// Tabel referensi pemetaan kode wilayah NIK e-KTP resmi Kemendagri RI.
///
/// 2 digit pertama = Kode Provinsi (11 s/d 96).
/// 4 digit pertama = Kode Provinsi + Kabupaten/Kota.
class KtpRegionData {
  /// Daftar nama 38 provinsi di Indonesia berdasarkan 2 digit kode NIK Kemendagri.
  static const Map<String, String> provinces = {
    '11': 'ACEH',
    '12': 'SUMATERA UTARA',
    '13': 'SUMATERA BARAT',
    '14': 'RIAU',
    '15': 'JAMBI',
    '16': 'SUMATERA SELATAN',
    '17': 'BENGKULU',
    '18': 'LAMPUNG',
    '19': 'KEPULAUAN BANGKA BELITUNG',
    '21': 'KEPULAUAN RIAU',
    '31': 'DKI JAKARTA',
    '32': 'JAWA BARAT',
    '33': 'JAWA TENGAH',
    '34': 'DAERAH ISTIMEWA YOGYAKARTA',
    '35': 'JAWA TIMUR',
    '36': 'BANTEN',
    '51': 'BALI',
    '52': 'NUSA TENGGARA BARAT',
    '53': 'NUSA TENGGARA TIMUR',
    '61': 'KALIMANTAN BARAT',
    '62': 'KALIMANTAN TENGAH',
    '63': 'KALIMANTAN SELATAN',
    '64': 'KALIMANTAN TIMUR',
    '65': 'KALIMANTAN UTARA',
    '71': 'SULAWESI UTARA',
    '72': 'SULAWESI TENGAH',
    '73': 'SULAWESI SELATAN',
    '74': 'SULAWESI TENGGARA',
    '75': 'GORONTALO',
    '76': 'SULAWESI BARAT',
    '81': 'MALUKU',
    '82': 'MALUKU UTARA',
    '91': 'PAPUA BARAT',
    '92': 'PAPUA BARAT DAYA',
    '93': 'PAPUA SELATAN',
    '94': 'PAPUA TENGAH',
    '95': 'PAPUA PEGUNUNGAN',
    '96': 'PAPUA',
  };

  /// Mapping 4 digit kode NIK ke Kabupaten / Kota populer di Indonesia.
  static const Map<String, String> regencies = {
    // DKI Jakarta (31)
    '3101': 'KABUPATEN ADMINISTRASI KEPULAUAN SERIBU',
    '3171': 'KOTA ADMINISTRASI JAKARTA SELATAN',
    '3172': 'KOTA ADMINISTRASI JAKARTA TIMUR',
    '3173': 'KOTA ADMINISTRASI JAKARTA PUSAT',
    '3174': 'KOTA ADMINISTRASI JAKARTA BARAT',
    '3175': 'KOTA ADMINISTRASI JAKARTA UTARA',

    // Jawa Barat (32)
    '3201': 'KABUPATEN BOGOR',
    '3202': 'KABUPATEN SUKABUMI',
    '3203': 'KABUPATEN CIANJUR',
    '3204': 'KABUPATEN BANDUNG',
    '3205': 'KABUPATEN GARUT',
    '3206': 'KABUPATEN TASIKMALAYA',
    '3207': 'KABUPATEN CIAMIS',
    '3208': 'KABUPATEN KUNINGAN',
    '3209': 'KABUPATEN CIREBON',
    '3210': 'KABUPATEN MAJALENGKA',
    '3211': 'KABUPATEN SUMEDANG',
    '3212': 'KABUPATEN INDRAMAYU',
    '3213': 'KABUPATEN SUBANG',
    '3214': 'KABUPATEN PURWAKARTA',
    '3215': 'KABUPATEN KARAWANG',
    '3216': 'KABUPATEN BEKASI',
    '3217': 'KABUPATEN BANDUNG BARAT',
    '3218': 'KABUPATEN PANGANDARAN',
    '3271': 'KOTA BOGOR',
    '3272': 'KOTA SUKABUMI',
    '3273': 'KOTA BANDUNG',
    '3274': 'KOTA CIREBON',
    '3275': 'KOTA BEKASI',
    '3276': 'KOTA DEPOK',
    '3277': 'KOTA CIMAHI',
    '3278': 'KOTA TASIKMALAYA',
    '3279': 'KOTA BANJAR',

    // Jawa Tengah (33)
    '3301': 'KABUPATEN CILACAP',
    '3302': 'KABUPATEN BANYUMAS',
    '3303': 'KABUPATEN PURBALINGGA',
    '3304': 'KABUPATEN BANJARNEGARA',
    '3305': 'KABUPATEN KEBUMEN',
    '3306': 'KABUPATEN PURWOREJO',
    '3307': 'KABUPATEN WONOSOBO',
    '3308': 'KABUPATEN MAGELANG',
    '3309': 'KABUPATEN BOYOLALI',
    '3310': 'KABUPATEN KLATEN',
    '3311': 'KABUPATEN SUKOHARJO',
    '3312': 'KABUPATEN WONOGIRI',
    '3313': 'KABUPATEN KARANGANYAR',
    '3314': 'KABUPATEN SRAGEN',
    '3315': 'KABUPATEN GROBOGAN',
    '3316': 'KABUPATEN BLORA',
    '3317': 'KABUPATEN REMBANG',
    '3318': 'KABUPATEN PATI',
    '3319': 'KABUPATEN KUDUS',
    '3320': 'KABUPATEN JEPARA',
    '3321': 'KABUPATEN DEMAK',
    '3322': 'KABUPATEN SEMARANG',
    '3323': 'KABUPATEN TEMANGGUNG',
    '3324': 'KABUPATEN KENDAL',
    '3325': 'KABUPATEN BATANG',
    '3326': 'KABUPATEN PEKALONGAN',
    '3327': 'KABUPATEN PEMALANG',
    '3328': 'KABUPATEN TEGAL',
    '3329': 'KABUPATEN BREBES',
    '3371': 'KOTA MAGELANG',
    '3372': 'KOTA SURAKARTA',
    '3373': 'KOTA SALATIGA',
    '3374': 'KOTA SEMARANG',
    '3375': 'KOTA PEKALONGAN',
    '3376': 'KOTA TEGAL',

    // D.I. Yogyakarta (34)
    '3401': 'KABUPATEN KULON PROGO',
    '3402': 'KABUPATEN BANTUL',
    '3403': 'KABUPATEN GUNUNGKIDUL',
    '3404': 'KABUPATEN SLEMAN',
    '3471': 'KOTA YOGYAKARTA',

    // Jawa Timur (35)
    '3501': 'KABUPATEN PACITAN',
    '3502': 'KABUPATEN PONOROGO',
    '3503': 'KABUPATEN TRENGGALEK',
    '3504': 'KABUPATEN TULUNGAGUNG',
    '3505': 'KABUPATEN BLITAR',
    '3506': 'KABUPATEN KEDIRI',
    '3507': 'KABUPATEN MALANG',
    '3508': 'KABUPATEN LUMAJANG',
    '3509': 'KABUPATEN JEMBER',
    '3510': 'KABUPATEN BANYUWANGI',
    '3511': 'KABUPATEN BONDOWOSO',
    '3512': 'KABUPATEN SITUBONDO',
    '3513': 'KABUPATEN PROBOLINGGO',
    '3514': 'KABUPATEN PASURUAN',
    '3515': 'KABUPATEN SIDOARJO',
    '3516': 'KABUPATEN MOJOKERTO',
    '3517': 'KABUPATEN JOMBANG',
    '3518': 'KABUPATEN NGANJUK',
    '3519': 'KABUPATEN MADIUN',
    '3520': 'KABUPATEN MAGETAN',
    '3521': 'KABUPATEN NGAWI',
    '3522': 'KABUPATEN BOJONEGORO',
    '3523': 'KABUPATEN TUBAN',
    '3524': 'KABUPATEN LAMONGAN',
    '3525': 'KABUPATEN GRESIK',
    '3526': 'KABUPATEN BANGKALAN',
    '3527': 'KABUPATEN SAMPANG',
    '3528': 'KABUPATEN PAMEKASAN',
    '3529': 'KABUPATEN SUMENEP',
    '3571': 'KOTA KEDIRI',
    '3572': 'KOTA BLITAR',
    '3573': 'KOTA MALANG',
    '3574': 'KOTA PROBOLINGGO',
    '3575': 'KOTA PASURUAN',
    '3576': 'KOTA MOJOKERTO',
    '3577': 'KOTA MADIUN',
    '3578': 'KOTA SURABAYA',
    '3579': 'KOTA BATU',

    // Banten (36)
    '3601': 'KABUPATEN PANDEGLANG',
    '3602': 'KABUPATEN LEBAK',
    '3603': 'KABUPATEN TANGERANG',
    '3604': 'KABUPATEN SERANG',
    '3671': 'KOTA TANGERANG',
    '3672': 'KOTA CILEGON',
    '3673': 'KOTA SERANG',
    '3674': 'KOTA TANGERANG SELATAN',

    // Bali (51)
    '5101': 'KABUPATEN JEMBRANA',
    '5102': 'KABUPATEN TABANAN',
    '5103': 'KABUPATEN BADUNG',
    '5104': 'KABUPATEN GIANYAR',
    '5105': 'KABUPATEN KLUNGKUNG',
    '5106': 'KABUPATEN BANGLI',
    '5107': 'KABUPATEN KARANGASEM',
    '5108': 'KABUPATEN BULELENG',
    '5171': 'KOTA DENPASAR',
  };

  /// Mendapatkan nama provinsi dari 2 digit kode provinsi NIK.
  static String? getProvinceByCode(String code2) {
    if (code2.length < 2) {
      return null;
    }
    return provinces[code2.substring(0, 2)];
  }

  /// Mendapatkan nama Kabupaten/Kota dari 4 digit kode NIK.
  static String? getRegencyByCode(String code4) {
    if (code4.length < 4) {
      return null;
    }
    return regencies[code4.substring(0, 4)];
  }

  /// Memeriksa apakah teks OCR provinsi cocok dengan kode NIK.
  static bool isProvinceMatching(String nik, String? ocrProvince) {
    if (ocrProvince == null || ocrProvince.isEmpty || nik.length < 2) {
      return false;
    }
    final expected = getProvinceByCode(nik.substring(0, 2));
    if (expected == null) {
      return false;
    }
    final ocrNorm = ocrProvince.toUpperCase().replaceAll('PROVINSI', '').trim();
    return expected.contains(ocrNorm) || ocrNorm.contains(expected);
  }
}
