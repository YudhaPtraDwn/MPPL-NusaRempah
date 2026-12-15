import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// PIN disimpan sebagai PBKDF2-HMAC-SHA256 dengan garam acak per perangkat.
/// Basis datanya sendiri sudah terenkripsi dengan kunci di Keystore, jadi ini
/// lapisan kedua: PIN tidak pernah tersimpan dalam bentuk yang bisa dibaca.
class HashPin {
  const HashPin({this.iterasi = iterasiBawaan});

  /// Cukup lambat untuk tebakan offline, tetap < 1 detik di HP kelas bawah.
  static const iterasiBawaan = 60000;
  final int iterasi;

  Future<Uint8List> hitung(String pin, List<int> garam, {int? iterasi}) async {
    final kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterasi ?? this.iterasi, bits: 256);
    final k = await kdf.deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: garam);
    return Uint8List.fromList(await k.extractBytes());
  }

  Future<bool> cocok(String pin, List<int> garam, List<int> hashTersimpan, int iterasiTersimpan) async {
    final h = await hitung(pin, garam, iterasi: iterasiTersimpan);
    if (h.length != hashTersimpan.length) return false;
    var beda = 0;
    for (var i = 0; i < h.length; i++) {
      beda |= h[i] ^ hashTersimpan[i]; // waktu konstan
    }
    return beda == 0;
  }
}
