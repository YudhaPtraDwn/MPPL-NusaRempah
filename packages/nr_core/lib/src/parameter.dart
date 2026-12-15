/// Metadata parameter: dipakai generator SQL untuk tabel `inti.parameter`
/// (validasi batas di server) dan untuk layar admin.
class MetaParameter {
  const MetaParameter(this.kunci, this.keterangan,
      {this.min, this.maks, this.versi = false, this.tanggal = false, this.alamat = false, this.butuhKeputusanBoard = false});
  final String kunci;
  final String keterangan;
  final int? min;
  final int? maks;
  final bool versi;

  /// Nilai berupa tanggal YYYY-MM-DD.
  final bool tanggal;

  /// Nilai berupa alamat web https://… (boleh kosong = belum diisi).
  final bool alamat;
  final bool butuhKeputusanBoard;
}

const metaParameter = <MetaParameter>[
  MetaParameter('fee_basis_poin', 'Fee pengumpul dalam basis poin (50 = 0,5%)', min: 1, maks: 200, butuhKeputusanBoard: true),
  MetaParameter('ambang_selisih_timbang_persen', 'Selisih timbang ulang yang ditandai dan menahan fee', min: 1, maks: 10),
  MetaParameter('batas_berat_kg', 'Berat per transaksi yang meminta konfirmasi ulang', min: 50, maks: 2000),
  MetaParameter('ambang_selisih_jam_menit', 'Selisih jam perangkat vs server yang ditandai', min: 1, maks: 60),
  MetaParameter('hari_harga_kedaluwarsa', 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', min: 1, maks: 14),
  MetaParameter('pin_maks_gagal', 'Salah PIN berturut-turut sebelum aplikasi terkunci', min: 3, maks: 10),
  MetaParameter('hari_peringatan_sinkron', 'Hari tanpa sinkron sebelum peringatan muncul', min: 1, maks: 14),
  MetaParameter('versi_app_minimum', 'Versi aplikasi terendah yang boleh sinkron', versi: true),
  MetaParameter('akhir_nota_kertas', 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', tanggal: true),
  MetaParameter('retensi_kontak_bulan', 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', min: 12, maks: 120),
  MetaParameter('alamat_portal', 'Alamat web koperasi untuk telusur batch di label QR (kosong = tidak dicetak)', alamat: true),
];

/// Parameter yang bisa diubah tanpa mengubah kode (dokumen v3.1 Bagian 5 & 15.1).
/// Nilai bawaan di sini adalah usulan; nilai berlaku diambil dari server
/// (`api_v1.daftar_parameter`) dan hanya bisa diubah admin dengan nomor keputusan board.
class Parameter {
  const Parameter({
    this.feeBasisPoin = 50,
    this.ambangSelisihTimbangPersen = 3,
    this.batasBeratKg = 500,
    this.ambangSelisihJamMenit = 10,
    this.hariHargaKedaluwarsa = 3,
    this.pinMaksGagal = 5,
    this.hariPeringatanSinkron = 5,
    this.versiAppMinimum = '0.1.0',
    this.akhirNotaKertas = '2027-11-17',
    this.retensiKontakBulan = 24,
    this.alamatPortal = '',
  });

  /// Fee pengumpul dalam basis poin (50 = 0,5%).
  final int feeBasisPoin;
  final int ambangSelisihTimbangPersen;
  final int batasBeratKg;
  final int ambangSelisihJamMenit;
  final int hariHargaKedaluwarsa;
  final int pinMaksGagal;
  final int hariPeringatanSinkron;
  final String versiAppMinimum;

  /// Tanggal akhir nota kertas (YYYY-MM-DD); sesudahnya input wajib nomor pengecualian.
  final String akhirNotaKertas;

  /// Kontak & rekening petani tanpa transaksi selama ini (bulan) disamarkan (kebijakan data, usulan 2 tahun).
  final int retensiKontakBulan;

  /// Alamat web koperasi tanpa garis miring akhir, mis. https://nusarempah.id; kosong = belum ada.
  final String alamatPortal;

  /// Tautan portal eksportir untuk satu batch, atau null bila alamat belum diisi.
  String? tautanBatch(String kode) => alamatPortal.isEmpty ? null : '$alamatPortal/?batch=$kode';

  static const kunci = <String>[
    'fee_basis_poin',
    'ambang_selisih_timbang_persen',
    'batas_berat_kg',
    'ambang_selisih_jam_menit',
    'hari_harga_kedaluwarsa',
    'pin_maks_gagal',
    'hari_peringatan_sinkron',
    'versi_app_minimum',
    'akhir_nota_kertas',
    'retensi_kontak_bulan',
    'alamat_portal',
  ];

  Map<String, String> keMap() => {
        'fee_basis_poin': '$feeBasisPoin',
        'ambang_selisih_timbang_persen': '$ambangSelisihTimbangPersen',
        'batas_berat_kg': '$batasBeratKg',
        'ambang_selisih_jam_menit': '$ambangSelisihJamMenit',
        'hari_harga_kedaluwarsa': '$hariHargaKedaluwarsa',
        'pin_maks_gagal': '$pinMaksGagal',
        'hari_peringatan_sinkron': '$hariPeringatanSinkron',
        'versi_app_minimum': versiAppMinimum,
        'akhir_nota_kertas': akhirNotaKertas,
        'retensi_kontak_bulan': '$retensiKontakBulan',
        'alamat_portal': alamatPortal,
      };

  /// Kunci yang tidak dikenal diabaikan; nilai yang rusak memakai bawaan
  /// supaya aplikasi lapangan tidak pernah berhenti karena parameter.
  factory Parameter.dariMap(Map<String, String> m) {
    const d = Parameter();
    int angka(String k, int bawaan) => int.tryParse(m[k] ?? '') ?? bawaan;
    return Parameter(
      feeBasisPoin: angka('fee_basis_poin', d.feeBasisPoin),
      ambangSelisihTimbangPersen: angka('ambang_selisih_timbang_persen', d.ambangSelisihTimbangPersen),
      batasBeratKg: angka('batas_berat_kg', d.batasBeratKg),
      ambangSelisihJamMenit: angka('ambang_selisih_jam_menit', d.ambangSelisihJamMenit),
      hariHargaKedaluwarsa: angka('hari_harga_kedaluwarsa', d.hariHargaKedaluwarsa),
      pinMaksGagal: angka('pin_maks_gagal', d.pinMaksGagal),
      hariPeringatanSinkron: angka('hari_peringatan_sinkron', d.hariPeringatanSinkron),
      versiAppMinimum: (m['versi_app_minimum'] ?? '').isEmpty ? d.versiAppMinimum : m['versi_app_minimum']!,
      akhirNotaKertas: DateTime.tryParse(m['akhir_nota_kertas'] ?? '') == null ? d.akhirNotaKertas : m['akhir_nota_kertas']!,
      retensiKontakBulan: angka('retensi_kontak_bulan', d.retensiKontakBulan),
      alamatPortal: alamatSah(m['alamat_portal'] ?? '') ?? d.alamatPortal,
    );
  }

  /// Sama dengan validasi server (tipe 'alamat'): kosong, atau http(s)://host[:port][/jalur]. Hasil tanpa '/' akhir.
  static String? alamatSah(String v) {
    var a = v.trim();
    while (a.endsWith('/')) {
      a = a.substring(0, a.length - 1);
    }
    if (a.isEmpty) return '';
    const label = r'[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?';
    final pola = RegExp('^https?://$label(\\.$label)*(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*\$');
    return a.length <= 100 && pola.hasMatch(a) ? a : null;
  }
}
