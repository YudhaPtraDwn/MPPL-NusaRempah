import 'package:nr_core/nr_core.dart';

import 'backend.dart';

/// Backend tiruan untuk MODE DEMO (tanpa server) dan pengujian.
/// Meniru aturan server yang penting: kode sekali pakai, cek nomor HP untuk
/// kode jarak jauh, kanal web ditolak, perangkat bisa dicabut, versi minimum,
/// antrean idempoten, total diperiksa ulang, dan stok tidak boleh minus.
/// Aturan lengkap tetap di basis data (diuji di tools/dbtest).
class BackendDemo implements Backend {
  BackendDemo({DateTime Function()? jam}) : _jam = jam ?? DateTime.now {
    final h = _jam();
    String tgl(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    harga.addAll([
      {
        'id': 1,
        'komoditas': 'cengkeh',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 110000,
        'harga_b': 100000,
        'harga_c': 85000,
        'berlaku_dari': tgl(h.subtract(const Duration(days: 10))),
        'berlaku_sampai': tgl(h.add(const Duration(days: 30))),
      },
      {
        'id': 2,
        'komoditas': 'pala',
        'versi': 1,
        'wilayah_id': null,
        'harga_a': 90000,
        'harga_b': 80000,
        'harga_c': 70000,
        'berlaku_dari': tgl(h.subtract(const Duration(days: 10))),
        'berlaku_sampai': tgl(h.add(const Duration(days: 30))),
      },
    ]);
  }

  final DateTime Function() _jam;

  /// Kode demo -> akun (nama, peran dipisah koma, wilayah, nomor HP).
  /// Kode berawalan "WA" meniru kode jarak jauh: wajib nomor HP terdaftar.
  static const kodeDemo = {
    'DEMO-AGEN': ('Pak Lukas Tuasikal', 'pengumpul', 'Maluku · Leihitu Barat', '+6281200000011'),
    'DEMO-GDNG': ('Bu Rina Latuconsina', 'gudang', 'Maluku · Leihitu Barat', '+6281200000012'),
    'DEMO-GDMT': ('Pak Ferry Pattiasina', 'gudang,mutu', 'Maluku · Leihitu Barat', '+6281200000013'),
    'DEMO-MUTU': ('Pak Daniel Ratu', 'mutu', 'Sulawesi Utara · Tombatu', '+6281200000014'),
    'DEMO-UANG': ('Bu Ratna', 'keuangan', null, '+6281200000015'),
    'WAJJ-AGEN': ('Pak Lukas Tuasikal', 'pengumpul', 'Maluku · Leihitu Barat', '+6281200000011'),
  };

  final Set<String> _terpakai = {};
  final Map<String, String> _parameter = {
    'fee_basis_poin': '50',
    'ambang_selisih_timbang_persen': '3',
    'batas_berat_kg': '500',
    'ambang_selisih_jam_menit': '10',
    'hari_harga_kedaluwarsa': '3',
    'pin_maks_gagal': '5',
    'hari_peringatan_sinkron': '5',
    'versi_app_minimum': '0.1.0',
    'akhir_nota_kertas': '2027-11-17',
  };

  String? _kodeMasuk;
  String? _perangkatAktif;
  final Set<String> _perangkatDicabut = {};
  bool _akunNonaktif = false;
  DateTime? _nonaktifPada;
  bool online = true;
  int? tertundaDilaporkan;

  // "Basis data" server tiruan.
  final List<Map<String, dynamic>> harga = [];
  final Map<String, Map<String, dynamic>> petani = {};
  final Map<String, Map<String, dynamic>> transaksi = {};
  final Map<String, Map<String, dynamic>> koreksi = {};
  final Set<String> diterimaGudang = {};
  final Map<String, Map<String, dynamic>> notaKertas = {};
  final Map<String, Map<String, dynamic>> cocokNota = {};
  final Map<(String, String), int> _stok = {};
  final List<Map<String, dynamic>> _mutasi = [];
  void _catatMutasi(String jenis, String k, String c, int g, String ket, String? waktu) => _mutasi.insert(0, {
    'id': 'm${_mutasi.length + 1}',
    'jenis': jenis,
    'komoditas': k,
    'kelas': c,
    'berat_gram': g,
    'keterangan': ket,
    'dicatat_oleh': 'Ibu Maya Gudang',
    'waktu': waktu ?? DateTime.now().toUtc().toIso8601String(),
  });
  final Map<String, Map<String, dynamic>> _kiriman = {};
  int _nomorPetani = 0;
  int jumlahCetakUlang = 0;

  /// Untuk uji: tindakan admin.
  void cabutPerangkat() {
    if (_perangkatAktif != null) _perangkatDicabut.add(_perangkatAktif!);
    _perangkatAktif = null;
  }

  void nonaktifkanAkun({bool nonaktif = true}) {
    _akunNonaktif = nonaktif;
    _nonaktifPada = nonaktif ? _jam() : null;
  }

  void aturParameter(String k, String v) => _parameter[k] = v;

  void putuskanKoreksi(String id, {required bool setuju}) {
    final k = koreksi[id]!;
    k['status'] = setuju ? 'disetujui' : 'ditolak';
    if (setuju) {
      final t = transaksi[k['transaksi_id']]!;
      final n = k['nilai_baru'] as Map;
      if (k['jenis'] == 'berat') t['berat_gram'] = n['berat_gram'];
      if (k['jenis'] == 'kelas') t['kelas'] = n['kelas'];
      t['dikoreksi'] = true;
    }
  }

  void _cekOnline() {
    if (!online) throw const GalatBackend(GalatBackend.offline);
  }

  String _norm(String k) => k.toUpperCase().replaceFirst('NR1:', '').replaceAll(RegExp('[^A-Z0-9]'), '');

  String? _normHp(String? hp) {
    if (hp == null) return null;
    final d = hp.replaceAll(RegExp(r'\D'), '');
    if (d.startsWith('0')) return '+62${d.substring(1)}';
    if (d.startsWith('62')) return '+$d';
    return '+$d';
  }

  @override
  Future<HasilAktivasi> aktivasi({required String kode, required String idPerangkat, String? noHp, String? model, String? versiApp}) async {
    _cekOnline();
    final entri = kodeDemo.entries.where((e) => _norm(e.key) == _norm(kode)).firstOrNull;
    if (entri == null || _terpakai.contains(entri.key)) throw const GalatBackend('kode_tidak_valid');
    if (entri.key.startsWith('WA') && _normHp(noHp) != entri.value.$4) throw const GalatBackend('kode_tidak_valid');
    if (entri.value.$2.split(',').every((p) => Peran.dariKode(p).kanal == Kanal.web)) {
      throw const GalatBackend('kanal_tidak_sesuai');
    }
    _terpakai.add(entri.key);
    if (_perangkatAktif != null) _perangkatDicabut.add(_perangkatAktif!);
    _perangkatAktif = 'perangkat-${entri.key}-${_jam().microsecondsSinceEpoch}';
    final akun = entri.key.replaceFirst('WAJJ', 'DEMO');
    return HasilAktivasi(
      email: '${akun.toLowerCase()}@pengguna.nusarempah.invalid',
      rahasia: 'rahasia-$akun',
      penggunaId: 'pengguna-$akun',
      peran: entri.value.$2.split(','),
      perangkatId: _perangkatAktif!,
    );
  }

  @override
  Future<void> masuk({required String email, required String rahasia, required String perangkatId}) async {
    _cekOnline();
    // Seperti Supabase: HP lama/dicabut tidak bisa login (rahasianya sudah diganti).
    if (perangkatId != _perangkatAktif) throw const GalatBackend('tidak_terautentikasi');
    _kodeMasuk = rahasia.replaceFirst('rahasia-', '');
  }

  @override
  Future<String> statusPerangkat(String perangkatId) async {
    _cekOnline();
    if (_perangkatDicabut.contains(perangkatId)) return 'dicabut';
    return perangkatId == _perangkatAktif ? 'aktif' : 'tidak_dikenal';
  }

  @override
  Future<Profil> saya() async {
    _cekOnline();
    final a = kodeDemo[_kodeMasuk];
    if (a == null) throw const GalatBackend('tidak_terautentikasi');
    final peran = a.$2.split(',');
    return Profil(
      id: 'pengguna-$_kodeMasuk',
      nama: a.$1,
      peran: peran,
      izin: {for (final i in izinGabungan(peran.map(Peran.dariKode), Kanal.aplikasi)) i.kode},
      wilayah: a.$3,
      parameter: Map.of(_parameter),
    );
  }

  @override
  Future<HasilSinkron> laporSinkron({required String versiApp, required DateTime jamPerangkat, int? tertunda}) async {
    _cekOnline();
    if (_kodeMasuk == null || _akunNonaktif) throw const GalatBackend('tidak_terautentikasi');
    tertundaDilaporkan = tertunda;
    final sekarang = _jam();
    return HasilSinkron(
      waktuServer: sekarang,
      perluUpdate: versiDiBawah(versiApp, _parameter['versi_app_minimum']!),
      jamMencurigakan: sekarang.difference(jamPerangkat).inMinutes.abs() > int.parse(_parameter['ambang_selisih_jam_menit']!),
      parameter: Map.of(_parameter),
    );
  }

  Set<String> get _izin {
    final a = kodeDemo[_kodeMasuk];
    if (a == null) return const {};
    return {for (final i in izinGabungan(a.$2.split(',').map(Peran.dariKode), Kanal.aplikasi)) i.kode};
  }

  @override
  Future<List<Map<String, dynamic>>> kirimAntrean(List<Map<String, dynamic>> item) async {
    _cekOnline();
    if (_kodeMasuk == null || _perangkatAktif == null) throw const GalatBackend('tidak_terautentikasi');
    final hasil = <Map<String, dynamic>>[];
    for (final it in item) {
      final id = it['id_klien'] as String;
      final ada = _kiriman[id];
      if (ada != null) {
        hasil.add({...ada, 'ulang': true});
        continue;
      }
      final waktu = DateTime.parse(it['waktu_perangkat'] as String);
      String? galat;
      Map<String, dynamic>? data;
      try {
        if (_akunNonaktif && waktu.isAfter(_nonaktifPada!)) throw 'akun_nonaktif';
        data = _proses(it['jenis'] as String, Map<String, dynamic>.from(it['isi'] as Map), waktu);
      } on String catch (e) {
        galat = e;
      }
      final h = galat == null ? {'id_klien': id, 'hasil': 'diterima', 'data': data} : {'id_klien': id, 'hasil': 'ditolak', 'galat': galat};
      _kiriman[id] = h;
      hasil.add(h);
    }
    return hasil;
  }

  Map<String, dynamic>? _proses(String jenis, Map<String, dynamic> j, DateTime waktu) {
    final perlu = switch (jenis) {
      'petani_daftar' => 'petani.daftar',
      'petani_ubah_kontak' => 'petani.ubah_kontak',
      'petani_ajukan' => 'petani.ajukan_ubah_sensitif',
      'transaksi' || 'cetak_struk' => 'transaksi.catat',
      'koreksi_ajukan' || 'koreksi_tarik' => 'koreksi.ajukan',
      'penerimaan' || 'mutasi_keluar' => 'stok.kelola',
      'opname' => 'opname.kelola',
      'serah_tunai' => 'bayar.serah_tunai',
      'slip' => 'transaksi.catat',
      'nota_kertas' || 'cocok_nota' => 'nota_kertas.input',
      'cek_grading' => 'grading.cek',
      'penerimaan_pembeli' => 'penerimaan.catat',
      'uji_telusur' => 'telusur.uji',
      'batch_simpan' || 'batch_kirim' || 'batch_batal' => 'batch.kelola',
      _ => throw 'input_tidak_valid:jenis',
    };
    if (!_izin.contains(perlu)) throw 'izin_ditolak:$perlu';
    switch (jenis) {
      case 'nota_kertas':
        if (j['pengumpul_id'] != 'pengguna-DEMO-AGEN') throw 'input_tidak_valid:pengumpul';
        if (!petani.containsKey(j['petani_id'])) throw 'input_tidak_valid:petani';
        if ('${j['foto_base64'] ?? ''}'.isEmpty) throw 'input_tidak_valid:foto';
        final tgl = DateTime.parse(j['tanggal_nota'] as String);
        final h0 = _jam();
        final hariIni = DateTime(h0.year, h0.month, h0.day);
        if (tgl.isAfter(hariIni) || hariIni.difference(tgl).inDays > 90) throw 'input_tidak_valid:tanggal_nota';
        if (hariIni.isAfter(DateTime.parse(_parameter['akhir_nota_kertas']!)) && '${j['pengecualian'] ?? ''}'.trim().length < 3) {
          throw 'nota_kertas_ditutup';
        }
        final no = '${j['no_nota']}'.toUpperCase();
        if (transaksi.values.any((t) => t['pengumpul_id'] == j['pengumpul_id'] && '${t['no_nota'] ?? ''}'.toUpperCase() == no)) {
          throw 'nota_ganda';
        }
        final h =
            harga.where((x) => x['komoditas'] == j['komoditas'] && !DateTime.parse(x['berlaku_dari'] as String).isAfter(tgl)).lastOrNull ??
            (throw 'harga_tidak_ada_pada_tanggal');
        final perKg = (h['harga_${(j['kelas'] as String).toLowerCase()}'] as num).toInt();
        final berat = (j['berat_gram'] as num).toInt();
        transaksi[j['id'] as String] = {
          'id': j['id'],
          'kode_struk': j['kode_struk'],
          'petani_id': j['petani_id'],
          'komoditas': j['komoditas'],
          'kelas': j['kelas'],
          'alasan_mutu': const [],
          'berat_gram': berat,
          'harga_id': h['id'],
          'waktu_perangkat': DateTime(tgl.year, tgl.month, tgl.day, 12).toUtc().toIso8601String(),
          'pengumpul_id': j['pengumpul_id'],
          'dikoreksi': false,
          'sumber': 'kertas',
          'no_nota': no,
        };
        notaKertas[j['id'] as String] = {...j, 'no_nota': no, 'total': hitungTotal(beratGram: berat, hargaPerKg: perKg)};
        return {'harga_per_kg': perKg, 'total': hitungTotal(beratGram: berat, hargaPerKg: perKg)};
      case 'cek_grading':
        final kode = bersihkanKodeStruk('${j['kode_struk']}');
        final t = transaksi.values.where((t) => t['kode_struk'] == kode).firstOrNull ?? (throw 'input_tidak_valid:kode_struk');
        final alasan = (j['alasan'] as List? ?? const []);
        if ((j['kelas'] == 'A') != alasan.isEmpty) throw 'input_tidak_valid:alasan_mutu';
        if (cekGrading.any((c) => c['kode_struk'] == kode)) throw 'sudah_dicek';
        cekGrading.add({
          'id': j['id'],
          'kode_struk': kode,
          'pengumpul': 'Pak Lukas Tuasikal',
          'komoditas': t['komoditas'],
          'kelas_awal': t['kelas'],
          'kelas_cek': j['kelas'],
          'cocok': t['kelas'] == j['kelas'],
          'alasan': alasan,
          'waktu_perangkat': _jam().toUtc().toIso8601String(),
        });
        return {'kelas_awal': t['kelas'], 'cocok': t['kelas'] == j['kelas']};
      case 'uji_telusur':
        final u = ujiTelusur.where((x) => x['periode'] == j['periode'] && x['batch_id'] == j['batch_id']).firstOrNull ?? (throw 'input_tidak_valid:batch');
        if (j['tertelusur'] is! bool) throw 'input_tidak_valid:tertelusur';
        final cat = '${j['catatan'] ?? ''}'.trim();
        if (j['tertelusur'] == false && cat.length < 3) throw 'input_tidak_valid:catatan';
        if (u['terkunci'] == true) throw 'periode_terkunci';
        u
          ..['tertelusur'] = j['tertelusur']
          ..['catatan'] = cat.isEmpty ? null : cat;
        return null;
      case 'penerimaan_pembeli':
        final b = batch[j['batch_id']];
        if (b == null || b['status'] != 'dikirim') throw 'input_tidak_valid:batch';
        final kirim = (b['berat_kirim_gram'] as num).toInt();
        final (terima, turun, tolak) = (
          (j['diterima_gram'] as num?)?.toInt() ?? -1,
          (j['turun_kelas_gram'] as num? ?? 0).toInt(),
          (j['ditolak_gram'] as num? ?? 0).toInt(),
        );
        if (terima < 0 || turun < 0 || tolak < 0 || terima + turun + tolak == 0) throw 'input_tidak_valid:berat';
        if ((terima + turun + tolak - kirim).abs() > kirim * 0.10) throw 'input_tidak_valid:jumlah_berat';
        final alasan = Map<String, dynamic>.from(j['alasan'] as Map? ?? const {});
        if (alasan.keys.any((k) => !AlasanMutu.values.any((a) => a.kode == k)) || alasan.values.fold<num>(0, (a, v) => a + (v as num)) != turun + tolak) {
          throw 'input_tidak_valid:alasan_mutu';
        }
        final lama = penerimaanPembeli[j['batch_id']];
        if (lama != null && j['menggantikan'] != lama['id']) throw 'penerimaan_sudah_ada';
        if (lama == null && j['menggantikan'] != null) throw 'input_tidak_valid:menggantikan';
        if (lama != null && '${j['alasan_koreksi'] ?? ''}'.trim().length < 3) throw 'alasan_wajib';
        penerimaanPembeli['${j['batch_id']}'] = {
          ...j,
          'turun_kelas_gram': turun,
          'ditolak_gram': tolak,
          'dikoreksi': lama != null,
          'waktu_perangkat': _jam().toUtc().toIso8601String(),
        };
        return {'penolakan_persen': (turun + tolak) * 100 / kirim};
      case 'cocok_nota':
        final t = transaksi[j['transaksi_id']];
        if (t == null || t['no_nota'] == null || t['sumber'] == 'kertas') throw 'input_tidak_valid:transaksi';
        if (j['cocok'] != true && '${j['catatan'] ?? ''}'.trim().length < 3) throw 'input_tidak_valid:catatan';
        cocokNota.putIfAbsent(j['transaksi_id'] as String, () => j);
        return null;
      case 'slip':
        bool milik(String? id) => id != null && transaksi[id]?['pengumpul_id'] == 'pengguna-$_kodeMasuk';
        final ok = switch (j['jenis']) {
          'transaksi' => milik(j['transaksi_id'] as String?),
          'koreksi' => koreksi[j['koreksi_id']]?['status'] == 'disetujui' && milik(koreksi[j['koreksi_id']]?['transaksi_id'] as String?),
          'ringkasan' => petani.containsKey(j['petani_id']),
          _ => throw 'input_tidak_valid:jenis_slip',
        };
        if (!ok) throw 'input_tidak_valid:slip';
        slipTercatat.add({...j, 'petani_id': j['petani_id']});
        return null;
      case 'serah_tunai':
        final b = bayar[j['bayar_id']];
        if (b == null || b['pengumpul_id'] != 'pengguna-$_kodeMasuk') throw 'input_tidak_valid:bayar';
        if (b['status'] != 'dijadwalkan') throw 'input_tidak_valid:status_bayar';
        b['status'] = 'dibayar';
        b['dibayar_pada'] = waktu.toUtc().toIso8601String();
        return {'kode': b['kode']};
      case 'petani_daftar':
        if (j['persetujuan_pada'] == null) throw 'input_tidak_valid:persetujuan';
        final ganda = petani.values.any(
          (p) =>
              (p['nama'] as String).toLowerCase() == (j['nama'] as String).toLowerCase() &&
              (p['desa'] as String).toLowerCase() == (j['desa'] as String).toLowerCase(),
        );
        final kode = 'P1-${(++_nomorPetani).toString().padLeft(5, '0')}';
        petani[j['id'] as String] = {
          'id': j['id'],
          'kode': kode,
          'nama': j['nama'],
          'desa': j['desa'],
          'no_hp': j['no_hp'],
          'status': 'aktif',
          'lahan': j['lahan'] ?? const [],
        };
        return {'kode': kode, 'kemungkinan_ganda': ganda};
      case 'petani_ubah_kontak':
        final p = petani[j['petani_id']] ?? (throw 'input_tidak_valid:petani');
        p['desa'] = j['desa'];
        p['no_hp'] = (j['no_hp'] as String?)?.isEmpty ?? true ? null : j['no_hp'];
        return null;
      case 'petani_ajukan':
        if (!petani.containsKey(j['petani_id'])) throw 'input_tidak_valid:petani';
        return null;
      case 'transaksi':
        if (!petani.containsKey(j['petani_id'])) throw 'input_tidak_valid:petani';
        final h = harga.where((x) => x['id'] == j['harga_id']).firstOrNull ?? (throw 'input_tidak_valid:harga');
        final kelas = Kelas.dariKode(j['kelas'] as String);
        final perKg = (h['harga_${kelas.kode.toLowerCase()}'] as num).toInt();
        final berat = (j['berat_gram'] as num).toInt();
        if (berat <= 0) throw 'input_tidak_valid:berat';
        if (kelas.butuhAlasan == (j['alasan_mutu'] as List).isEmpty) throw 'input_tidak_valid:alasan_mutu';
        if (berat > int.parse(_parameter['batas_berat_kg']!) * 1000 && j['berat_besar_dikonfirmasi'] != true) {
          throw 'perlu_konfirmasi_berat';
        }
        if (j['harga_per_kg'] != perKg || j['total'] != hitungTotal(beratGram: berat, hargaPerKg: perKg)) {
          throw 'input_tidak_valid:total';
        }
        transaksi[j['id'] as String] = {
          'id': j['id'],
          'kode_struk': j['kode_struk'],
          'petani_id': j['petani_id'],
          'komoditas': j['komoditas'],
          'kelas': j['kelas'],
          'alasan_mutu': j['alasan_mutu'],
          'berat_gram': berat,
          'harga_id': h['id'],
          'waktu_perangkat': waktu.toUtc().toIso8601String(),
          'pengumpul_id': 'pengguna-$_kodeMasuk',
          'dikoreksi': false,
          'no_nota': j['no_nota'],
        };
        return {'tanda': const []};
      case 'cetak_struk':
        jumlahCetakUlang++;
        return null;
      case 'koreksi_ajukan':
        if (!transaksi.containsKey(j['transaksi_id'])) throw 'input_tidak_valid:transaksi';
        if (j['jenis'] == 'berat' && j['foto_base64'] == null) throw 'input_tidak_valid:foto';
        if (koreksi.values.any((k) => k['transaksi_id'] == j['transaksi_id'] && k['status'] == 'menunggu')) {
          throw 'koreksi_masih_menunggu';
        }
        koreksi[j['id'] as String] = {
          'id': j['id'],
          'transaksi_id': j['transaksi_id'],
          'jenis': j['jenis'],
          'nilai_baru': j['nilai_baru'],
          'status': 'menunggu',
          'alasan_keputusan': null,
        };
        return null;
      case 'koreksi_tarik':
        final k = koreksi[j['koreksi_id']];
        if (k == null || k['status'] != 'menunggu') throw 'koreksi_tidak_menunggu';
        k['status'] = 'ditarik';
        return null;
      case 'penerimaan':
        final ids = [for (final x in j['transaksi_ids'] as List) '$x'];
        if (ids.any(diterimaGudang.contains)) throw 'transaksi_sudah_diterima';
        final key = (j['komoditas'] as String, j['kelas'] as String);
        _stok[key] = (_stok[key] ?? 0) + (j['berat_timbang_gram'] as num).toInt();
        _catatMutasi('masuk', key.$1, key.$2, (j['berat_timbang_gram'] as num).toInt(), 'Dari ${j['pengumpul'] ?? 'pengumpul'}', null);
        diterimaGudang.addAll(ids);
        return null;
      case 'mutasi_keluar':
        final key = (j['komoditas'] as String, j['kelas'] as String);
        final g = (j['berat_gram'] as num).toInt();
        if ((_stok[key] ?? 0) < g) throw 'stok_tidak_cukup';
        _stok[key] = _stok[key]! - g;
        _catatMutasi('keluar', key.$1, key.$2, -g, 'Ke ${j['tujuan']}', null);
        return null;
      case 'batch_simpan':
        final ids = [for (final x in j['transaksi_ids'] as List) '$x'];
        final lama = batch[j['id']];
        if (lama != null && lama['status'] != 'draf') throw 'batch_terkunci';
        if (lama != null && lama['kode'] != j['kode']) throw 'input_tidak_valid:batch';
        if (ids.isEmpty ||
            ids.any((x) => !diterimaGudang.contains(x) || transaksi[x]?['komoditas'] != j['komoditas'] || transaksi[x]?['kelas'] != j['kelas'])) {
          throw 'input_tidak_valid:transaksi';
        }
        if (batch.values.any((b) => b['id'] != j['id'] && b['status'] != 'batal' && (b['transaksi_ids'] as List).any(ids.contains))) {
          throw 'transaksi_sudah_di_batch';
        }
        batch[j['id'] as String] = {
          ...?lama,
          'id': j['id'],
          'kode': j['kode'],
          'komoditas': j['komoditas'],
          'kelas': j['kelas'],
          'catatan': j['catatan'],
          'status': 'draf',
          'transaksi_ids': ids,
          'waktu_perangkat': lama?['waktu_perangkat'] ?? _jam().toUtc().toIso8601String(),
        };
        return null;
      case 'batch_kirim':
        final b = batch[j['batch_id']] ?? (throw 'input_tidak_valid:batch');
        if (b['status'] != 'draf') throw 'batch_terkunci';
        final key = (b['komoditas'] as String, b['kelas'] as String);
        final g = (j['berat_kirim_gram'] as num).toInt();
        if ((_stok[key] ?? 0) < g) throw 'stok_tidak_cukup';
        _stok[key] = _stok[key]! - g;
        _catatMutasi('keluar', key.$1, key.$2, -g, 'Ke ${j['tujuan']}', null);
        b.addAll({
          'status': 'dikirim',
          for (final k in ['tujuan', 'angkutan', 'tanggal_kirim', 'berat_kirim_gram']) k: j[k],
        });
        return null;
      case 'batch_batal':
        final b = batch[j['batch_id']] ?? (throw 'input_tidak_valid:batch');
        if (b['status'] != 'draf') throw 'batch_terkunci';
        if ('${j['alasan'] ?? ''}'.trim().length < 3) throw 'alasan_wajib';
        b['status'] = 'batal';
        return null;
      case 'opname':
        if (j['mode'] == 'saldo_awal') {
          if (_stok.isNotEmpty) throw 'saldo_awal_sudah_ada';
          for (final b in j['baris'] as List) {
            _stok[(b['komoditas'] as String, b['kelas'] as String)] = (b['fisik_gram'] as num).toInt();
            if ((b['fisik_gram'] as num) > 0) {
              _catatMutasi('saldo_awal', b['komoditas'] as String, b['kelas'] as String, (b['fisik_gram'] as num).toInt(), 'Saldo awal go-live', null);
            }
          }
        }
        return null;
    }
    return null;
  }

  int _totalBerlaku(Map<String, dynamic> t) {
    final h = harga.firstWhere((x) => x['id'] == t['harga_id']);
    return hitungTotal(beratGram: t['berat_gram'] as int, hargaPerKg: (h['harga_${(t['kelas'] as String).toLowerCase()}'] as num).toInt());
  }

  /// Panduan mutu demo: teks ciri saja (foto diunggah admin dari web).
  final panduan = <Map<String, dynamic>>[
    for (final (k, c, ciri) in const [
      ('cengkeh', 'A', 'Kering merata (kadar air ≤ 12%), merah kecokelatan, utuh, tanpa tangkai dan kotoran.'),
      ('cengkeh', 'B', 'Kering, warna agak pucat atau sebagian kehitaman, sedikit tangkai/patah.'),
      ('cengkeh', 'C', 'Masih lembap, banyak tangkai/benda asing, berjamur ringan atau banyak yang patah.'),
      ('pala', 'A', 'Biji besar, utuh, kering, tempurung mulus, tidak berlubang.'),
      ('pala', 'B', 'Biji sedang atau sedikit keriput, kering, tidak berjamur.'),
      ('pala', 'C', 'Biji kecil, retak, berlubang, atau berjamur ringan.'),
    ])
      {'komoditas': k, 'kelas': c, 'ciri': ciri, 'foto': null, 'diubah_pada': '2026-12-01T00:00:00Z'},
  ];

  @override
  Future<List<Map<String, dynamic>>> panduanMutu(DateTime? sejak) async {
    _cekOnline();
    if (_kodeMasuk == null || _akunNonaktif) throw const GalatBackend('tidak_terautentikasi');
    if (!_izin.contains('harga.baca')) throw const GalatBackend('izin_ditolak:harga.baca');
    return [
      for (final p in panduan)
        if (sejak == null || DateTime.parse(p['diubah_pada'] as String).isAfter(sejak)) Map.of(p),
    ];
  }

  /// Pembayaran demo (keuangan ada di web). Uji memakai [jadwalkanTunai].
  final bayar = <String, Map<String, dynamic>>{};

  /// Seperti keuangan menjadwalkan bayar tunai lewat pengumpul pencatat transaksi.
  String jadwalkanTunai(List<String> transaksiIds) {
    final t0 = transaksi[transaksiIds.first]!;
    final id = 'bayar-${bayar.length + 1}';
    bayar[id] = {
      'id': id,
      'kode': 'NRDEMO${bayar.length + 1}'.padRight(8, '2').substring(0, 8),
      'petani': petani[t0['petani_id']]?['nama'],
      'pengumpul_id': t0['pengumpul_id'],
      'transaksi': transaksiIds,
      'jumlah': transaksiIds.fold<int>(0, (a, x) => a + _totalBerlaku(transaksi[x]!)),
      'status': 'dijadwalkan',
      'tanggal_jadwal': _jam().toIso8601String().substring(0, 10),
      'dibayar_pada': null,
    };
    return id;
  }

  /// Batch gudang (F11, F12): id -> data, termasuk 'transaksi_ids'.
  final Map<String, Map<String, dynamic>> batch = {};

  Map<String, dynamic> _trxBatch(String id) {
    final t = transaksi[id]!;
    return {
      'id': id,
      'kode_struk': t['kode_struk'],
      'pengumpul': 'Pak Lukas Tuasikal',
      'komoditas': t['komoditas'],
      'kelas': t['kelas'],
      'berat_gram': t['berat_gram'],
    };
  }

  /// Sampel uji telusur (P15). Di server dipilih acak oleh sistem saat admin memicu dari web; di demo lewat [ambilSampelTelusur].
  final ujiTelusur = <Map<String, dynamic>>[];

  void ambilSampelTelusur(String periode) {
    for (final b in batch.values.where((b) => b['status'] == 'dikirim').take(30)) {
      ujiTelusur.add({'periode': periode, 'batch_id': b['id'], 'tertelusur': null, 'catatan': null, 'terkunci': false});
    }
  }

  Map<String, dynamic> _dataTelusur(Map<String, dynamic> u) {
    final b = batch[u['batch_id']]!;
    return {
      ...u,
      'kode': b['kode'],
      'komoditas': b['komoditas'],
      'kelas': b['kelas'],
      'tanggal_kirim': b['tanggal_kirim'],
      'tujuan': b['tujuan'],
      'transaksi': [
        for (final id in b['transaksi_ids'] as List)
          () {
            final t = transaksi['$id']!;
            final p = petani[t['petani_id']];
            final lahan = [
              for (final l in (p?['lahan'] as List? ?? const []))
                if (l is Map && l['komoditas'] == t['komoditas']) (l['luas_ha'] as num),
            ];
            return {
              'kode_struk': t['kode_struk'],
              'berat_gram': t['berat_gram'],
              'pengumpul': 'Pak Lukas Tuasikal',
              'petani': p == null ? '-' : '${p['nama']}'.split(' ').map((w) => '${w[0]}${'*' * (w.length - 1).clamp(1, 4)}').join(' '),
              'petani_kode': p?['kode'],
              'desa': p?['desa'],
              'lahan_ha': lahan.isEmpty ? null : lahan.fold<num>(0, (a, x) => a + x),
            };
          }(),
      ],
    };
  }

  /// Cek ulang kelas oleh petugas mutu (F7).
  final cekGrading = <Map<String, dynamic>>[];

  /// Hasil penerimaan pembeli yang berlaku per batch id.
  final penerimaanPembeli = <String, Map<String, dynamic>>{};

  /// Slip yang dicatat HP (F10, P12).
  final slipTercatat = <Map<String, dynamic>>[];

  Map<String, dynamic> _dataNota(bool boleh) => !boleh
      ? {'pengumpul_wilayah': const [], 'nota_kertas': const [], 'nota_dipakai': const [], 'perlu_cocok': const []}
      : {
          'pengumpul_wilayah': [
            {'id': 'pengguna-DEMO-AGEN', 'nama': 'Pak Lukas Tuasikal'},
          ],
          'nota_kertas': [
            for (final n in notaKertas.values)
              {
                'id': n['id'],
                'kode_struk': n['kode_struk'],
                'no_nota': n['no_nota'],
                'tanggal_nota': n['tanggal_nota'],
                'pengumpul_id': n['pengumpul_id'],
                'pengumpul': n['pengumpul'],
                'petani': petani[n['petani_id']]?['nama'],
                'komoditas': n['komoditas'],
                'kelas': n['kelas'],
                'berat_gram': n['berat_gram'],
                'total': n['total'],
                'pengecualian': n['pengecualian'],
              },
          ],
          'nota_dipakai': [
            for (final t in transaksi.values)
              if (t['no_nota'] != null) [t['pengumpul_id'], '${t['no_nota']}'.toUpperCase()],
          ],
          'perlu_cocok': [
            for (final t in transaksi.values)
              if (t['no_nota'] != null && t['sumber'] != 'kertas' && !cocokNota.containsKey(t['id']))
                {
                  'id': t['id'],
                  'kode_struk': t['kode_struk'],
                  'no_nota': t['no_nota'],
                  'pengumpul': 'Pak Lukas Tuasikal',
                  'petani': petani[t['petani_id']]?['nama'],
                  'komoditas': t['komoditas'],
                  'kelas': t['kelas'],
                  'berat_gram': t['berat_gram'],
                  'waktu_perangkat': t['waktu_perangkat'],
                },
          ],
        };

  Map<String, dynamic> _dataSlip() {
    final kelompok = <String, Map<String, dynamic>>{};
    for (final x in slipTercatat) {
      final k = '${x['jenis']}|${x['transaksi_id']}|${x['koreksi_id']}|${x['petani_id']}|${x['bulan']}';
      kelompok.putIfAbsent(k, () => {...x, 'kali': 0})['kali'] += 1;
    }
    final kini = _jam();
    final bulanLalu = DateTime(kini.year, kini.month - 1);
    final ringkasan = <Map<String, dynamic>>[];
    for (final p in petani.values) {
      final trx = transaksi.values.where((t) {
        final w = DateTime.parse(t['waktu_perangkat'] as String).toLocal();
        return t['petani_id'] == p['id'] && w.year == bulanLalu.year && w.month == bulanLalu.month;
      }).toList();
      if (trx.isEmpty) continue;
      ringkasan.add({
        'petani_id': p['id'],
        'petani': p['nama'],
        'no_hp': p['no_hp'],
        'bulan': '${bulanLalu.year}-${bulanLalu.month.toString().padLeft(2, '0')}-01',
        'transaksi': trx.length,
        'berat_gram': trx.fold<int>(0, (a, t) => a + (t['berat_gram'] as int)),
        'total': trx.fold<int>(0, (a, t) => a + _totalBerlaku(t)),
        'terbayar': 0,
      });
    }
    return {'slip': kelompok.values.toList(), 'ringkasan_bulanan': ringkasan};
  }

  Map<String, dynamic> _dataBayar() {
    final milik = transaksi.values.where((t) => t['pengumpul_id'] == 'pengguna-$_kodeMasuk').toList();
    String status(String id) {
      final b = bayar.values.where((b) => (b['transaksi'] as List).contains(id)).toList();
      if (b.any((x) => x['status'] == 'dibayar')) return 'dibayar';
      if (b.any((x) => x['status'] == 'dijadwalkan')) return 'dijadwalkan';
      return 'belum';
    }

    final bp = int.parse(_parameter['fee_basis_poin'] ?? '50');
    return {
      'status_bayar': [
        for (final t in milik)
          {
            'transaksi_id': t['id'],
            'status': status(t['id'] as String),
            'terbayar': status(t['id'] as String) == 'dibayar' ? _totalBerlaku(t) : 0,
            'cara': 'tunai',
          },
      ],
      'bayar_tunai': [
        for (final b in bayar.values.where((b) => b['pengumpul_id'] == 'pengguna-$_kodeMasuk'))
          {
            ...b,
            'struk': [for (final x in b['transaksi'] as List) transaksi[x]!['kode_struk']],
          },
      ],
      'fee': {
        'basis_poin': bp,
        'rinci': [
          for (final t in milik)
            {
              'transaksi_id': t['id'],
              'fee': diterimaGudang.contains(t['id']) ? hitungFee(nilaiDiterima: _totalBerlaku(t), basisPoin: bp) : 0,
              'status': diterimaGudang.contains(t['id']) ? 'siap' : 'menyusul',
            },
        ],
        'menyusul_perkiraan': milik
            .where((t) => !diterimaGudang.contains(t['id']))
            .fold<int>(0, (a, t) => a + hitungFee(nilaiDiterima: _totalBerlaku(t), basisPoin: bp)),
        'dibayar': const [],
      },
    };
  }

  @override
  Future<Map<String, dynamic>> tarikData() async {
    _cekOnline();
    if (_kodeMasuk == null || _akunNonaktif) throw const GalatBackend('tidak_terautentikasi');
    final izin = _izin;
    final pengumpul = izin.contains('transaksi.catat');
    final gudang = izin.contains('stok.kelola');
    return {
      'waktu_server': _jam().toUtc().toIso8601String(),
      'harga': [for (final h in harga) Map<String, dynamic>.from(h)],
      'petani': pengumpul
          ? [for (final p in petani.values) Map<String, dynamic>.from(p)]
          : gudang
          ? [
              for (final p in petani.values) {'id': p['id'], 'kode': p['kode'], 'nama': p['nama'], 'desa': p['desa'], 'status': p['status']},
            ]
          : const [],
      'transaksi': [
        if (pengumpul)
          for (final t in transaksi.values.where((t) => t['pengumpul_id'] == 'pengguna-$_kodeMasuk'))
            {
              ...t,
              'petani': petani[t['petani_id']]?['nama'],
              'harga_per_kg': (harga.firstWhere((x) => x['id'] == t['harga_id'])['harga_${(t['kelas'] as String).toLowerCase()}']),
              'total': _totalBerlaku(t),
              'diterima_gudang': diterimaGudang.contains(t['id']),
            }
        else if (gudang)
          for (final t in transaksi.values.where((t) => !diterimaGudang.contains(t['id'])))
            {
              'id': t['id'],
              'kode_struk': t['kode_struk'],
              'pengumpul_id': t['pengumpul_id'],
              'pengumpul': 'Pengumpul demo',
              'petani': petani[t['petani_id']]?['nama'],
              'komoditas': t['komoditas'],
              'kelas': t['kelas'],
              'berat_gram': t['berat_gram'],
              'waktu_perangkat': t['waktu_perangkat'],
            },
      ],
      'koreksi': [for (final k in koreksi.values) Map<String, dynamic>.from(k)],
      'stok': gudang
          ? [
              for (final e in _stok.entries) {'komoditas': e.key.$1, 'kelas': e.key.$2, 'berat_gram': e.value},
            ]
          : const [],
      'penerimaan': const [],
      'opname': const [],
      'mutasi': gudang ? [for (final m in _mutasi.take(100)) Map<String, dynamic>.from(m)] : const [],
      'saldo_awal_ada': _stok.isNotEmpty,
      if (izin.contains('fee.baca_sendiri')) ..._dataBayar() else ...{'status_bayar': const [], 'bayar_tunai': const []},
      if (pengumpul) ..._dataSlip() else ...{'slip': const [], 'ringkasan_bulanan': const []},
      'akhir_nota_kertas': _parameter['akhir_nota_kertas'],
      ..._dataNota(izin.contains('nota_kertas.input')),
      'cek_grading': izin.contains('grading.cek') ? [for (final c in cekGrading) Map<String, dynamic>.from(c)] : const [],
      'batch': izin.contains('batch.kelola') || izin.contains('batch.baca')
          ? [
              for (final b in batch.values.where((b) => b['status'] != 'batal'))
                {
                  ...b,
                  'transaksi': [for (final x in b['transaksi_ids'] as List) _trxBatch('$x')],
                },
            ]
          : const [],
      'uji_telusur': izin.contains('telusur.uji') ? [for (final u in ujiTelusur) _dataTelusur(u)] : const [],
      'penerimaan_pembeli': izin.contains('penerimaan.catat') ? [for (final p in penerimaanPembeli.values) Map<String, dynamic>.from(p)] : const [],
      'siap_batch': izin.contains('batch.kelola')
          ? [
              for (final id in diterimaGudang)
                if (!batch.values.any((b) => b['status'] != 'batal' && (b['transaksi_ids'] as List).contains(id))) _trxBatch(id),
            ]
          : const [],
    };
  }

  @override
  Future<void> keluarPerangkat(int tertunda) async {
    _cekOnline();
    if (tertunda != 0) throw const GalatBackend('masih_ada_data_tertunda');
    cabutPerangkat();
  }
}
