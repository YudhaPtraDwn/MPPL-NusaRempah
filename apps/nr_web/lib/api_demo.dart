import 'dart:convert';
import 'dart:math';

import 'package:nr_core/nr_core.dart';

import 'api.dart';
import 'cakupan_audit.dart';

/// Server tiruan dalam memori untuk mode demo dan uji. Aturan penting
/// meniru server: izin per peran, tidak menyetujui milik sendiri,
/// harga A ≥ B ≥ C dan konfirmasi > 15%, kode aktivasi + nomor HP.
class ApiDemo implements Api {
  ApiDemo({DateTime Function()? jam, Random? acak}) : _jam = jam ?? DateTime.now, _acak = acak ?? Random(7) {
    _isi();
  }

  final DateTime Function() _jam;
  final Random _acak;
  String? _uid;
  final sandi = <String, String>{}; // no_hp -> kata sandi
  final pengguna = <Map<String, dynamic>>[];
  final kode = <Map<String, dynamic>>[];
  final harga = <Map<String, dynamic>>[];
  final draf = <Map<String, dynamic>>[];
  final bayar = <Map<String, dynamic>>[];
  final aduan = <Map<String, dynamic>>[];
  final permintaan = <Map<String, dynamic>>[];

  /// Parameter sistem (nilai bawaan sama dengan server).
  final parameter = const Parameter().keMap();
  final noKeputusan = <String, String>{};

  /// Nota kertas (diisi HP gudang; di demo web diisi uji): foto per transaksi & hasil pencocokan.
  final fotoNota = <String, String>{};
  final cocokNota = <bool>[];
  final _sesiPetani = <String, String>{}; // token -> nama petani
  final _mutasiBank = <String>{};
  final _feeDibayar = <String, int>{}; // transaksi_id -> fee
  final feeBayar = <Map<String, dynamic>>[];
  final panduan = <String, Map<String, dynamic>>{
    for (final (k, c, ciri) in const [
      ('cengkeh', 'A', 'Kering merata (kadar air ≤ 12%), merah kecokelatan, utuh, tanpa tangkai dan kotoran.'),
      ('cengkeh', 'B', 'Kering, warna agak pucat atau sebagian kehitaman, sedikit tangkai/patah.'),
      ('cengkeh', 'C', 'Masih lembap, banyak tangkai/benda asing, berjamur ringan atau banyak yang patah.'),
    ])
      '$k|$c': {'komoditas': k, 'kelas': c, 'ciri': ciri, 'foto': null, 'diubah_pada': '2026-12-01T00:00:00Z'},
  };
  final petani = <Map<String, dynamic>>[];
  final koreksi = <Map<String, dynamic>>[];
  final pengajuan = <Map<String, dynamic>>[];
  final opname = <Map<String, dynamic>>[];
  final audit = <Map<String, dynamic>>[];
  final transaksi = <Map<String, dynamic>>[];
  final cadangan = <Map<String, dynamic>>[];

  /// Data bulanan MOV (P15): per periode 'YYYY-MM-01'.
  final bulanan = <String, Map<String, dynamic>>{};
  final survei = <String, Map<String, dynamic>>{};
  final telusur = <String, List<Map<String, dynamic>>>{};
  final dasar = <String, Map<String, dynamic>>{
    'selisih_stok_persen': {'nilai': 12, 'sumber': 'Data kasus (sementara, dipastikan opname bulan pertama)'},
    'hari_bayar': {'nilai': 14, 'sumber': 'Data kasus (sementara)'},
    'penolakan_persen': {'nilai': 15, 'sumber': 'Data kasus (sementara)'},
    'cakupan_persen': {'nilai': 0, 'sumber': 'Masih manual'},
    'telusur_persen': {'nilai': null, 'sumber': 'Diukur bulan pertama'},
    'paham_harga_persen': {'nilai': null, 'sumber': 'Survei bulan pertama'},
    'biaya_per_transaksi_rp': {'nilai': null, 'sumber': 'Dihitung dari laporan keuangan (indeks 100)'},
  };

  String get _bulanIni => '${_jam().year}-${_jam().month.toString().padLeft(2, '0')}-01';
  String _periodeSah(Object? p) {
    final d = DateTime.tryParse('$p');
    final b = DateTime.parse(_bulanIni);
    if (d == null || d.day != 1 || d.isAfter(b) || d.isBefore(DateTime(b.year, b.month - 24))) throw const GalatApi('input_tidak_valid:periode');
    return '$p'.substring(0, 10);
  }

  void _wajibSalahSatu(List<String> izin) {
    _wajib(null);
    if (!izin.any(_izin.contains)) throw GalatApi('izin_ditolak:${izin.first}');
  }

  Map<String, dynamic> _ringkasBulanan(String p) {
    final d = bulanan[p];
    final bulan = p.substring(0, 7);
    final trx = transaksi.where((t) => '${t['waktu']}'.substring(0, 7) == bulan);
    final apl = trx.where((t) => (t['sumber'] ?? 'aplikasi') == 'aplikasi').length, krt = trx.length - apl;
    final biaya = Map<String, dynamic>.from(d?['biaya'] as Map? ?? const {});
    final total = biaya.values.fold<num>(0, (a, v) => a + (v as num));
    final luar = d?['transaksi_luar_sistem'] as int?;
    final sv = survei.values.where((x) => x['periode'] == p);
    final sampel = sv.fold<int>(0, (a, x) => a + (x['sampel'] as int)), paham = sv.fold<int>(0, (a, x) => a + (x['paham'] as int));
    final ut = telusur[p] ?? const [];
    final dicek = ut.where((x) => x['tertelusur'] != null).length, ya = ut.where((x) => x['tertelusur'] == true).length;
    num? satu(num x) => (x * 10).round() / 10;
    final dasarBiaya = dasar['biaya_per_transaksi_rp']!['nilai'] as num?;
    return {
      'periode': p,
      'biaya': biaya,
      'biaya_total': total,
      'transaksi_luar_sistem': luar,
      'catatan': d?['catatan'],
      'terkunci': d?['terkunci'] == true,
      'dikunci_pada': d?['dikunci_pada'],
      'transaksi_aplikasi': apl,
      'transaksi_kertas': krt,
      'cakupan_persen': luar == null || apl + krt + luar == 0 ? null : satu(apl * 100 / (apl + krt + luar)),
      'biaya_per_transaksi': apl + krt == 0 || total == 0 ? null : (total / (apl + krt)).round(),
      'indeks_biaya': apl + krt == 0 || total == 0 || (dasarBiaya ?? 0) == 0 ? null : satu(total / (apl + krt) * 100 / dasarBiaya!),
      'survei_sampel': sampel,
      'survei_paham': paham,
      'paham_persen': sampel == 0 ? null : satu(paham * 100 / sampel),
      'telusur_sampel': ut.length,
      'telusur_dicek': dicek,
      'telusur_ya': ya,
      'telusur_persen': dicek == 0 ? null : satu(ya * 100 / dicek),
    };
  }

  /// Angka operasional per bulan yang di server dihitung dari opname ditandatangani & pembayaran lunas (demo: diisi tetap).
  final opsBulanan = <String, Map<String, num>>{};

  /// Catatan uji pemulihan cadangan (append-only).
  final ujiPulih = <Map<String, dynamic>>[];

  List<Map<String, dynamic>> _indikatorMov(String p) {
    final r = _ringkasBulanan(p);
    final ops = opsBulanan[p] ?? const {};
    final tol = batch.where((b) => b['status'] == 'dikirim' && b['penolakan_persen'] != null && '${b['tanggal_kirim']}'.startsWith(p.substring(0, 7)));
    final kg = tol.fold<num>(0, (a, b) => a + (b['berat_kirim_gram'] as num));
    final pareto = <String, num>{};
    for (final b in tol) {
      for (final e in (b['alasan_mutu'] as Map).entries) {
        pareto['${e.key}'] = (pareto['${e.key}'] ?? 0) + (e.value as num);
      }
    }
    final apl = r['transaksi_aplikasi'] as int, krt = r['transaksi_kertas'] as int;
    final pahamDasar = dasar['paham_harga_persen']!['nilai'] as num?;
    Map<String, dynamic> i(String k, String nama, String satuan, String arah, num? nilai, num? t3, num t6, num n, String basis, String halaman) => {
      'kunci': k,
      'nama': nama,
      'satuan': satuan,
      'arah': arah,
      'nilai': nilai,
      'dasar': k == 'biaya_per_transaksi_rp' ? (dasar[k]!['nilai'] == null ? null : 100) : dasar[k]!['nilai'],
      'target_3': t3,
      'target_6': t6,
      'n': n,
      'basis': basis,
      'halaman': halaman,
      'status': nilai == null
          ? 'tanpa_data'
          : (arah == 'turun' ? nilai <= t6 : nilai >= t6)
          ? 'tercapai_6'
          : t3 != null && (arah == 'turun' ? nilai <= t3 : nilai >= t3)
          ? 'tercapai_3'
          : 'belum',
      if (k == 'penolakan_persen')
        'pareto': [
          for (final e in pareto.entries.toList()..sort((a, b) => b.value.compareTo(a.value))) {'kategori': e.key, 'gram': e.value},
        ],
    };
    return [
      i('selisih_stok_persen', 'Selisih stok', '%', 'turun', ops['selisih'], 8, 5, ops['opname'] ?? 0, 'opname ditandatangani keuangan', 'Stok & opname'),
      i('hari_bayar', 'Waktu bayar ke petani', 'hari', 'turun', ops['hari'], 8, 5, ops['lunas'] ?? 0, 'transaksi lunas bulan ini', 'Pembayaran'),
      i(
        'penolakan_persen',
        'Penolakan mutu oleh pembeli',
        '%',
        'turun',
        kg == 0 ? null : (tol.fold<num>(0, (a, b) => a + (b['turun_kelas_gram'] as num) + (b['ditolak_gram'] as num)) * 1000 / kg).round() / 10,
        12,
        10,
        tol.length,
        'batch dinilai pembeli',
        'Batch',
      ),
      i(
        'cakupan_persen',
        'Transaksi lewat aplikasi',
        '%',
        'naik',
        r['cakupan_persen'] as num?,
        60,
        80,
        apl + krt + ((r['transaksi_luar_sistem'] as int?) ?? 0),
        'transaksi (aplikasi + kertas + luar sistem)',
        'Data bulanan',
      ),
      i(
        'telusur_persen',
        'Batch tertelusur ke petani & lahan',
        '%',
        'naik',
        r['telusur_persen'] as num?,
        70,
        90,
        r['telusur_dicek'] as int,
        'batch sampel dicek mutu',
        'Data bulanan',
      ),
      i(
        'paham_harga_persen',
        'Petani paham harga (survei)',
        '%',
        'naik',
        r['paham_persen'] as num?,
        pahamDasar == null ? null : pahamDasar + 20,
        75,
        r['survei_sampel'] as int,
        'responden survei',
        'Data bulanan',
      ),
      i(
        'biaya_per_transaksi_rp',
        'Indeks biaya per transaksi',
        'indeks',
        'turun',
        r['indeks_biaya'] as num?,
        110,
        100,
        apl + krt,
        'transaksi; awal = 100',
        'Data bulanan',
      ),
    ];
  }

  List<Map<String, dynamic>> _indikatorTetap(String p) => bulanan[p]?['terkunci'] == true && bulanan[p]?['indikator'] != null
      ? List<Map<String, dynamic>>.from(bulanan[p]!['indikator'] as List)
      : _indikatorMov(p);

  void _belumKunci(String p) {
    if (bulanan[p]?['terkunci'] == true) throw const GalatApi('periode_terkunci');
  }

  /// Batch dari gudang (disusun di HP); 'transaksi' = rincian untuk rinci_batch.
  final batch = <Map<String, dynamic>>[];

  /// Cek ulang kelas oleh petugas mutu (dari HP); true = cocok dengan kelas pengumpul.
  final cekGrading = <(String, bool)>[];

  static const wilayah = [
    {'id': 1, 'provinsi': 'Maluku', 'kecamatan': 'Leihitu', 'gudang': 'Gudang Hila'},
    {'id': 2, 'provinsi': 'Maluku Utara', 'kecamatan': 'Tidore Timur', 'gudang': 'Gudang Tidore'},
  ];

  String _id() => List.generate(8, (_) => _acak.nextInt(1 << 16).toRadixString(16).padLeft(4, '0')).join();

  Map<String, dynamic> _p(String nama, String hp, List<String> peran, int? w) {
    final u = {
      'id': _id(),
      'nama': nama,
      'no_hp': hp,
      'peran': peran,
      'wilayah_id': w,
      'aktif': true,
      'aktivasi_aplikasi': false,
      'aktivasi_web': false,
      'perangkat_id': null,
      'perangkat_model': null,
      'versi_app': null,
      'perangkat_diaktifkan': null,
      'terakhir_sinkron': null,
    };
    pengguna.add(u);
    return u;
  }

