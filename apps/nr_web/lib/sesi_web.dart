import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';

/// Profil pengguna web (api_v1.saya, kanal web).
class ProfilWeb {
  const ProfilWeb({required this.id, required this.nama, required this.peran, required this.izin, this.wilayah});
  final String id;
  final String nama;
  final List<String> peran;
  final Set<String> izin;
  final String? wilayah;

  factory ProfilWeb.dariJson(Map<String, dynamic> j) {
    final w = j['wilayah'] as Map?;
    return ProfilWeb(
      id: j['id'] as String,
      nama: j['nama'] as String,
      peran: [for (final p in j['peran'] as List? ?? const []) '$p'],
      izin: {for (final i in j['izin'] as List? ?? const []) '$i'},
      wilayah: w == null ? null : '${w['provinsi']} · ${w['kecamatan']}',
    );
  }
}

/// Sesi web koperasi: masuk/keluar, profil & izin, dan keluar otomatis
/// setelah tidak ada aktivitas (komputer kantor dipakai bergantian).
class SesiWeb extends ChangeNotifier {
  SesiWeb(this.api, {this.batasDiam = const Duration(minutes: 15), DateTime Function()? jam, this.pakaiPengatur = true}) : _jam = jam ?? DateTime.now;

  /// Uji memanggil [periksaDiam] sendiri; aplikasi memakai pengatur waktu 30 detik.
  final bool pakaiPengatur;

  final Api api;
  final Duration batasDiam;
  final DateTime Function() _jam;
  ProfilWeb? profil;
  bool sibuk = false;
  String? galat;
  String? info;
  Timer? _pengatur;
  DateTime _aktifTerakhir = DateTime.now();

  bool punya(String izin) => profil?.izin.contains(izin) ?? false;

  Future<void> _setelahMasuk() async {
    final j = await api.rpc('saya') as Map;
    profil = ProfilWeb.dariJson(Map<String, dynamic>.from(j));
    if (profil!.peran.isEmpty) {
      await api.keluar();
      profil = null;
      throw const GalatApi('bukan_akun_web');
    }
    aktivitas();
    _pengatur?.cancel();
    if (pakaiPengatur) _pengatur = Timer.periodic(const Duration(seconds: 30), (_) => periksaDiam());
  }

  Future<void> _jalankan(Future<void> Function() f) async {
    sibuk = true;
    galat = null;
    info = null;
    notifyListeners();
    try {
      await f();
    } catch (e) {
      galat = e is GalatApi && e.kode == 'bukan_akun_web' ? 'Akun ini tidak punya peran web koperasi.' : pesanGalat(e);
    } finally {
      sibuk = false;
      notifyListeners();
    }
  }

  Future<void> masuk(String noHp, String sandi) => _jalankan(() async {
    await api.masuk(noHp, sandi);
    await _setelahMasuk();
  });

  Future<void> aktivasi(String kode, String noHp, String sandi) => _jalankan(() async {
    await api.aktivasi(kode: kode, noHp: noHp, kataSandi: sandi);
    await _setelahMasuk();
  });

  Future<void> keluar({String? alasan}) async {
    _pengatur?.cancel();
    try {
      await api.keluar();
    } catch (_) {
      // sesi lokal tetap dihapus
    }
    profil = null;
    info = alasan;
    notifyListeners();
  }

  void aktivitas() => _aktifTerakhir = _jam();

  void periksaDiam() {
    if (profil != null && _jam().difference(_aktifTerakhir) >= batasDiam) {
      keluar(alasan: 'Keluar otomatis karena tidak ada aktivitas ${batasDiam.inMinutes} menit.');
    }
  }

  @override
  void dispose() {
    _pengatur?.cancel();
    super.dispose();
  }
}
