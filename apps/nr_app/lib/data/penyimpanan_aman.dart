import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Rahasia kecil yang tidak boleh ada di basis data biasa: kunci enkripsi DB,
/// rahasia perangkat untuk login ke server, dan ID instalasi.
abstract class PenyimpananAman {
  Future<String?> baca(String kunci);
  Future<void> tulis(String kunci, String nilai);
  Future<void> hapus(String kunci);

  static const kunciDb = 'nr.kunci_db';
  static const rahasiaPerangkat = 'nr.rahasia_perangkat';
  static const idInstalasi = 'nr.id_instalasi';

  /// Mengambil nilai, atau membuat nilai acak 32 byte (hex) bila belum ada.
  Future<String> ambilAtauBuat(String kunci, {int byte = 32}) async {
    final ada = await baca(kunci);
    if (ada != null) return ada;
    final baru = heksAcak(byte);
    await tulis(kunci, baru);
    return baru;
  }
}

String heksAcak(int byte) {
  final r = Random.secure();
  return List.generate(byte, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

Uint8List byteAcak(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

/// Android: dienkripsi dengan kunci di Android Keystore (tidak bisa disalin keluar perangkat).
class PenyimpananKeystore extends PenyimpananAman {
  final _s = const FlutterSecureStorage();

  @override
  Future<String?> baca(String kunci) => _s.read(key: kunci);
  @override
  Future<void> tulis(String kunci, String nilai) => _s.write(key: kunci, value: nilai);
  @override
  Future<void> hapus(String kunci) => _s.delete(key: kunci);
}

/// Untuk pengujian.
class PenyimpananMemori extends PenyimpananAman {
  final Map<String, String> isi = {};
  @override
  Future<String?> baca(String kunci) async => isi[kunci];
  @override
  Future<void> tulis(String kunci, String nilai) async => isi[kunci] = nilai;
  @override
  Future<void> hapus(String kunci) async => isi.remove(kunci);

  @override
  String toString() => jsonEncode(isi.keys.toList());
}