  void _isi() {
    final now = _jam();
    opsBulanan[DateTime(now.year, now.month - 1).toIso8601String().substring(0, 10)] = {'selisih': 4.2, 'opname': 2, 'hari': 6.5, 'lunas': 38};
    final admin = _p('Ibu Sari Admin', '+6281200000001', ['admin'], null);
    final uang = _p('Pak Johan Keuangan', '+6281200000002', ['keuangan'], null);
    final urus = _p('Ibu Rina Pengurus', '+6281200000003', ['pengurus'], null);
    final damping = _p('Ibu Ana Pendamping', '+6281200000004', ['pendamping'], 1);
    for (final u in [admin, uang, urus, damping]) {
      u['aktivasi_web'] = true;
    }
    final agen = _p('Pak Lukas Tuasikal', '+6281200000011', ['pengumpul'], 1)
      ..addAll({
        'aktivasi_aplikasi': true,
        'perangkat_id': _id(),
        'perangkat_model': 'Samsung A15',
        'versi_app': '1.0.0',
        'perangkat_diaktifkan': now.subtract(const Duration(days: 2)).toIso8601String(),
        'terakhir_sinkron': now.subtract(const Duration(hours: 3)).toIso8601String(),
      });
    _p('Ibu Maya Gudang', '+6281200000012', ['gudang', 'mutu'], 1).addAll({
      'aktivasi_aplikasi': true,
      'perangkat_id': _id(),
      'perangkat_model': 'Xiaomi Redmi 13',
      'versi_app': '1.0.0',
      'perangkat_diaktifkan': now.subtract(const Duration(days: 40)).toIso8601String(),
      'terakhir_sinkron': now.subtract(const Duration(days: 6)).toIso8601String(),
    });
    for (final u in [admin, uang, urus, damping]) {
      sandi['${u['no_hp']}'] = 'rahasia-demo-1';
    }
    String tgl(DateTime d) => d.toIso8601String().substring(0, 10);
    harga.addAll([
      {
        'id': 1,
        'komoditas': 'cengkeh',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 110000,
        'harga_b': 100000,
        'harga_c': 85000,
        'berlaku_dari': tgl(now.subtract(const Duration(days: 30))),
        'berlaku_sampai': tgl(now),
        'dibuat_oleh': admin['nama'],
        'dibuat_pada': now.toIso8601String(),
      },
      {
        'id': 2,
        'komoditas': 'pala',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 90000,
        'harga_b': 80000,
        'harga_c': 70000,
        'berlaku_dari': tgl(now.subtract(const Duration(days: 30))),
        'berlaku_sampai': tgl(now),
        'dibuat_oleh': admin['nama'],
        'dibuat_pada': now.toIso8601String(),
      },
    ]);
    final p1 = {
      'id': _id(),
      'kode': 'P1-00001',
      'nama': 'Maria Tuhumury',
      'desa': 'Hila',
      'wilayah_id': 1,
      'no_hp': '+6281311110001',
      'pengumpul': agen['nama'],
      'status': 'aktif',
      'kemungkinan_ganda': false,
      'digabung_ke': null,
      'jumlah_transaksi': 1,
      'luas_ha': 1.5,
      'dibuat_pada': now.toIso8601String(),
      'persetujuan_cara': 'tanda_tangan',
      'rekening': {'bank': 'BRI', 'nomor': '0123456789', 'atas_nama': 'Maria Tuhumury'},
    };
    final p2 = {
      ...p1,
      'id': _id(),
      'kode': 'P1-00002',
      'desa': 'Hila',
      'kemungkinan_ganda': true,
      'jumlah_transaksi': 0,
      'persetujuan_cara': 'kertas',
      'rekening': null,
    };
    petani.addAll([p1, p2]);
    final t1 = {
      'id': _id(),
      'kode_struk': 'K7M2Q9XA3B',
      'waktu': now.subtract(const Duration(hours: 5)).toIso8601String(),
      'waktu_server': now.toIso8601String(),
      'wilayah_id': 1,
      'pengumpul': agen['nama'],
      'pengumpul_id': agen['id'],
      'petani': p1['nama'],
      'petani_kode': p1['kode'],
      'komoditas': 'cengkeh',
      'kelas': 'A',
      'berat_gram': 12500,
      'harga_per_kg': 110000,
      'total': 1375000,
      'dikoreksi': false,
      'diterima_gudang': false,
      'tanda': <String>[],
      'sumber': 'aplikasi',
    };
    transaksi.add(t1);
    String tglBatch(DateTime d) => d.toIso8601String().substring(0, 10);
    batch.addAll([
      {
        'id': _id(),
        'kode': 'BX7K2M9QRA',
        'wilayah_id': 1,
        'gudang': 'Gudang Hila',
        'komoditas': 'cengkeh',
        'kelas': 'A',
        'status': 'dikirim',
        'jumlah_transaksi': 1,
        'berat_tercatat_gram': 12500,
        'berat_kirim_gram': 12000,
        'selisih_persen': 4.0,
        'tujuan': 'PT Rempah Ekspor Ambon',
        'angkutan': 'Truk DE 1234 AB',
        'tanggal_kirim': tglBatch(now.subtract(const Duration(days: 1))),
        'dibuat_oleh': 'Ibu Maya Gudang',
        'dibuat_pada': now.subtract(const Duration(days: 2)).toIso8601String(),
        'alasan_batal': null,
        'diterima_gram': 11000,
        'turun_kelas_gram': 600,
        'ditolak_gram': 400,
        'alasan_mutu': {'kadar_air': 700, 'benda_asing': 300},
        'penolakan_persen': 8.3,
        'dikoreksi': false,
        'transaksi': [
          {
            'kode_struk': t1['kode_struk'],
            'pengumpul': agen['nama'],
            'petani': 'Maria T******',
            'desa': 'Hila',
            'lahan_ha': 1.5,
            'berat_gram': 12500,
            'waktu_transaksi': t1['waktu'],
            'diterima_pada': now.subtract(const Duration(days: 3)).toIso8601String(),
          },
        ],
      },
      {
        'id': _id(),
        'kode': 'BDRAF23456',
        'wilayah_id': 1,
        'gudang': 'Gudang Hila',
        'komoditas': 'pala',
        'kelas': 'B',
        'status': 'draf',
        'jumlah_transaksi': 0,
        'berat_tercatat_gram': 0,
        'berat_kirim_gram': null,
        'selisih_persen': null,
        'tujuan': null,
        'angkutan': null,
        'tanggal_kirim': null,
        'dibuat_oleh': 'Ibu Maya Gudang',
        'dibuat_pada': now.toIso8601String(),
        'alasan_batal': null,
        'transaksi': <Map<String, dynamic>>[],
      },
    ]);
    // Transaksi lama yang sudah diterima gudang dengan selisih 5% (fee ditahan sampai diperiksa).
    transaksi.add({
      ...t1,
      'id': _id(),
      'kode_struk': 'Q3W8E2R5T7',
      'waktu': now.subtract(const Duration(days: 3)).toIso8601String(),
      'berat_gram': 8000,
      'total': 880000,
      'diterima_gudang': true,
      'berat_timbang_gram': 7600,
      'perlu_periksa': true,
      'selisih_persen': 5.0,
      'penerimaan_id': 'penerimaan-demo-1',
    });
    koreksi.add({
      'id': _id(),
      'transaksi_id': t1['id'],
      'kode_struk': t1['kode_struk'],
      'pengaju': agen['nama'],
      'pengaju_id': agen['id'],
      'petani': p1['nama'],
      'jenis': 'berat',
      'nilai_lama': {'berat_gram': 12500},
      'nilai_baru': {'berat_gram': 12000},
      'keterangan': 'salah baca timbangan',
      'ada_foto': true,
      'foto': base64Encode(_pngKecil),
      'status': 'menunggu',
      'alasan_keputusan': null,
      'diajukan_pada': now.subtract(const Duration(hours: 1)).toIso8601String(),
    });
    pengajuan.add({
      'id': _id(),
      'petani_id': p1['id'],
      'petani': p1['nama'],
      'kode': p1['kode'],
      'jenis': 'rekening',
      'nilai_baru': {'bank': 'BNI', 'nomor': '9876543210', 'atas_nama': 'Maria Tuhumury'},
      'keterangan': 'ganti bank',
      'pengaju': agen['nama'],
      'pengaju_id': agen['id'],
      'status': 'menunggu',
      'diajukan_pada': now.toIso8601String(),
    });
    opname.add({
      'id': _id(),
      'wilayah_id': 1,
      'gudang': 'Gudang Hila',
      'periode': tgl(DateTime(now.year, now.month)),
      'mode': 'saldo_awal',
      'baris': [
        {'komoditas': 'cengkeh', 'kelas': 'A', 'sistem_gram': 0, 'fisik_gram': 250000, 'alasan': null},
      ],
      'dicatat_oleh': 'Ibu Maya Gudang',
      'status': 'menunggu_ttd',
      'ttd_keuangan': null,
      'ttd_keuangan_pada': null,
    });
  }

  static final _pngKecil = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkqPpfDwAE/AH+0F2C5QAAAABJRU5ErkJggg==');

  Map<String, dynamic>? get _saya => pengguna.where((u) => u['id'] == _uid).firstOrNull;

  Set<String> get _izin {
    final u = _saya;
    if (u == null || u['aktif'] != true) return const {};
    final web = [for (final p in u['peran'] as List) Peran.dariKode('$p')].where((p) => p.kanal == Kanal.web).toSet();
    return {
      for (final p in web)
        for (final i in matriksIzin[p]!) i.kode,
    };
  }

  Map<String, dynamic> _permintaanPublik(Map<String, dynamic> r) {
    final ada = r['harga_per_kg'] != null;
    final hari = _jam().toIso8601String().substring(0, 10);
    return {
      for (final k in ['kode', 'perusahaan', 'negara', 'komoditas', 'kelas', 'jumlah_kg', 'bulan_kirim', 'catatan', 'status', 'dibuat_pada']) k: r[k],
      'penawaran': ada
          ? {
              'harga_per_kg': r['harga_per_kg'],
              'nilai': (r['harga_per_kg'] as int) * (r['jumlah_kg'] as int),
              'berlaku_sampai': r['berlaku_sampai'],
              'ditawarkan_pada': r['ditawarkan_pada'],
              'catatan': r['catatan_koperasi'],
              'kedaluwarsa': r['status'] == 'penawaran' && '${r['berlaku_sampai']}'.compareTo(hari) < 0,
            }
          : null,
      'balasan': r['balasan'],
      'nego_sebelumnya': r['balasan'] == null ? r['nego_sebelumnya'] : null,
    };
  }

  void _wajib(String? izin) {
    if (_saya == null || _saya!['aktif'] != true) throw const GalatApi('tidak_terautentikasi');
    if (izin != null && !_izin.contains(izin)) throw GalatApi('izin_ditolak:$izin');
  }

  static String _kodeStruk(Object? k) => '$k'.replaceFirst(RegExp(r'^\s*NRS1:', caseSensitive: false), '').replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
  static String _samar(String n) => n.trim().split(RegExp(r'\s+')).map((w) => '${w[0]}${'*' * (w.length - 1).clamp(1, 4)}').join(' ');
  String _labelBayar(Map<String, dynamic> t) {
    final tb = _terbayar(t['id'] as String), total = t['total'] as int;
    if (tb > total) return 'lebih_bayar';
    if (tb == total) return 'dibayar';
    if (_dijadwalkan(t['id'] as String) > 0) return 'dijadwalkan';
    return tb > 0 ? 'sebagian' : 'belum';
  }

  static DateTime _tambahHariKerja(DateTime d, int n) {
    var x = d;
    for (var i = 0; i < n;) {
      x = x.add(const Duration(days: 1));
      if (x.weekday < 6) i++;
    }
    return x;
  }

  Map<String, dynamic> _buatAduan(String kanal, Map<String, dynamic> p, String? petaniSesi) {
    if (!['bayar', 'timbang', 'harga', 'mutu', 'perilaku', 'data', 'lainnya'].contains(p['p_jenis'])) throw const GalatApi('input_tidak_valid:jenis');
    if ('${p['p_isi'] ?? ''}'.trim().length < 10) throw const GalatApi('input_tidak_valid:isi');
    Map<String, dynamic>? t;
    if ('${p['p_kode_struk'] ?? ''}'.trim().isNotEmpty) {
      t = transaksi.where((x) => x['kode_struk'] == _kodeStruk(p['p_kode_struk'])).firstOrNull ?? (throw const GalatApi('input_tidak_valid:kode_struk'));
    }
    const abjad = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final kode = 'AD${List.generate(6, (_) => abjad[_acak.nextInt(abjad.length)]).join()}';
    final tenggat = _tambahHariKerja(_jam(), 3).toIso8601String().substring(0, 10);
    aduan.add({
      'id': _id(),
      'kode': kode,
      'kanal': kanal,
      'jenis': p['p_jenis'],
      'isi': '${p['p_isi']}'.trim(),
      'kode_struk': t?['kode_struk'],
      'petani': t?['petani'] ?? petaniSesi ?? (p['p_petani'] == null ? null : petani.where((x) => x['id'] == p['p_petani']).firstOrNull?['nama']),
      'kontak': p['p_kontak'],
      'penanggung_jawab_id': null,
      'penanggung_jawab': null,
      'tenggat': tenggat,
      'status': 'baru',
      'berulang': false,
      'dicatat_oleh': kanal == 'web' ? null : _saya!['nama'],
      'dibuat_pada': _jam().toIso8601String(),
      'tindak': <Map<String, dynamic>>[],
    });
    return {'kode': kode, 'tenggat': tenggat};
  }

