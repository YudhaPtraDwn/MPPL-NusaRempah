/// Aturan PIN 6 angka untuk login offline (dokumen v3.1, aturan akun & sesi).
enum MasalahPin { bukanEnamAngka, terlaluMudah }

/// PIN yang mudah ditebak ditolak saat dibuat: semua angka sama,
/// berurutan naik/turun, atau pola umum.
MasalahPin? periksaPinBaru(String pin) {
  if (!RegExp(r'^\d{6}$').hasMatch(pin)) return MasalahPin.bukanEnamAngka;
  if (pin.split('').toSet().length == 1) return MasalahPin.terlaluMudah;
  final d = pin.codeUnits.map((c) => c - 48).toList();
  bool urut(int langkah) {
    for (var i = 1; i < d.length; i++) {
      if (d[i] - d[i - 1] != langkah) return false;
    }
    return true;
  }

  if (urut(1) || urut(-1)) return MasalahPin.terlaluMudah;
  const umum = {'123123', '121212', '112233', '102030', '111222', '000111', '123321', '654321'};
  if (umum.contains(pin)) return MasalahPin.terlaluMudah;
  return null;
}

/// Penghitung salah PIN. Setelah batas tercapai aplikasi terkunci sampai
/// admin mengaktifkan ulang. Data lokal TIDAK dihapus, karena bisa berisi
/// transaksi yang belum tersinkron.
class PenjagaPin {
  PenjagaPin({required this.maksGagal, int gagal = 0}) : _gagal = gagal;

  final int maksGagal;
  int _gagal;

  int get gagal => _gagal;
  bool get terkunci => _gagal >= maksGagal;
  int get sisaPercobaan => (maksGagal - _gagal).clamp(0, maksGagal);

  /// Mencatat hasil percobaan. Saat terkunci, percobaan apa pun ditolak.
  bool catat({required bool benar}) {
    if (terkunci) return false;
    if (benar) {
      _gagal = 0;
      return true;
    }
    _gagal++;
    return false;
  }
}