  Map<String, dynamic> _trx(Object? id) => transaksi.firstWhere((t) => t['id'] == id);
  Map<String, dynamic>? _petaniDari(Map<String, dynamic> t) => petani.where((x) => x['nama'] == t['petani']).firstOrNull;
  int _terbayar(String id) => bayar.where((b) => b['status'] == 'dibayar').fold<int>(0, (a, b) => a + ((b['rinci'] as Map)[id] as int? ?? 0));
  int _dijadwalkan(String id) => bayar.where((b) => b['status'] == 'dijadwalkan').fold<int>(0, (a, b) => a + ((b['rinci'] as Map)[id] as int? ?? 0));
  int _sisa(Map<String, dynamic> t) => (t['total'] as int) - _terbayar(t['id'] as String);

  Map<String, dynamic> _jadwal(List<String> ids, String cara, String? tanggal, String? catatan) {
    final t0 = _trx(ids.first);
    const abjad = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final kode = 'NR${List.generate(6, (_) => abjad[_acak.nextInt(abjad.length)]).join()}';
    final rinci = {for (final id in ids) id: _sisa(_trx(id))};
    final b = {
      'id': _id(),
      'kode': kode,
      'petani_id': _petaniDari(t0)?['id'],
      'petani': t0['petani'],
      'cara': cara,
      'pengumpul': cara == 'tunai' ? t0['pengumpul'] : null,
      'jumlah': rinci.values.fold<int>(0, (a, x) => a + x),
      'status': 'dijadwalkan',
      'tanggal_jadwal': tanggal ?? _jam().toIso8601String().substring(0, 10),
      'dijadwalkan_oleh': _saya!['nama'],
      'dibayar_pada': null,
      'sumber_lunas': null,
      'rujukan': null,
      'catatan': catatan,
      'transaksi': ids,
      'rinci': rinci,
      'rekening': _petaniDari(t0)?['rekening'],
    };
    bayar.add(b);
    _audit('jadwalkan_bayar', 'pembayaran', catatan, 'bayar.kelola');
    return {'id': b['id'], 'kode': kode, 'jumlah': b['jumlah'], 'cara': cara, 'petani': b['petani']};
  }

  String _statusFee(Map<String, dynamic> t) => _feeDibayar.containsKey(t['id'])
      ? 'dibayar'
      : t['diterima_gudang'] != true
      ? 'menyusul'
      : t['perlu_periksa'] == true && t['diperiksa'] != true
      ? 'ditahan'
      : 'siap';
  int _fee(Map<String, dynamic> t) =>
      _feeDibayar[t['id']] ??
      feeTransaksi(
        totalRp: t['total'] as int,
        beratTercatatGram: t['berat_gram'] as int,
        beratTimbangGram: (t['berat_timbang_gram'] ?? t['berat_gram']) as int,
        basisPoin: 50,
      );

  Map<String, dynamic>? _hargaPada(String k, int? wilayah, String hari) {
    final calon =
        harga
            .where((h) => h['komoditas'] == k && (h['wilayah_id'] == null || h['wilayah_id'] == wilayah) && '${h['berlaku_dari']}'.compareTo(hari) <= 0)
            .toList()
          ..sort((x, y) {
            final w = (x['wilayah_id'] == null ? 1 : 0).compareTo(y['wilayah_id'] == null ? 1 : 0);
            return w != 0 ? w : '${y['berlaku_dari']}'.compareTo('${x['berlaku_dari']}');
          });
    return calon.firstOrNull;
  }

  Map<String, dynamic> _terbitHarga(String k, int? wilayah, int a, int b, int c, String dari, String? sampai, Object? alasan, bool konfirmasi) {
    final m = periksaTabelHarga(a: a, b: b, c: c);
    if (m != null) throw GalatApi(m);
    _alasan(alasan);
    if (sampai == null || DateTime.parse(sampai).isBefore(DateTime.parse(dari))) throw const GalatApi('input_tidak_valid:periode');
    final lama = harga.where((h) => h['komoditas'] == k && h['wilayah_id'] == wilayah).lastOrNull;
    if (lama != null && !DateTime.parse(dari).isAfter(DateTime.parse('${lama['berlaku_sampai']}'))) {
      throw const GalatApi('input_tidak_valid:periode_tumpang_tindih');
    }
    final banding = lama ?? _hargaPada(k, wilayah, dari);
    if (banding != null && perubahanHargaBesar(lama: banding['harga_a'] as int, baru: a) && !konfirmasi) throw const GalatApi('perlu_konfirmasi_harga');
    final versi = harga.where((h) => h['komoditas'] == k).fold<int>(0, (x, h) => h['versi'] as int > x ? h['versi'] as int : x) + 1;
    harga.add({
      'id': harga.length + 1,
      'komoditas': k,
      'versi': versi,
      'wilayah_id': wilayah,
      'harga_a': a,
      'harga_b': b,
      'harga_c': c,
      'berlaku_dari': dari,
      'berlaku_sampai': sampai,
      'dibuat_oleh': _saya!['nama'],
      'dibuat_pada': _jam().toIso8601String(),
    });
    _audit('terbitkan_harga', 'harga_acuan', '$alasan', 'harga.kelola');
    return {'id': harga.length, 'versi': versi};
  }

  void _audit(String aksi, String objek, String? alasan, String? izin) => audit.insert(0, {
    'id': audit.length + 1,
    'waktu': _jam().toIso8601String(),
    'pelaku': _uid,
    'nama_pelaku': _saya?['nama'],
    'peran': null,
    'izin': izin,
    'aksi': aksi,
    'objek': objek,
    'objek_id': null,
    'sebelum': null,
    'sesudah': null,
    'alasan': alasan,
    'hash': 'demo',
  });

  static String? _samarHp(String? h) =>
      h == null ? null : (h.length <= 8 ? '*' * h.length : '${h.substring(0, 6)}${'*' * (h.length - 9)}${h.substring(h.length - 3)}');

  /// Petani tanpa transaksi ≥ 24 bulan (parameter retensi_kontak_bulan) yang kontaknya belum disamarkan.
  List<Map<String, dynamic>> _lewatRetensi() => [
    for (final x in petani)
      if (x['disamarkan_pada'] == null &&
          (x['no_hp'] != null || x['rekening'] != null) &&
          _jam().difference(DateTime.parse('${x['terakhir_aktif'] ?? x['dibuat_pada']}')).inDays > 730)
        x,
  ];

  void _alasan(Object? a) {
    if (a == null || '$a'.trim().length < 3) throw const GalatApi('alasan_wajib');
  }

  String _hp(String hp) {
    var d = hp.replaceAll(RegExp(r'\D'), '');
    if (d.startsWith('0')) d = '62${d.substring(1)}';
    return '+$d';
  }

  @override
  bool get sudahMasuk => _uid != null;

  @override
  Future<void> masuk(String noHp, String kataSandi) async {
    final hp = _hp(noHp);
    final u = pengguna.where((x) => x['no_hp'] == hp && x['aktivasi_web'] == true && x['aktif'] == true).firstOrNull;
    if (u == null || sandi[hp] != kataSandi) throw const GalatApi('login_salah');
    _uid = u['id'] as String;
  }

  @override
  Future<void> aktivasi({required String kode, required String noHp, required String kataSandi}) async {
    if (kataSandi.length < 10) throw const GalatApi('input_tidak_valid:kata_sandi');
    final k = kode.trim().toUpperCase().replaceFirst('NR1:', '');
    final x = this.kode.where((c) => c['kode'] == k && c['dipakai'] != true && DateTime.parse('${c['kedaluwarsa']}').isAfter(_jam())).firstOrNull;
    final u = x == null ? null : pengguna.firstWhere((p) => p['id'] == x['pengguna_id']);
    if (x == null || u == null || u['no_hp'] != _hp(noHp)) throw const GalatApi('kode_tidak_valid');
    if (x['kanal'] != 'web') throw const GalatApi('kanal_tidak_sesuai');
    x['dipakai'] = true;
    u['aktivasi_web'] = true;
    sandi['${u['no_hp']}'] = kataSandi;
    _uid = u['id'] as String;
  }

  @override
  Future<void> keluar() async => _uid = null;

  @override
  Future<dynamic> rpc(String f, [Map<String, dynamic>? p]) async {
    p ??= const {};
    switch (f) {
      case 'saya':
        _wajib(null);
        final u = _saya!;
        final w = wilayah.where((x) => x['id'] == u['wilayah_id']).firstOrNull;
        return {
          'id': u['id'],
          'nama': u['nama'],
          'kanal': 'web',
          'wilayah': w,
          'peran': [
            for (final x in u['peran'] as List)
              if (Peran.dariKode('$x').kanal == Kanal.web) x,
          ],
          'peran_semua': u['peran'],
          'izin': _izin.toList(),
        };
      case 'daftar_wilayah':
        _wajib(null);
        return wilayah;
      case 'daftar_pengguna':
        _wajib('pengguna.kelola');
        return pengguna;
      case 'buat_pengguna':
        _wajib('pengguna.kelola');
        final peran = {for (final x in p['p_peran'] as List) Peran.dariKode('$x')};
        final m = periksaSusunanPeran(peran, punyaWilayah: p['p_wilayah_id'] != null);
        if (m != null) throw GalatApi(m);
        final u = _p('${p['p_nama']}', _hp('${p['p_no_hp']}'), [for (final x in peran) x.kode], p['p_wilayah_id'] as int?);
        _audit('buat_pengguna', 'pengguna', null, 'pengguna.kelola');
        return {'pengguna_id': u['id']};
      case 'ubah_peran_pengguna':
        _wajib('pengguna.kelola');
        _alasan(p['p_alasan']);
        if (p['p_pengguna_id'] == _uid) throw const GalatApi('tidak_boleh_diri_sendiri');
        final peran = {for (final x in p['p_peran'] as List) Peran.dariKode('$x')};
        final m = periksaSusunanPeran(peran, punyaWilayah: p['p_wilayah_id'] != null);
        if (m != null) throw GalatApi(m);
        pengguna.firstWhere((u) => u['id'] == p!['p_pengguna_id'])
          ..['peran'] = [for (final x in peran) x.kode]
          ..['wilayah_id'] = p['p_wilayah_id'];
        _audit('ubah_peran', 'pengguna', '${p['p_alasan']}', 'pengguna.kelola');
        return null;
      case 'ubah_status_pengguna':
        _wajib('pengguna.kelola');
        _alasan(p['p_alasan']);
        if (p['p_pengguna_id'] == _uid) throw const GalatApi('tidak_boleh_diri_sendiri');
        pengguna.firstWhere((u) => u['id'] == p!['p_pengguna_id'])['aktif'] = p['p_aktif'];
        _audit('ubah_status', 'pengguna', '${p['p_alasan']}', 'pengguna.kelola');
        return null;
      case 'terbitkan_kode_aktivasi':
        _wajib('pengguna.kelola');
        _alasan(p['p_alasan']);
        const abjad = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
        final s = List.generate(8, (_) => abjad[_acak.nextInt(abjad.length)]).join();
        final k = '${s.substring(0, 4)}-${s.substring(4)}';
        final qr = p['p_metode'] == 'qr';
        final exp = _jam().add(qr ? const Duration(minutes: 15) : const Duration(hours: 24));
        for (final c in kode.where((c) => c['pengguna_id'] == p!['p_pengguna_id'] && c['kanal'] == p['p_kanal'])) {
          c['dipakai'] = true;
        }
        kode.add({'kode': k, 'pengguna_id': p['p_pengguna_id'], 'kanal': p['p_kanal'], 'kedaluwarsa': exp.toIso8601String()});
        _audit('terbitkan_kode', 'kode_aktivasi', '${p['p_alasan']}', 'pengguna.kelola');
        return {'kode_aktivasi': k, 'kedaluwarsa': exp.toUtc().toIso8601String(), 'kanal': p['p_kanal'], 'metode': p['p_metode'], 'isi_qr': 'NR1:$k'};
      case 'cabut_perangkat':
        _wajib('perangkat.kelola');
        _alasan(p['p_alasan']);
        pengguna.firstWhere((u) => u['perangkat_id'] == p!['p_perangkat_id'])
          ..['perangkat_id'] = null
          ..['perangkat_diaktifkan'] = null
          ..['perangkat_model'] = null;
        _audit('cabut_perangkat', 'perangkat', '${p['p_alasan']}', 'perangkat.kelola');
        return null;
      case 'monitor_sinkron':
        _wajib('perangkat.kelola');
        return [
          for (final u in pengguna.where((u) => u['perangkat_id'] != null))
            {
              'perangkat_id': u['perangkat_id'],
              'pengguna': u['nama'],
              'peran': u['peran'],
              'wilayah_id': u['wilayah_id'],
              'model': u['perangkat_model'],
              'versi_app': u['versi_app'],
              'terakhir_sinkron': u['terakhir_sinkron'],
              'tertunda': 0,
              'kiriman_24j': 3,
              'ditolak_7h': u['nama'] == 'Pak Lukas Tuasikal' ? 1 : 0,
              'jam_perangkat_terakhir': u['terakhir_sinkron'],
            },
        ];
      case 'kiriman_ditolak':
        _wajib('perangkat.kelola');
        return [
          {
            'id_klien': _id(),
            'jenis': 'transaksi',
            'galat': 'total_tidak_sesuai',
            'waktu_perangkat': _jam().toIso8601String(),
            'waktu_server': _jam().toIso8601String(),
          },
        ];
      case 'daftar_harga':
        _wajib('harga.baca');
        return harga.reversed.toList();
      case 'terbitkan_harga':
        _wajib('harga.kelola');
        return _terbitHarga(
          p['p_komoditas'] as String,
          null,
          p['p_a'] as int,
          p['p_b'] as int,
          p['p_c'] as int,
          '${p['p_dari']}',
          p['p_sampai'] == null ? null : '${p['p_sampai']}',
          p['p_alasan'],
          p['p_konfirmasi'] == true,
        );
      case 'simpan_harga':
        _wajib('harga.kelola');
        if (p['p_draf'] != true) {
          return _terbitHarga(
            p['p_komoditas'] as String,
            p['p_wilayah'] as int?,
            p['p_a'] as int,
            p['p_b'] as int,
            p['p_c'] as int,
            '${p['p_dari']}',
            p['p_sampai'] == null ? null : '${p['p_sampai']}',
            p['p_alasan'],
            p['p_konfirmasi'] == true,
          );
        }
        final m = periksaTabelHarga(a: p['p_a'] as int, b: p['p_b'] as int, c: p['p_c'] as int);
        if (m != null) throw GalatApi(m);
        _alasan(p['p_alasan']);
        final id = draf.length + 1;
        draf.add({
          'id': id,
          'komoditas': p['p_komoditas'],
          'wilayah_id': p['p_wilayah'],
          'harga_a': p['p_a'],
          'harga_b': p['p_b'],
          'harga_c': p['p_c'],
          'berlaku_dari': p['p_dari'],
          'berlaku_sampai': p['p_sampai'],
          'catatan': p['p_alasan'],
          'dibuat_oleh': _saya!['nama'],
          'dibuat_pada': _jam().toIso8601String(),
          'status': 'draf',
        });
        _audit('simpan_draf_harga', 'harga_acuan', '${p['p_alasan']}', 'harga.kelola');
        return {'id_draf': id};
      case 'daftar_draf_harga':
        _wajib('harga.kelola');
        return draf.where((d) => d['status'] == 'draf').toList();
      case 'terbitkan_draf_harga':
        _wajib('harga.kelola');
        final d = draf.where((x) => x['id'] == p!['p_id'] && x['status'] == 'draf').firstOrNull;
        if (d == null) throw const GalatApi('input_tidak_valid:draf');
        final r = _terbitHarga(
          d['komoditas'] as String,
          d['wilayah_id'] as int?,
          d['harga_a'] as int,
          d['harga_b'] as int,
          d['harga_c'] as int,
          '${d['berlaku_dari']}',
          '${d['berlaku_sampai']}',
          p['p_alasan'],
          p['p_konfirmasi'] == true,
        );
        d['status'] = 'terbit';
        return r;
      case 'batalkan_draf_harga':
        _wajib('harga.kelola');
        _alasan(p['p_alasan']);
        final d = draf.where((x) => x['id'] == p!['p_id'] && x['status'] == 'draf').firstOrNull;
        if (d == null) throw const GalatApi('input_tidak_valid:draf');
        d['status'] = 'batal';
        _audit('batalkan_draf_harga', 'harga_acuan', '${p['p_alasan']}', 'harga.kelola');
        return null;
      case 'papan_harga':
        _wajib('harga.baca');
        final hari = _jam().toIso8601String().substring(0, 10);
        return [
          for (final k in Komoditas.values)
            if (_hargaPada(k.kode, p['p_wilayah'] as int?, hari) case final h?)
              {
                'komoditas': k.kode,
                'nama_komoditas': k.label,
                'versi': h['versi'],
                'berlaku_untuk': h['wilayah_id'] == null ? 'Semua wilayah' : 'Wilayah ini',
                'harga_a': h['harga_a'],
                'harga_b': h['harga_b'],
                'harga_c': h['harga_c'],
                'berlaku_dari': h['berlaku_dari'],
                'berlaku_sampai': h['berlaku_sampai'],
              },
        ];
      case 'panduan_mutu':
        _wajib('harga.baca');
        return panduan.values.toList();
      case 'simpan_panduan_mutu':
        _wajib('harga.kelola');
        _alasan(p['p_alasan']);
        final ciri = '${p['p_ciri'] ?? ''}'.trim();
        if (ciri.length < 5) throw const GalatApi('input_tidak_valid:ciri');
        final kunci = '${p['p_komoditas']}|${p['p_kelas']}';
        panduan[kunci] = {
          'komoditas': p['p_komoditas'],
          'kelas': p['p_kelas'],
          'ciri': ciri,
          'foto': p['p_foto_base64'] ?? panduan[kunci]?['foto'],
          'diubah_pada': _jam().toIso8601String(),
        };
        _audit('ubah_panduan_mutu', 'panduan_mutu', '${p['p_alasan']}', 'harga.kelola');
        return null;
      case 'daftar_koreksi':
        _wajib('koreksi.setujui');
        return koreksi.where((k) => k['status'] == (p!['p_status'] ?? 'menunggu')).toList();
      case 'foto_bukti_koreksi':
        _wajib('koreksi.setujui');
        return koreksi.firstWhere((k) => k['id'] == p!['p_id'])['foto'];
      case 'putuskan_koreksi':
        _wajib('koreksi.setujui');
        _alasan(p['p_alasan']);
        final k = koreksi.firstWhere((k) => k['id'] == p!['p_id']);
        if (k['pengaju_id'] == _uid) throw const GalatApi('tidak_boleh_diri_sendiri');
        if (p['p_setuju'] == true && _dijadwalkan(k['transaksi_id'] as String) > 0) throw const GalatApi('bayar_terjadwal');
        if (p['p_setuju'] == true && _terbayar(k['transaksi_id'] as String) > 0) {
          k['status'] = 'menunggu_keuangan';
          k['disetujui_admin'] = _saya!['nama'];
          k['disetujui_admin_id'] = _uid;
          k['alasan_admin'] = p['p_alasan'];
          _audit('setujui_koreksi_admin', 'transaksi', '${p['p_alasan']}', 'koreksi.setujui');
          return null;
        }
        k['status'] = p['p_setuju'] == true ? 'disetujui' : 'ditolak';
        if (p['p_setuju'] == true) {
          final t = transaksi.firstWhere((t) => t['id'] == k['transaksi_id']);
          final baru = (k['nilai_baru'] as Map)['berat_gram'] as int?;
          if (baru != null) {
            t['berat_gram'] = baru;
            t['total'] = baru * (t['harga_per_kg'] as int) ~/ 1000;
          }
          t['dikoreksi'] = true;
        }
        _audit('putuskan_koreksi', 'koreksi', '${p['p_alasan']}', 'koreksi.setujui');
        return null;
      case 'daftar_koreksi_dibayar':
        _wajib('koreksi.setujui_dibayar');
        return [
          for (final k in koreksi.where((k) => k['status'] == 'menunggu_keuangan'))
            {...k, 'total_lama': _trx(k['transaksi_id'])['total'], 'terbayar': _terbayar(k['transaksi_id'] as String)},
        ];
      case 'foto_bukti_koreksi_dibayar':
        _wajib('koreksi.setujui_dibayar');
        return koreksi.firstWhere((k) => k['id'] == p!['p_id'])['foto'];
      case 'putuskan_koreksi_dibayar':
        _wajib('koreksi.setujui_dibayar');
        _alasan(p['p_alasan']);
        final k = koreksi.where((k) => k['id'] == p!['p_id'] && k['status'] == 'menunggu_keuangan').firstOrNull;
        if (k == null) throw const GalatApi('input_tidak_valid:koreksi');
        if (k['pengaju_id'] == _uid || k['disetujui_admin_id'] == _uid) throw const GalatApi('tidak_boleh_diri_sendiri');
        k['status'] = p['p_setuju'] == true ? 'disetujui' : 'ditolak';
        if (p['p_setuju'] == true) {
          final t = _trx(k['transaksi_id']);
          final baru = (k['nilai_baru'] as Map)['berat_gram'] as int?;
          if (baru != null) {
            t['berat_gram'] = baru;
            t['total'] = baru * (t['harga_per_kg'] as int) ~/ 1000;
          }
          t['dikoreksi'] = true;
        }
        _audit(p['p_setuju'] == true ? 'setujui_koreksi_dibayar' : 'tolak_koreksi_dibayar', 'koreksi', '${p['p_alasan']}', 'koreksi.setujui_dibayar');
        return null;
      // ---------------------------------------------------------------- pembayaran (F5, F6)
      case 'ringkasan_bayar':
        _wajib('bayar.kelola');
        final dibayar = bayar.where((b) => b['status'] == 'dibayar').toList();
        return {
          'rata_hari_bayar': dibayar.isEmpty
              ? null
              : (dibayar
                            .map(
                              (b) =>
                                  DateTime.parse(
                                    '${b['dibayar_pada']}',
                                  ).difference(DateTime.parse('${_trx((b['transaksi'] as List).first)['waktu']}')).inHours /
                                  24,
                            )
                            .reduce((a, x) => a + x) /
                        dibayar.length)
                    .toStringAsFixed(1),
          'dibayar_jumlah': dibayar.fold<int>(0, (a, b) => a + (b['jumlah'] as int)),
          'tagihan_belum': transaksi.fold<int>(0, (a, t) => _dijadwalkan(t['id'] as String) > 0 ? a : a + _sisa(t)),
          'dijadwalkan': bayar.where((b) => b['status'] == 'dijadwalkan').fold<int>(0, (a, b) => a + (b['jumlah'] as int)),
          'lewat_8_hari': transaksi.where((t) => _sisa(t) > 0 && _jam().difference(DateTime.parse('${t['waktu']}')).inDays > 8).length,
          'lebih_bayar': [
            for (final t in transaksi.where((t) => _sisa(t) < 0))
              {
                'transaksi_id': t['id'],
                'kode_struk': t['kode_struk'],
                'petani': t['petani'],
                'total': t['total'],
                'terbayar': _terbayar(t['id'] as String),
                'selisih': -_sisa(t),
              },
          ],
        };
      // ---------------------------------------------------------------- portal petani (publik) & pengaduan
      case 'verifikasi_struk':
        final kode = _kodeStruk(p['p_kode']);
        final t = transaksi.where((t) => t['kode_struk'] == kode).firstOrNull;
        if (t == null) return {'sah': false};
        return {
          'sah': true,
          'kode_struk': t['kode_struk'],
          'waktu': t['waktu'],
          'komoditas': t['komoditas'],
          'kelas': t['kelas'],
          'berat_gram': t['berat_gram'],
          'harga_per_kg': t['harga_per_kg'],
          'total': t['total'],
          'dikoreksi': t['dikoreksi'],
          'status_bayar': _labelBayar(t),
          'petani': _samar('${t['petani']}'),
          'pengumpul': _samar('${t['pengumpul']}'),
          'wilayah': 'Leihitu (Gudang Hila)',
          'sumber': t['sumber'],
        };
      case 'status_cadangan':
        _wajibSalahSatu(['cadangan.baca', 'cadangan.kelola']);
        final hari = DateTime.parse(_jam().toIso8601String().substring(0, 10));
        final lulus = ujiPulih.where((x) => x['berhasil'] == true && x['baris_cocok'] == true).toList()
          ..sort((a, b) => '${b['tanggal_uji']}'.compareTo('${a['tanggal_uji']}'));
        final l = lulus.firstOrNull;
        final tg = l == null ? null : DateTime.parse('${l['tanggal_uji']}');
        final jt = tg == null ? null : DateTime(tg.year, tg.month + 3, tg.day);
        return {
          'target': {'rpo_jam': 24, 'rto_menit': 480, 'interval_bulan': 3},
          'lulus_terakhir': l,
          'jatuh_tempo': jt?.toIso8601String().substring(0, 10),
          'terlambat': jt == null || jt.isBefore(hari),
          'rto_terpenuhi': l == null ? null : (l['durasi_menit'] as num) <= 480,
          'riwayat': [...ujiPulih]..sort((a, b) => '${b['tanggal_uji']}'.compareTo('${a['tanggal_uji']}')),
        };
      case 'catat_uji_pulih':
        _wajib('cadangan.kelola');
        final hari = _jam().toIso8601String().substring(0, 10);
        final tgl = '${p['p_tanggal_uji'] ?? ''}';
        if (DateTime.tryParse(tgl) == null || tgl.compareTo(hari) > 0) throw const GalatApi('input_tidak_valid:tanggal_uji');
        final wc = DateTime.tryParse('${p['p_waktu_cadangan'] ?? ''}');
        if (wc == null || wc.isAfter(_jam()) || wc.toIso8601String().substring(0, 10).compareTo(tgl) > 0) {
          throw const GalatApi('input_tidak_valid:waktu_cadangan');
        }
        if ('${p['p_berkas'] ?? ''}'.trim().length < 3) throw const GalatApi('input_tidak_valid:berkas');
        if ((p['p_ukuran_mb'] as num? ?? 0) <= 0) throw const GalatApi('input_tidak_valid:ukuran');
        final sha = '${p['p_sha256'] ?? ''}'.trim().toLowerCase();
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) throw const GalatApi('input_tidak_valid:sha256');
        if ((p['p_durasi_menit'] as num? ?? 0) < 1) throw const GalatApi('input_tidak_valid:durasi');
        if (p['p_jumlah_tabel'] == null || p['p_jumlah_baris'] == null) throw const GalatApi('input_tidak_valid:jumlah');
        final cat = '${p['p_catatan'] ?? ''}'.trim();
        if (!(p['p_berhasil'] == true && p['p_baris_cocok'] == true) && cat.length < 5) throw const GalatApi('input_tidak_valid:catatan');
        final id = _id();
        ujiPulih.add({
          'id': id,
          'waktu_cadangan': wc.toUtc().toIso8601String(),
          'tanggal_uji': tgl,
          'berkas': '${p['p_berkas']}'.trim(),
          'ukuran_mb': p['p_ukuran_mb'],
          'sha256': sha,
          'durasi_menit': p['p_durasi_menit'],
          'jumlah_tabel': p['p_jumlah_tabel'],
          'jumlah_baris': p['p_jumlah_baris'],
          'baris_cocok': p['p_baris_cocok'],
          'berhasil': p['p_berhasil'],
          'catatan': cat.isEmpty ? null : cat,
          'pencatat': _saya!['nama'],
          'dicatat_pada': _jam().toIso8601String(),
        });
        _audit('catat_uji_pulih', 'cadangan', null, 'cadangan.kelola');
        return id;
      case 'telusur_batch':
        final kode = '${p['p_kode'] ?? ''}'.replaceFirst(RegExp(r'^\s*NRB1:', caseSensitive: false), '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
        final b = batch.where((b) => b['kode'] == kode && b['status'] == 'dikirim').firstOrNull;
        if (b == null) return {'sah': false};
        final asal = <String, Map<String, dynamic>>{};
        for (final t in (b['transaksi'] as List? ?? const [])) {
          final trx = transaksi.where((x) => x['kode_struk'] == t['kode_struk']).firstOrNull;
          final nama = _samar('${trx?['petani'] ?? t['petani']}');
          final a = asal.putIfAbsent(
            '$nama|${t['desa']}',
            () => {'petani': nama, 'desa': t['desa'], 'berat_gram': 0, 'transaksi': 0, 'lahan_ha': t['lahan_ha']},
          );
          a['berat_gram'] = (a['berat_gram'] as num) + (t['berat_gram'] as num);
          a['transaksi'] = (a['transaksi'] as int) + 1;
        }
        final ut = telusur.values.expand((l) => l).where((x) => x['batch_id'] == b['id'] && x['tertelusur'] != null).lastOrNull;
        return {
          'sah': true,
          'kode': b['kode'],
          'komoditas': b['komoditas'],
          'kelas': b['kelas'],
          'tanggal_kirim': b['tanggal_kirim'],
          'berat_kirim_gram': b['berat_kirim_gram'],
          'tujuan': b['tujuan'],
          'wilayah': 'Leihitu (Gudang Hila)',
          'terlacak_sistem': asal.values.every((a) => a['lahan_ha'] != null) && asal.isNotEmpty,
          'uji_telusur': ut == null ? null : {'periode': ut['periode'], 'tertelusur': ut['tertelusur']},
          'asal': asal.values.toList()..sort((x, y) => (y['berat_gram'] as num).compareTo(x['berat_gram'] as num)),
        };
      case 'masuk_petani':
        final t = transaksi.where((t) => t['kode_struk'] == _kodeStruk(p!['p_kode_struk'])).firstOrNull;
        final pt = t == null ? null : _petaniDari(t);
        if (pt != null && pt['no_hp'] == null) return {'galat': 'hp_belum_terdaftar'};
        if (pt == null || !'${pt['no_hp']}'.endsWith('${p['p_hp4']}') || '${p['p_hp4']}'.length != 4) return {'galat': 'data_tidak_cocok'};
        final token = _id() + _id();
        _sesiPetani[token] = '${pt['nama']}';
        return {'token': token, 'nama': pt['nama'], 'kode': pt['kode'], 'berlaku_menit': 30};
      case 'riwayat_petani':
        final nama = _sesiPetani[p['p_token']] ?? (throw const GalatApi('sesi_petani_habis'));
        return {
          'transaksi': [
            for (final t in transaksi.where((t) => t['petani'] == nama))
              {
                'kode_struk': t['kode_struk'],
                'waktu': t['waktu'],
                'komoditas': t['komoditas'],
                'kelas': t['kelas'],
                'berat_gram': t['berat_gram'],
                'harga_per_kg': t['harga_per_kg'],
                'total': t['total'],
                'terbayar': _terbayar(t['id'] as String),
                'dikoreksi': t['dikoreksi'],
                'status_bayar': _labelBayar(t),
                'dibayar_pada': null,
              },
          ],
          'aduan': [
            for (final a in aduan.where((a) => a['petani'] == nama))
              {'kode': a['kode'], 'jenis': a['jenis'], 'status': a['status'], 'dibuat_pada': a['dibuat_pada']},
          ],
        };
      case 'keluar_petani':
        _sesiPetani.remove(p['p_token']);
        return null;
      case 'kirim_aduan':
        return _buatAduan('web', p, _sesiPetani[p['p_token']]);
      case 'kirim_permintaan':
        String t(String k) => '${p![k] ?? ''}'.trim();
        if (t('p_perusahaan').length < 2) throw const GalatApi('input_tidak_valid:perusahaan');
        if (t('p_negara').length < 2) throw const GalatApi('input_tidak_valid:negara');
        if (t('p_kontak').length < 5) throw const GalatApi('input_tidak_valid:kontak');
        final kg = (p['p_jumlah_kg'] as num?)?.toInt() ?? 0;
        if (kg < 50 || kg > 1000000) throw const GalatApi('input_tidak_valid:jumlah_kg');
        final kode =
            'PP${String.fromCharCodes([for (var i = 0; i < 8; i++) 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'.codeUnitAt((permintaan.length * 7 + i * 13 + 5) % 32)])}';
        final r = <String, dynamic>{
          'id': 'pp-${permintaan.length + 1}',
          'kode': kode,
          'perusahaan': t('p_perusahaan'),
          'negara': t('p_negara'),
          'kontak': t('p_kontak'),
          'komoditas': p['p_komoditas'],
          'kelas': p['p_kelas'],
          'jumlah_kg': kg,
          'bulan_kirim': p['p_bulan_kirim'],
          'catatan': t('p_catatan').isEmpty ? null : t('p_catatan'),
          'status': 'baru',
          'dibuat_pada': _jam().toIso8601String(),
        };
        permintaan.insert(0, r);
        return _permintaanPublik(r);
      case 'cek_permintaan':
        final kode = '${p['p_kode'] ?? ''}'.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
        final r = permintaan.where((x) => x['kode'] == kode).firstOrNull;
        return r == null ? {'ada': false} : {'ada': true, ..._permintaanPublik(r)};
      case 'bukti_mutu':
        return {
          'bulan': [
            {'periode': '2026-11-01', 'telusur_persen': 93.3, 'penolakan_persen': 8.4, 'batch_dikirim': 6},
            {'periode': '2026-10-01', 'telusur_persen': 90.0, 'penolakan_persen': 9.7, 'batch_dikirim': 5},
          ],
        };
      case 'daftar_permintaan':
        _wajib('pembeli.kelola');
        return [
          for (final r in permintaan)
            if (p['p_status'] == null || r['status'] == p['p_status']) {..._permintaanPublik(r), 'id': r['id'], 'kontak': r['kontak']},
        ];
      case 'tindak_permintaan':
        _wajib('pembeli.kelola');
        final r = permintaan.where((x) => x['id'] == p!['p_id']).firstOrNull;
        if (r == null) throw const GalatApi('input_tidak_valid:permintaan');
        final ke = '${p['p_status']}';
        const boleh = {
          'baru': ['dihubungi', 'penawaran', 'batal'],
          'dihubungi': ['penawaran', 'batal'],
          'penawaran': ['penawaran', 'sepakat', 'batal'],
          'diterima': ['sepakat', 'batal'],
          'nego': ['penawaran', 'batal'],
        };
        if (!(boleh[r['status']] ?? const []).contains(ke)) throw const GalatApi('status_tidak_valid');
        final catatan = '${p['p_catatan'] ?? ''}'.trim();
        if (ke == 'penawaran') {
          final h = (p['p_harga_per_kg'] as num?)?.toInt() ?? 0;
          if (h <= 0) throw const GalatApi('input_tidak_valid:harga');
          final b = DateTime.tryParse('${p['p_berlaku_sampai']}');
          final hari = DateTime(_jam().year, _jam().month, _jam().day);
          if (b == null || b.isBefore(hari) || b.isAfter(hari.add(const Duration(days: 90)))) throw const GalatApi('input_tidak_valid:berlaku_sampai');
          r['harga_per_kg'] = h;
          r['berlaku_sampai'] = '${p['p_berlaku_sampai']}';
          r['ditawarkan_pada'] = _jam().toIso8601String();
          final lama = r.remove('balasan');
          if (lama is Map) {
            r['nego_sebelumnya'] = {'catatan': lama['catatan'], 'harga_diminta_per_kg': lama['harga_diminta_per_kg'], 'dibalas_pada': lama['dibalas_pada']};
          }
        }
        if (ke == 'batal' && catatan.length < 5) throw const GalatApi('alasan_wajib');
        if (catatan.isNotEmpty) r['catatan_koperasi'] = catatan;
        r['status'] = ke;
        _audit('tindak_permintaan', 'permintaan', catatan.isEmpty ? null : catatan, 'pembeli.kelola');
        return null;
      case 'balas_penawaran':
        final kode = '${p['p_kode'] ?? ''}'.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
        String bersih(Object? k) => '${k ?? ''}'.toLowerCase().replaceAll(RegExp(r'[\s\-\.\(\)\+]'), '');
        final r = permintaan.where((x) => x['kode'] == kode).firstOrNull;
        if (r == null || bersih(r['kontak']) != bersih(p['p_kontak'])) return {'galat': 'kontak_tidak_cocok'};
        final hari = _jam().toIso8601String().substring(0, 10);
        if (r['status'] != 'penawaran' || '${r['berlaku_sampai']}'.compareTo(hari) < 0) throw const GalatApi('penawaran_tidak_bisa_dibalas');
        final j = '${p['p_balasan']}';
        final cat = '${p['p_catatan'] ?? ''}'.trim();
        if (j != 'terima' && cat.length < 5) throw const GalatApi('alasan_wajib');
        r['status'] = const {'terima': 'diterima', 'nego': 'nego'}[j] ?? 'batal';
        r['balasan'] = {
          'jenis': j,
          'catatan': cat.isEmpty ? null : cat,
          'harga_diminta_per_kg': j == 'nego' ? p['p_harga_diminta_per_kg'] : null,
          'dibalas_pada': _jam().toIso8601String(),
        };
        return {'ada': true, ..._permintaanPublik(r)};
      case 'cek_aduan':
        final a = aduan.where((a) => a['kode'] == '${p!['p_kode']}'.trim().toUpperCase()).firstOrNull;
        if (a == null) return {'ada': false};
        return {
          'ada': true,
          'kode': a['kode'],
          'jenis': a['jenis'],
          'status': a['status'],
          'tenggat': a['tenggat'],
          'dibuat_pada': a['dibuat_pada'],
          'tindak': [
            for (final x in a['tindak'] as List) {'status': x['status'], 'catatan': x['catatan'], 'waktu': x['waktu']},
          ],
        };
      case 'catat_aduan':
        _wajib('aduan.catat');
        if (!['sms', 'lisan'].contains(p['p_kanal'])) throw const GalatApi('input_tidak_valid:kanal');
        final hasil = _buatAduan('${p['p_kanal']}', p, null);
        _audit('catat_aduan', 'aduan', null, 'aduan.catat');
        return hasil;
      case 'daftar_aduan':
        final semua = _izin.contains('aduan.kelola');
        if (!semua) _wajib('aduan.baca_bayar');
        final hari = _jam().toIso8601String().substring(0, 10);
        return [
          for (final a in aduan.where((a) => (semua || a['jenis'] == 'bayar') && (p!['p_status'] == null || a['status'] == p['p_status'])))
            {...a, 'lewat_tenggat': a['status'] != 'selesai' && '${a['tenggat']}'.compareTo(hari) < 0},
        ];
      case 'tindak_aduan':
        _wajib('aduan.kelola');
        _alasan(p['p_catatan']);
        final a = aduan.where((a) => a['id'] == p!['p_id']).firstOrNull ?? (throw const GalatApi('input_tidak_valid:aduan'));
        if (!['baru', 'ditindaklanjuti', 'selesai'].contains(p['p_status'])) throw const GalatApi('input_tidak_valid:status');
        a['status'] = p['p_status'];
        if (p['p_penanggung_jawab'] != null) {
          a['penanggung_jawab_id'] = p['p_penanggung_jawab'];
          a['penanggung_jawab'] = pengguna.firstWhere((u) => u['id'] == p!['p_penanggung_jawab'])['nama'];
        } else {
          a['penanggung_jawab'] ??= _saya!['nama'];
        }
        (a['tindak'] as List).add({'status': p['p_status'], 'catatan': p['p_catatan'], 'oleh': _saya!['nama'], 'waktu': _jam().toIso8601String()});
        _audit('tindak_aduan', 'aduan', '${p['p_catatan']}', 'aduan.kelola');
        return null;
      case 'tandai_aduan_berulang':
        _wajib('aduan.kelola');
        aduan.firstWhere((a) => a['id'] == p!['p_id'])['berulang'] = p['p_berulang'];
        _audit('tandai_aduan_berulang', 'aduan', null, 'aduan.kelola');
        return null;
      case 'daftar_penanggung_jawab_aduan':
        _wajib('aduan.kelola');
        return [
          for (final u in pengguna.where((u) => (u['peran'] as List).any((x) => x == 'admin' || x == 'pendamping'))) {'id': u['id'], 'nama': u['nama']},
        ];
      case 'daftar_parameter':
        _wajib('parameter.baca');
        return [
          for (final m in metaParameter)
            {
              'kunci': m.kunci,
              'nilai': parameter[m.kunci],
              'tipe': m.tanggal ? 'tanggal' : (m.versi ? 'versi' : (m.alamat ? 'alamat' : 'bulat')),
              'min_nilai': m.min,
              'maks_nilai': m.maks,
              'keterangan': m.keterangan,
              'butuh_keputusan_board': m.butuhKeputusanBoard,
              'no_keputusan': noKeputusan[m.kunci],
              'diubah_pada': null,
            },
        ];
      case 'ubah_parameter':
        _wajib('parameter.ubah');
        final m = metaParameter.where((x) => x.kunci == p!['p_kunci']).firstOrNull;
        if (m == null) throw const GalatApi('input_tidak_valid:kunci');
        final v = '${p['p_nilai'] ?? ''}'.trim();
        final n = int.tryParse(v);
        final alamat = m.alamat ? Parameter.alamatSah(v) : null;
        final sah = m.alamat
            ? alamat != null
            : m.tanggal
            ? RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) && DateTime.tryParse(v)?.toIso8601String().startsWith(v) == true
            : m.versi
            ? RegExp(r'^\d{1,4}\.\d{1,4}\.\d{1,4}$').hasMatch(v)
            : n != null && (m.min == null || n >= m.min!) && (m.maks == null || n <= m.maks!);
        if (!sah) throw const GalatApi('input_tidak_valid:nilai');
        if ('${p['p_alasan'] ?? ''}'.trim().length < 3) throw const GalatApi('alasan_wajib');
        if (m.butuhKeputusanBoard && '${p['p_no_keputusan'] ?? ''}'.trim().isEmpty) throw const GalatApi('no_keputusan_wajib');
        parameter[m.kunci] = m.alamat ? alamat! : (m.tanggal || m.versi ? v : '$n');
        if (m.butuhKeputusanBoard) noKeputusan[m.kunci] = '${p['p_no_keputusan']}'.trim();
        _audit('ubah_parameter', 'parameter', '${p['p_alasan']}', 'parameter.ubah');
        return null;
      case 'catat_ekspor':
        // Sama dengan inti.izin_ekspor di server: daftar -> (izin yang boleh, bidang audit).
        const peta = {
          'petani': (['petani.baca_semua'], 'petani'),
          'transaksi': (['transaksi.baca_semua'], 'transaksi'),
          'stok': (['stok.baca'], 'mutasi_stok'),
          'mutasi_stok': (['stok.baca'], 'mutasi_stok'),
          'opname': (['stok.baca'], 'opname'),
          'tagihan': (['bayar.kelola'], 'pembayaran'),
          'pembayaran': (['bayar.kelola'], 'pembayaran'),
          'hasil_impor_mutasi': (['bayar.kelola'], 'pembayaran'),
          'fee': (['fee.kelola'], 'fee'),
          'rinci_fee': (['fee.kelola'], 'fee'),
          'harga': (['harga.baca'], 'harga_acuan'),
          'aduan': (['aduan.kelola', 'aduan.baca_bayar'], 'aduan'),
          'audit': (['audit.baca'], 'audit'),
          'pengguna': (['pengguna.kelola'], 'pengguna'),
          'monitor_sinkron': (['perangkat.kelola'], 'perangkat'),
          'kiriman_ditolak': (['perangkat.kelola'], 'perangkat'),
          'perangkat_cadangan': (['perangkat.kelola'], 'perangkat'),
          'grading': (['dasbor.baca'], 'transaksi'),
          'batch': (['batch.baca'], 'batch'),
          'rinci_batch': (['batch.baca'], 'batch'),
          'data_bulanan': (['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
          'uji_telusur': (['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
          'dasbor_mov': (['dasbor.baca'], 'data_bulanan'),
          'uji_pulih': (['cadangan.baca', 'cadangan.kelola'], 'cadangan'),
        };
        final e = peta[p['p_daftar']];
        if (e == null) throw const GalatApi('input_tidak_valid:daftar');
        final iz = e.$1.firstWhere(_izin.contains, orElse: () => e.$1.first);
        _wajib(iz);
        _audit('ekspor_csv', e.$2, null, iz);
        audit.first
          ..['objek_id'] = p['p_daftar']
          ..['sesudah'] = {'baris': p['p_baris']};
        return null;
      case 'ringkasan_nota':
        _wajib('dasbor.baca');
        Map<String, dynamic> per(String sb) {
          final x = transaksi.where((t) => (t['sumber'] ?? 'aplikasi') == sb).toList();
          return {
            'sumber': sb,
            'transaksi': x.length,
            'berat_gram': x.fold<int>(0, (a, t) => a + (t['berat_gram'] as int)),
            'nilai': x.fold<int>(0, (a, t) => a + (t['total'] as int)),
          };
        }
        return {
          'akhir_nota_kertas': '2027-11-17',
          'per_sumber': [per('aplikasi'), if (transaksi.any((t) => t['sumber'] == 'kertas')) per('kertas')],
          'pengecualian': 0,
          'dicocokkan': cocokNota.length,
          'cocok': cocokNota.where((c) => c).length,
          'persen_cocok': cocokNota.isEmpty ? null : 100 * cocokNota.where((c) => c).length / cocokNota.length,
          'belum_dicocokkan': 0,
          'tidak_cocok': const [],
        };
      case 'foto_nota':
        _wajib('transaksi.baca_semua');
        return fotoNota[p['p_transaksi']];
      case 'ringkasan_slip':
        _wajib('dasbor.baca');
        // Demo: slip dikirim dari HP pengumpul, jadi di web demo belum ada yang tercatat.
        return {
          'transaksi': transaksi.length,
          'terkirim': 0,
          'persen': transaksi.isEmpty ? null : 0,
          'koreksi': 0,
          'koreksi_terkirim': 0,
          'ringkasan_petani': 0,
          'ringkasan_terkirim': 0,
          'per_pengumpul': const [],
        };
      case 'daftar_tagihan':
        _wajib('bayar.kelola');
        return [
          for (final t in transaksi.where((t) => _sisa(t) > 0 && _dijadwalkan(t['id'] as String) == 0))
            {
              'transaksi_id': t['id'],
              'kode_struk': t['kode_struk'],
              'waktu': t['waktu'],
              'wilayah_id': t['wilayah_id'],
              'petani_id': _petaniDari(t)?['id'],
              'petani': t['petani'],
              'pengumpul_id': t['pengumpul_id'],
              'pengumpul': t['pengumpul'],
              'total': t['total'],
              'terbayar': _terbayar(t['id'] as String),
              'sisa': _sisa(t),
              'umur_hari': _jam().difference(DateTime.parse('${t['waktu']}')).inDays,
              'rekening_ada': _petaniDari(t)?['rekening'] != null,
              'dikoreksi': t['dikoreksi'],
            },
        ];
      case 'jadwalkan_bayar':
        _wajib('bayar.kelola');
        final cara = '${p['p_cara']}';
        if (cara != 'transfer' && cara != 'tunai') throw const GalatApi('input_tidak_valid:cara');
        final ids = [for (final x in p['p_transaksi'] as List) '$x'];
        if (ids.isEmpty || ids.any((id) => _sisa(_trx(id)) <= 0 || _dijadwalkan(id) > 0)) throw const GalatApi('input_tidak_valid:tagihan');
        final kelompok = <String, List<String>>{};
        for (final id in ids) {
          final t = _trx(id);
          kelompok.putIfAbsent('${t['petani']}|${cara == 'tunai' ? t['pengumpul_id'] : ''}', () => []).add(id);
        }
        if (cara == 'transfer' && kelompok.values.any((g) => _petaniDari(_trx(g.first))?['rekening'] == null)) throw const GalatApi('rekening_kosong');
        return [for (final g in kelompok.values) _jadwal(g, cara, p['p_tanggal'] as String?, p['p_catatan'] as String?)];
      case 'daftar_bayar':
        _wajib('bayar.kelola');
        return [
          for (final b in bayar.reversed.where((b) => p!['p_status'] == null || b['status'] == p['p_status']))
            {
              ...b,
              'struk': [for (final x in b['transaksi'] as List) _trx(x)['kode_struk']],
            },
        ];
      case 'ekspor_daftar_bayar':
        _wajib('bayar.kelola');
        if (!_izin.contains('petani.baca_rekening')) throw const GalatApi('izin_ditolak:petani.baca_rekening');
        _audit('ekspor_daftar_bayar', 'pembayaran', null, 'bayar.kelola');
        return [
          for (final b in bayar.where((b) => b['status'] == 'dijadwalkan' && b['cara'] == 'transfer'))
            {
              'kode': b['kode'],
              'petani': b['petani'],
              'bank': b['rekening']['bank'],
              'nomor_rekening': b['rekening']['nomor'],
              'atas_nama': b['rekening']['atas_nama'],
              'jumlah': b['jumlah'],
              'tanggal_jadwal': b['tanggal_jadwal'],
            },
        ];
      case 'tandai_dibayar':
        _wajib('bayar.kelola');
        _alasan(p['p_alasan']);
        final b = bayar.where((b) => b['id'] == p!['p_bayar'] && b['status'] == 'dijadwalkan').firstOrNull;
        if (b == null) throw const GalatApi('input_tidak_valid:bayar');
        if (b['cara'] != 'transfer') throw const GalatApi('input_tidak_valid:cara');
        if ('${p['p_rujukan'] ?? ''}'.trim().length < 3) throw const GalatApi('input_tidak_valid:rujukan');
        b.addAll({'status': 'dibayar', 'dibayar_pada': _jam().toIso8601String(), 'sumber_lunas': 'manual', 'rujukan': '${p['p_rujukan']}'.trim()});
        _audit('tandai_dibayar', 'pembayaran', '${p['p_alasan']}', 'bayar.kelola');
        return null;
      case 'batalkan_bayar':
        _wajib('bayar.kelola');
        _alasan(p['p_alasan']);
        final b = bayar.where((b) => b['id'] == p!['p_bayar'] && b['status'] == 'dijadwalkan').firstOrNull;
        if (b == null) throw const GalatApi('input_tidak_valid:bayar');
        b['status'] = 'batal';
        _audit('batalkan_bayar', 'pembayaran', '${p['p_alasan']}', 'bayar.kelola');
        return null;
      case 'impor_mutasi_bank':
        _wajib('bayar.kelola');
        final keluar = <Map<String, dynamic>>[];
        var i = 0;
        for (final r in p['p_baris'] as List) {
          i++;
          final kunci = '${r['tanggal']}|${r['jumlah']}|${r['keterangan']}|${r['rujukan']}';
          if (_mutasiBank.contains(kunci)) {
            keluar.add({'baris': i, ...r, 'hasil': 'sudah_diimpor'});
            continue;
          }
          _mutasiBank.add(kunci);
          final kode = RegExp(r'NR[A-Z2-9]{6}').firstMatch('${r['keterangan']}'.toUpperCase())?[0];
          final b = bayar.where((b) => b['kode'] == kode).firstOrNull;
          final jml = ((r['jumlah'] as num).abs()).toInt();
          final hasil = b == null
              ? 'kode_tidak_ditemukan'
              : b['status'] == 'dibayar'
              ? 'sudah_dibayar'
              : b['status'] == 'batal'
              ? 'bayar_dibatalkan'
              : b['cara'] != 'transfer'
              ? 'bukan_transfer'
              : b['jumlah'] != jml
              ? 'jumlah_beda'
              : 'cocok';
          if (hasil == 'cocok') b!.addAll({'status': 'dibayar', 'dibayar_pada': '${r['tanggal']}T12:00:00', 'sumber_lunas': 'impor', 'rujukan': r['rujukan']});
          keluar.add({'baris': i, ...r, 'kode': kode, 'hasil': hasil, 'jumlah_bayar': b?['jumlah'], 'petani': b?['petani']});
        }
        _audit('impor_mutasi_bank', 'pembayaran', null, 'bayar.kelola');
        return keluar;
      // ---------------------------------------------------------------- fee (P2)
      case 'daftar_fee':
        _wajib('fee.kelola');
        final per = <String, Map<String, dynamic>>{};
        for (final t in transaksi) {
          final f = per.putIfAbsent(
            '${t['pengumpul_id']}',
            () => {
              'pengumpul_id': t['pengumpul_id'],
              'pengumpul': t['pengumpul'],
              'wilayah_id': t['wilayah_id'],
              'siap': 0,
              'n_siap': 0,
              'ditahan': 0,
              'n_ditahan': 0,
              'menyusul': 0,
              'n_menyusul': 0,
              'dibayar': 0,
              'terakhir_dibayar': null,
            },
          );
          final st = _statusFee(t);
          final nilai = _fee(t);
          f[st] = (f[st] as int) + nilai;
          if (st != 'dibayar') f['n_$st'] = (f['n_$st'] as int) + 1;
        }
        for (final b in feeBayar) {
          per['${b['pengumpul_id']}']?['terakhir_dibayar'] = b['dibayar_pada'];
        }
        return per.values.toList();
      case 'rinci_fee':
        _wajib('fee.kelola');
        return [
          for (final t in transaksi.where((t) => t['pengumpul_id'] == p!['p_pengumpul']))
            {
              'transaksi_id': t['id'],
              'kode_struk': t['kode_struk'],
              'waktu': t['waktu'],
              'total': t['total'],
              'fee': _fee(t),
              'status': _statusFee(t),
              'penerimaan_id': t['penerimaan_id'],
              'selisih_persen': t['selisih_persen'],
              'diperiksa': t['diperiksa'] == true,
            },
        ];
      case 'bayar_fee':
        _wajib('fee.kelola');
        _alasan(p['p_alasan']);
        final siap = transaksi.where((t) => t['pengumpul_id'] == p!['p_pengumpul'] && _statusFee(t) == 'siap').toList();
        final jumlah = siap.fold<int>(0, (a, t) => a + _fee(t));
        if (jumlah <= 0) throw const GalatApi('input_tidak_valid:fee_kosong');
        for (final t in siap) {
          _feeDibayar[t['id'] as String] = _fee(t);
        }
        feeBayar.add({'pengumpul_id': p['p_pengumpul'], 'jumlah': jumlah, 'rujukan': p['p_rujukan'], 'dibayar_pada': _jam().toIso8601String()});
        _audit('bayar_fee', 'fee', '${p['p_alasan']}', 'fee.kelola');
        return {'jumlah': jumlah, 'transaksi': siap.length};
      case 'lepas_tahan_fee':
        _wajib('fee.kelola');
        _alasan(p['p_alasan']);
        final t = transaksi.where((t) => t['penerimaan_id'] == p!['p_penerimaan'] && t['perlu_periksa'] == true).toList();
        if (t.isEmpty) throw const GalatApi('input_tidak_valid:penerimaan');
        for (final x in t) {
          x['diperiksa'] = true;
        }
        _audit('lepas_tahan_fee', 'fee', '${p['p_alasan']}', 'fee.kelola');
        return null;
      case 'daftar_pengajuan_petani':
        _wajib('petani.setujui_ubah_sensitif');
        return pengajuan.where((x) => x['status'] == 'menunggu').toList();
      case 'putuskan_pengajuan_petani':
        _wajib('petani.setujui_ubah_sensitif');
        _alasan(p['p_alasan']);
        final x = pengajuan.firstWhere((x) => x['id'] == p!['p_id']);
        if (x['pengaju_id'] == _uid) throw const GalatApi('tidak_boleh_diri_sendiri');
        x['status'] = p['p_setuju'] == true ? 'disetujui' : 'ditolak';
        _audit('putuskan_pengajuan_petani', 'petani', '${p['p_alasan']}', 'petani.setujui_ubah_sensitif');
        return null;
      case 'daftar_petani':
        _wajib('petani.baca_semua');
        final cari = '${p['p_cari'] ?? ''}'.toLowerCase();
        return petani
            .where((x) => p!['p_hanya_ganda'] != true || (x['kemungkinan_ganda'] == true && x['digabung_ke'] == null))
            .where((x) => cari.isEmpty || '${x['nama']} ${x['kode']} ${x['desa']}'.toLowerCase().contains(cari))
            .map((x) => {...x, 'no_hp': _samarHp(x['no_hp'] as String?)}..remove('rekening'))
            .toList();
      case 'status_petani':
        _wajib('petani.baca_semua');
        final x = petani.where((x) => x['id'] == p!['p_petani']).firstOrNull ?? (throw const GalatApi('input_tidak_valid:petani'));
        final gp = x['digabung_pada'] as String?;
        return {
          'status': x['status'],
          'digabung_ke': x['digabung_ke'],
          'digabung_ke_kode': petani.where((y) => y['id'] == x['digabung_ke']).firstOrNull?['kode'],
          'digabung_pada': gp,
          'bisa_pulih_sampai': gp == null ? null : DateTime.parse(gp).add(const Duration(days: 30)).toIso8601String(),
          'ditarik_pada': x['ditarik_pada'],
        };
      case 'cari_petani_persetujuan':
        _wajib('petani.tarik_persetujuan');
        final k = '${p['p_kode'] ?? ''}'.trim().toUpperCase();
        return [
          for (final x in petani.where((x) => x['kode'] == k && (_saya!['wilayah_id'] == null || _saya!['wilayah_id'] == x['wilayah_id'])))
            {
              for (final f in ['id', 'kode', 'nama', 'desa', 'status', 'persetujuan_cara', 'ditarik_pada']) f: x[f],
              'persetujuan_pada': x['dibuat_pada'],
            },
        ];
      case 'tarik_persetujuan_petani':
        _wajib('petani.tarik_persetujuan');
        _alasan(p['p_alasan']);
        final x =
            petani.where((x) => x['id'] == p!['p_petani'] && (_saya!['wilayah_id'] == null || _saya!['wilayah_id'] == x['wilayah_id'])).firstOrNull ??
            (throw const GalatApi('input_tidak_valid:petani'));
        if (x['ditarik_pada'] != null) throw const GalatApi('persetujuan_sudah_ditarik');
        x
          ..['ditarik_pada'] = _jam().toIso8601String()
          ..['no_hp'] = null
          ..['rekening'] = null
          ..['status'] = 'arsip'
          ..['kemungkinan_ganda'] = false;
        _audit('tarik_persetujuan', 'petani', '${p['p_alasan']}', 'petani.tarik_persetujuan');
        return null;
      case 'arsipkan_petani' || 'buka_arsip_petani':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        final buka = f == 'buka_arsip_petani';
        final x = petani.where((x) => x['id'] == p!['p_petani'] && x['status'] == (buka ? 'arsip' : 'aktif')).firstOrNull;
        if (x == null) throw const GalatApi('input_tidak_valid:petani');
        if (buka && x['ditarik_pada'] != null) throw const GalatApi('persetujuan_ditarik');
        if (buka && x['digabung_ke'] != null) throw const GalatApi('pakai_pulihkan_gabung');
        x
          ..['status'] = buka ? 'aktif' : 'arsip'
          ..['kemungkinan_ganda'] = false;
        _audit(f, 'petani', '${p['p_alasan']}', 'petani.kelola');
        return null;
      case 'pulihkan_gabung_petani':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        final x = petani.where((x) => x['id'] == p!['p_duplikat'] && x['digabung_ke'] != null).firstOrNull;
        if (x == null) throw const GalatApi('input_tidak_valid:petani');
        if (_jam().difference(DateTime.parse('${x['digabung_pada']}')).inDays >= 30) throw const GalatApi('lewat_30_hari');
        x
          ..['status'] = 'aktif'
          ..['digabung_ke'] = null
          ..['digabung_pada'] = null;
        _audit('pulihkan_gabung_petani', 'petani', '${p['p_alasan']}', 'petani.kelola');
        return null;
      case 'pratinjau_retensi':
        _wajib('petani.kelola');
        return {'bulan': 24, 'jumlah': _lewatRetensi().length, 'sudah_disamarkan': petani.where((x) => x['disamarkan_pada'] != null).length};
      case 'jalankan_retensi':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        final l = _lewatRetensi();
        for (final x in l) {
          x
            ..['no_hp'] = null
            ..['rekening'] = null
            ..['disamarkan_pada'] = _jam().toIso8601String();
        }
        _audit('retensi_kontak', 'petani', '${p['p_alasan']}', 'petani.kelola');
        return l.length;
      case 'daftar_perangkat_cadangan':
        _wajib('perangkat.kelola');
        final aktif = pengguna.where((u) => u['perangkat_id'] != null).length;
        return {
          'perangkat_aktif': aktif,
          'target': (aktif * 0.1).ceil(),
          'siap': cadangan.where((x) => x['status'] == 'siap').length,
          'daftar': [...cadangan]..sort((a, b) => '${a['label']}'.compareTo('${b['label']}')),
        };
      case 'simpan_perangkat_cadangan':
        _wajib('perangkat.kelola');
        _alasan(p['p_alasan']);
        final label = '${p['p_label'] ?? ''}'.trim();
        if (!RegExp(r'^[A-Za-z0-9 ./-]{2,30}$').hasMatch(label)) throw const GalatApi('input_tidak_valid:label');
        if (!['siap', 'dipakai', 'rusak', 'hilang'].contains(p['p_status'])) throw const GalatApi('input_tidak_valid:status');
        if (cadangan.any((x) => x['label'] == label && x['id'] != p!['p_id'])) throw const GalatApi('input_tidak_valid:label_ganda');
        final x = p['p_id'] == null ? <String, dynamic>{'id': _id()} : cadangan.firstWhere((x) => x['id'] == p!['p_id']);
        if (p['p_id'] == null) cadangan.add(x);
        String? kosong(Object? v) => '${v ?? ''}'.trim().isEmpty ? null : '$v'.trim();
        x.addAll({
          'label': label,
          'model': kosong(p['p_model']),
          'wilayah_id': p['p_wilayah'],
          'status': p['p_status'],
          'catatan': kosong(p['p_catatan']),
          'diubah_oleh': _saya!['nama'],
          'diubah_pada': _jam().toIso8601String(),
        });
        _audit('simpan_perangkat_cadangan', 'perangkat', '${p['p_alasan']}', 'perangkat.kelola');
        return x['id'];
      case 'data_bulanan':
        _wajibSalahSatu(['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
        final pr = _periodeSah(p['p_periode']);
        final u = _saya!;
        return {
          ..._ringkasBulanan(pr),
          'survei': [
            for (final w in wilayah)
              {
                'wilayah_id': w['id'],
                'kecamatan': w['kecamatan'],
                'gudang': w['gudang'],
                ...?survei['$pr:${w['id']}'],
                'boleh_isi': _izin.contains('survei.isi') && (u['wilayah_id'] == null || u['wilayah_id'] == w['id']),
              },
          ],
          'telusur': [
            for (final x in telusur[pr] ?? const <Map<String, dynamic>>[]) {...x},
          ],
          'batch_dikirim': batch.where((b) => b['status'] == 'dikirim' && '${b['tanggal_kirim']}'.substring(0, 7) == pr.substring(0, 7)).length,
          'dasar': {
            for (final e in dasar.entries) e.key: {...e.value, 'diubah_pada': e.value['diubah_pada'] ?? '2027-02-01T00:00:00Z'},
          },
          'indikator_tanpa_data': [
            for (final x in _indikatorTetap(pr))
              if (x['status'] == 'tanpa_data') x['nama'],
          ],
          'boleh': {'isi': _izin.contains('data_bulanan.isi'), 'kunci': _izin.contains('data_bulanan.kunci'), 'survei': _izin.contains('survei.isi')},
        };
      case 'dasbor_mov':
        _wajib('dasbor.baca');
        final b0 = DateTime.parse(_bulanIni);
        final pr = _periodeSah(p['p_periode'] ?? DateTime(b0.year, b0.month - 1).toIso8601String().substring(0, 10));
        final d0 = DateTime.parse(pr);
        return {
          'periode': pr,
          'berjalan': pr == _bulanIni,
          'terkunci': bulanan[pr]?['terkunci'] == true,
          'dikunci_pada': bulanan[pr]?['dikunci_pada'],
          'indikator': _indikatorTetap(pr),
          'tren': [
            for (var k = 5; k >= 0; k--)
              () {
                final g = DateTime(d0.year, d0.month - k).toIso8601String().substring(0, 10);
                return {
                  'periode': g,
                  'terkunci': bulanan[g]?['terkunci'] == true,
                  'nilai': {for (final x in _indikatorTetap(g)) x['kunci']: x['nilai']},
                };
              }(),
          ],
        };
      case 'daftar_data_bulanan':
        _wajibSalahSatu(['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
        final b = DateTime.parse(_bulanIni);
        return [for (var i = 0; i < 12; i++) _ringkasBulanan('${DateTime(b.year, b.month - i).toIso8601String().substring(0, 7)}-01')];
      case 'simpan_data_bulanan':
        _wajib('data_bulanan.isi');
        final pr = _periodeSah(p['p_periode']);
        _belumKunci(pr);
        final biaya = Map<String, dynamic>.from(p['p_biaya'] as Map);
        if (biaya.keys.any((k) => !['cloud', 'kuota', 'sms', 'administrasi', 'perangkat', 'lainnya'].contains(k)) ||
            biaya.values.any((v) => v is! int || v < 0)) {
          throw const GalatApi('input_tidak_valid:biaya');
        }
        bulanan[pr] = {
          ...?bulanan[pr],
          'biaya': {
            for (final e in biaya.entries)
              if ((e.value as int) > 0) e.key: e.value,
          },
          'transaksi_luar_sistem': p['p_transaksi_luar_sistem'],
          'catatan': '${p['p_catatan'] ?? ''}'.trim().isEmpty ? null : '${p['p_catatan']}'.trim(),
        };
        _audit('simpan_data_bulanan', 'data_bulanan', null, 'data_bulanan.isi');
        return null;
      case 'simpan_survei':
        _wajib('survei.isi');
        final pr = _periodeSah(p['p_periode']);
        final w = p['p_wilayah'];
        final u = _saya!;
        if (!wilayah.any((x) => x['id'] == w) || (u['wilayah_id'] != null && u['wilayah_id'] != w)) throw const GalatApi('input_tidak_valid:wilayah');
        final sp = p['p_sampel'] as int?, ph = p['p_paham'] as int?;
        if (sp == null || sp < 1 || ph == null || ph < 0 || ph > sp) throw const GalatApi('input_tidak_valid:sampel');
        final pl = '${p['p_pelaksana'] ?? ''}'.trim();
        if (pl.length < 3 || pl.length > 120) throw const GalatApi('input_tidak_valid:pelaksana');
        _belumKunci(pr);
        survei['$pr:$w'] = {'periode': pr, 'sampel': sp, 'paham': ph, 'pelaksana': pl};
        _audit('simpan_survei', 'data_bulanan', null, 'survei.isi');
        return null;
      case 'ambil_sampel_telusur':
        _wajib('data_bulanan.isi');
        final pr = _periodeSah(p['p_periode']);
        _belumKunci(pr);
        if ((telusur[pr] ?? const []).isNotEmpty) throw const GalatApi('sampel_sudah_ada');
        final calon = batch.where((b) => b['status'] == 'dikirim' && '${b['tanggal_kirim']}'.substring(0, 7) == pr.substring(0, 7)).toList()..shuffle();
        if (calon.isEmpty) throw const GalatApi('tidak_ada_batch');
        telusur[pr] = [
          for (final b in calon.take(30))
            {
              'batch_id': b['id'],
              'kode': b['kode'],
              'gudang': b['gudang'],
              'komoditas': b['komoditas'],
              'kelas': b['kelas'],
              'tanggal_kirim': b['tanggal_kirim'],
              'jumlah_transaksi': b['jumlah_transaksi'],
              'terlacak_sistem': (b['jumlah_transaksi'] as int) > 0,
              'tertelusur': null,
              'catatan': null,
              'dicek_oleh': null,
              'dicek_pada': null,
            },
        ];
        _audit('ambil_sampel_telusur', 'data_bulanan', null, 'data_bulanan.isi');
        return telusur[pr]!.length;
      case 'kunci_data_bulanan':
        _wajib('data_bulanan.kunci');
        final pr = _periodeSah(p['p_periode']);
        final al = '${p['p_alasan'] ?? ''}'.trim();
        if (al.length < 5) throw const GalatApi('alasan_wajib');
        if (pr == _bulanIni) throw const GalatApi('periode_belum_selesai');
        _belumKunci(pr);
        bulanan[pr] = {...?bulanan[pr], 'terkunci': true, 'dikunci_pada': _jam().toIso8601String(), 'indikator': _indikatorMov(pr)};
        _audit('kunci_data_bulanan', 'data_bulanan', al, 'data_bulanan.kunci');
        return null;
      case 'koreksi_data_bulanan':
        _wajib('data_bulanan.kunci');
        final pr = _periodeSah(p['p_periode']);
        final al = '${p['p_alasan'] ?? ''}'.trim();
        if (al.length < 5) throw const GalatApi('alasan_wajib');
        if (bulanan[pr]?['terkunci'] != true) throw const GalatApi('periode_belum_terkunci');
        bulanan[pr] = {
          ...bulanan[pr]!,
          'biaya': {
            for (final e in Map<String, dynamic>.from(p['p_biaya'] as Map).entries)
              if ((e.value as int) > 0) e.key: e.value,
          },
          'transaksi_luar_sistem': p['p_transaksi_luar_sistem'],
        };
        bulanan[pr]!['indikator'] = _indikatorMov(pr);
        _audit('koreksi_data_bulanan', 'data_bulanan', al, 'data_bulanan.kunci');
        return null;
      case 'simpan_mov_dasar':
        _wajib('data_bulanan.kunci');
        final k = '${p['p_kunci']}';
        final al = '${p['p_alasan'] ?? ''}'.trim();
        if (al.length < 5) throw const GalatApi('alasan_wajib');
        if (!dasar.containsKey(k)) throw const GalatApi('input_tidak_valid:kunci');
        final n = p['p_nilai'] as num?;
        if (n == null || n < 0 || (k != 'biaya_per_transaksi_rp' && k != 'hari_bayar' && n > 100)) throw const GalatApi('input_tidak_valid:nilai');
        final sb = '${p['p_sumber'] ?? ''}'.trim();
        if (sb.length < 3) throw const GalatApi('input_tidak_valid:sumber');
        dasar[k] = {'nilai': n, 'sumber': sb, 'diubah_pada': _jam().toIso8601String()};
        _audit('simpan_mov_dasar', 'data_bulanan', al, 'data_bulanan.kunci');
        return null;
      case 'daftar_batch':
        _wajib('batch.baca');
        final st = p['p_status'];
        if (st != null && !['draf', 'dikirim', 'batal'].contains(st)) throw const GalatApi('input_tidak_valid:status');
        return [
          for (final b in batch.where((b) => st == null || b['status'] == st)) {...b}..remove('transaksi'),
        ];
      case 'ringkasan_penolakan':
        _wajib('batch.baca');
        final kirim = batch.where((b) => b['status'] == 'dikirim').toList();
        final nilai = kirim.where((b) => b['penolakan_persen'] != null).toList();
        num jml(String k, [List<Map<String, dynamic>>? l]) => (l ?? nilai).fold<num>(0, (s, b) => s + (b[k] as num? ?? 0));
        final pareto = <String, num>{};
        for (final b in nilai) {
          for (final e in (b['alasan_mutu'] as Map).entries) {
            pareto['${e.key}'] = (pareto['${e.key}'] ?? 0) + (e.value as num);
          }
        }
        final kg = jml('berat_kirim_gram');
        return {
          'batch_dikirim': kirim.length,
          'batch_dinilai': nilai.length,
          'kirim_gram': kg,
          'turun_kelas_gram': jml('turun_kelas_gram'),
          'ditolak_gram': jml('ditolak_gram'),
          'persen': kg == 0 ? null : ((jml('turun_kelas_gram') + jml('ditolak_gram')) * 1000 / kg).round() / 10,
          'pareto': [
            for (final e in pareto.entries.toList()..sort((a, b) => b.value.compareTo(a.value))) {'kategori': e.key, 'gram': e.value},
          ],
        };
      case 'rinci_batch':
        _wajib('batch.baca');
        final b = batch.where((b) => b['id'] == p!['p_batch']).firstOrNull ?? (throw const GalatApi('input_tidak_valid:batch'));
        return b['transaksi'];
      case 'ringkasan_grading':
        _wajib('dasbor.baca');
        final per = <String, List<bool>>{};
        for (final (pg, c) in cekGrading) {
          (per[pg] ??= []).add(c);
        }
        double persen(List<bool> l) => (1000 * l.where((c) => c).length / l.length).round() / 10;
        return {
          'dicek': cekGrading.length,
          'cocok': cekGrading.where((x) => x.$2).length,
          'persen': cekGrading.isEmpty ? null : persen([for (final x in cekGrading) x.$2]),
          'per_pengumpul': [
            for (final e in per.entries)
              {
                'pengumpul': e.key,
                'dicek': e.value.length,
                'cocok': e.value.where((c) => c).length,
                'persen': persen(e.value),
                'perlu_pelatihan': persen(e.value) < 90,
              },
          ],
        };
      case 'impor_petani':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        var masuk = 0, ganda = 0;
        final gagal = <Map<String, dynamic>>[];
        for (final (i, b) in (p['p_baris'] as List).cast<Map>().indexed) {
          if ('${b['nama']}'.trim().length < 2 || '${b['desa']}'.trim().isEmpty) {
            gagal.add({'baris': i + 1, 'galat': 'nama/desa kosong'});
            continue;
          }
          final dup = petani.any(
            (x) => '${x['nama']}'.toLowerCase() == '${b['nama']}'.toLowerCase().trim() && '${x['desa']}'.toLowerCase() == '${b['desa']}'.toLowerCase().trim(),
          );
          if (dup) ganda++;
          masuk++;
          petani.add({
            'id': _id(),
            'kode': 'P${p['p_wilayah_id']}-${(petani.length + 1).toString().padLeft(5, '0')}',
            'nama': '${b['nama']}'.trim(),
            'desa': '${b['desa']}'.trim(),
            'wilayah_id': p['p_wilayah_id'],
            'no_hp': b['no_hp'],
            'pengumpul': pengguna.firstWhere((u) => u['id'] == p!['p_pengumpul_pj'])['nama'],
            'status': 'aktif',
            'kemungkinan_ganda': dup,
            'digabung_ke': null,
            'jumlah_transaksi': 0,
            'luas_ha': double.tryParse('${b['luas_ha']}'),
            'dibuat_pada': _jam().toIso8601String(),
            'persetujuan_cara': 'kertas',
            'rekening': null,
          });
        }
        _audit('impor_petani', 'petani', '${p['p_alasan']}', 'petani.kelola');
        return {'masuk': masuk, 'kemungkinan_ganda': ganda, 'gagal': gagal};
      case 'gabung_petani':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        petani.firstWhere((x) => x['id'] == p!['p_duplikat'])
          ..['digabung_ke'] = p['p_utama']
          ..['digabung_pada'] = _jam().toIso8601String()
          ..['status'] = 'arsip'
          ..['kemungkinan_ganda'] = false;
        _audit('gabung_petani', 'petani', '${p['p_alasan']}', 'petani.kelola');
        return null;
      case 'tandai_bukan_ganda':
        _wajib('petani.kelola');
        _alasan(p['p_alasan']);
        petani.firstWhere((x) => x['id'] == p!['p_petani'])['kemungkinan_ganda'] = false;
        return null;
      case 'baca_rekening_petani':
        _wajib('petani.baca_rekening');
        final r = petani.firstWhere((x) => x['id'] == p!['p_petani'])['rekening'] as Map?;
        _audit('baca_rekening', 'petani', null, 'petani.baca_rekening');
        return r == null ? const [] : [r];
      case 'daftar_transaksi':
        _wajib('transaksi.baca_semua');
        return transaksi;
      case 'lihat_stok':
        _wajib('stok.baca');
        return [
          {
            'wilayah_id': 1,
            'gudang': 'Gudang Hila',
            'komoditas': 'cengkeh',
            'kelas': 'A',
            'berat_gram': opname.any((o) => o['status'] == 'terkunci') ? 250000 : 0,
          },
        ];
      case 'daftar_opname':
        _wajib('stok.baca');
        return opname.where((o) => p!['p_status'] == null || o['status'] == p['p_status']).toList();
      case 'ttd_opname':
        _wajib('opname.ttd_keuangan');
        opname.firstWhere((o) => o['id'] == p!['p_id'])
          ..['status'] = 'terkunci'
          ..['ttd_keuangan'] = _saya!['nama']
          ..['ttd_keuangan_pada'] = _jam().toIso8601String();
        _audit('ttd_opname', 'opname', null, 'opname.ttd_keuangan');
        return null;
      case 'baca_audit':
        _wajib('audit.baca');
        final peran = [for (final x in _saya!['peran'] as List) '$x'];
        return audit.where((a) => auditTerlihat(peran, '${a['objek']}', '${a['aksi']}')).toList();
      case 'daftar_mutasi':
        _wajib('stok.baca');
        final dikunci = opname.any((o) => o['status'] == 'terkunci');
        return [
          if (dikunci)
            {
              'id': 'm-saldo',
              'wilayah_id': 1,
              'gudang': 'Gudang Hila',
              'jenis': 'saldo_awal',
              'komoditas': 'cengkeh',
              'kelas': 'A',
              'berat_gram': 250000,
              'keterangan': 'Saldo awal go-live',
              'dicatat_oleh': 'Pak Johan Keuangan',
              'waktu': _jam().toIso8601String(),
            },
        ];
      case 'verifikasi_audit':
        _wajib('audit.baca');
        return {'utuh': true, 'jumlah': audit.length, 'id_rusak_pertama': null};
    }
    throw GalatApi('fungsi_tidak_dikenal:$f');
  }
}
