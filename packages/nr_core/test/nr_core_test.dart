import 'package:nr_core/nr_core.dart';
import 'package:test/test.dart';

void main() {
  const p = Parameter();

  group('uang & berat', () {
    test('28 kg × Rp110.000 = Rp3.080.000 (contoh di mockup)', () {
      expect(hitungTotal(beratGram: 28000, hargaPerKg: 110000), 3080000);
    });
    test('berat pecahan dibulatkan ke rupiah terdekat', () {
      expect(hitungTotal(beratGram: 1234, hargaPerKg: 110001), 135741); // 135741,234
      expect(hitungTotal(beratGram: 1, hargaPerKg: 500), 1); // 0,5 → 1
    });
    test('berat/harga nol ditolak', () {
      expect(() => hitungTotal(beratGram: 0, hargaPerKg: 1), throwsArgumentError);
      expect(() => hitungTotal(beratGram: 1, hargaPerKg: 0), throwsArgumentError);
    });
    test('fee 0,5%: Rp124.000.000 → Rp620.000 (layar Pendapatan)', () {
      expect(hitungFee(nilaiDiterima: 124000000, basisPoin: p.feeBasisPoin), 620000);
    });
    test('fee koreksi +2 kg × Rp110.000 = Rp1.100', () {
      expect(hitungFee(nilaiDiterima: 220000, basisPoin: 50), 1100);
    });
    test('periksa berat', () {
      expect(periksaBerat(0, p), HasilBerat.tidakValid);
      expect(periksaBerat(500000, p), HasilBerat.valid);
      expect(periksaBerat(500001, p), HasilBerat.perluKonfirmasi);
    });
  });

  group('timbang ulang', () {
    test('selisih 3% tepat tidak ditandai, di atasnya ditandai', () {
      expect(perluPeriksaTimbang(tercatatGram: 100000, timbangUlangGram: 97000, p: p), isFalse);
      expect(perluPeriksaTimbang(tercatatGram: 100000, timbangUlangGram: 96900, p: p), isTrue);
      expect(perluPeriksaTimbang(tercatatGram: 100000, timbangUlangGram: 103100, p: p), isTrue);
    });
    test('saldo awal Hila 3,6%', () {
      expect(selisihTimbangPersen(tercatatGram: 1017000, timbangUlangGram: 980000), closeTo(3.64, 0.01));
    });
  });

  group('hari bayar', () {
    test('hari kalender, bukan 24 jam', () {
      expect(hariKe(diterima: DateTime(2027, 12, 8, 23, 50), sekarang: DateTime(2027, 12, 13, 0, 10)), 5);
      expect(hariKe(diterima: DateTime(2027, 12, 13, 8), sekarang: DateTime(2027, 12, 13, 17)), 0);
    });
    test('hari ke-4 mulai ditandai', () {
      expect(mendekatiBatasBayar(3), isFalse);
      expect(mendekatiBatasBayar(4), isTrue);
    });
  });

  group('sinkron, jam, harga, versi', () {
    final kini = DateTime(2027, 12, 13, 10);
    test('peringatan sinkron mulai hari ke-5, tidak ada status kunci', () {
      expect(statusSinkron(terakhir: kini.subtract(const Duration(days: 4, hours: 23)), sekarang: kini, p: p), StatusSinkron.normal);
      expect(statusSinkron(terakhir: kini.subtract(const Duration(days: 5)), sekarang: kini, p: p), StatusSinkron.peringatan);
      expect(statusSinkron(terakhir: null, sekarang: kini, p: p), StatusSinkron.peringatan);
      expect(StatusSinkron.values, hasLength(2));
    });
    test('jam perangkat', () {
      expect(jamPerangkatMencurigakan(jamPerangkatSaatKirim: kini.subtract(const Duration(minutes: 10)), waktuServer: kini, p: p), isFalse);
      expect(jamPerangkatMencurigakan(jamPerangkatSaatKirim: kini.subtract(const Duration(minutes: 11)), waktuServer: kini, p: p), isTrue);
      expect(jamPerangkatMencurigakan(jamPerangkatSaatKirim: kini.add(const Duration(hours: 2)), waktuServer: kini, p: p), isTrue);
    });
    test('harga kedaluwarsa > 3 hari setelah berlaku habis', () {
      final habis = DateTime(2027, 12, 8, 23, 59);
      expect(hargaKedaluwarsa(berlakuSampai: habis, waktuTransaksi: habis.add(const Duration(days: 3)), p: p), isFalse);
      expect(hargaKedaluwarsa(berlakuSampai: habis, waktuTransaksi: habis.add(const Duration(days: 3, hours: 1)), p: p), isTrue);
    });
    test('versi', () {
      expect(versiDiBawah('0.1.0', '0.1.0'), isFalse);
      expect(versiDiBawah('0.1.0+5', '0.2.0'), isTrue);
      expect(versiDiBawah('1.0', '0.9.9'), isFalse);
      expect(versiDiBawah('0.9.10', '0.9.9'), isFalse);
    });
  });

  group('parameter', () {
    test('alamat portal: kosong, valid tanpa garis miring akhir, atau ditolak', () {
      expect(Parameter.alamatSah(''), '');
      expect(Parameter.alamatSah(' https://nusarempah.id/ '), 'https://nusarempah.id');
      expect(Parameter.alamatSah('https://koperasi.example.org:8443/nr'), 'https://koperasi.example.org:8443/nr');
      expect(Parameter.alamatSah('nusarempah.id'), isNull);
      expect(Parameter.alamatSah('https://x.id/?a=1'), isNull);
      expect(Parameter.alamatSah('javascript:alert(1)'), isNull);
      expect(const Parameter().tautanBatch('ABCD234567'), isNull);
      final p = Parameter.dariMap({'alamat_portal': 'https://nusarempah.id/'});
      expect(p.tautanBatch('ABCD234567'), 'https://nusarempah.id/?batch=ABCD234567');
      expect(Parameter.dariMap({'alamat_portal': 'bukan alamat'}).alamatPortal, '');
    });
    test('bolak-balik map', () {
      final q = Parameter.dariMap(const Parameter(feeBasisPoin: 60).keMap());
      expect(q.feeBasisPoin, 60);
      expect(q.keMap().keys.toList(), Parameter.kunci);
    });
    test('nilai rusak memakai bawaan', () {
      expect(Parameter.dariMap({'fee_basis_poin': 'x'}).feeBasisPoin, 50);
    });
  });

  group('PIN', () {
    test('format & kemudahan', () {
      expect(periksaPinBaru('12345'), MasalahPin.bukanEnamAngka);
      expect(periksaPinBaru('12a456'), MasalahPin.bukanEnamAngka);
      for (final pin in ['000000', '123456', '987654', '121212']) {
        expect(periksaPinBaru(pin), MasalahPin.terlaluMudah, reason: pin);
      }
      expect(periksaPinBaru('483920'), isNull);
    });
    test('terkunci setelah 5 kali salah, PIN benar pun ditolak', () {
      final g = PenjagaPin(maksGagal: 5);
      for (var i = 0; i < 4; i++) {
        g.catat(benar: false);
      }
      expect(g.sisaPercobaan, 1);
      expect(g.catat(benar: true), isTrue);
      expect(g.gagal, 0);
      for (var i = 0; i < 5; i++) {
        g.catat(benar: false);
      }
      expect(g.terkunci, isTrue);
      expect(g.catat(benar: true), isFalse);
    });
  });

  group('izin', () {
    test('setiap peran punya entri matriks', () {
      expect(matriksIzin.keys.toSet(), Peran.values.toSet());
    });
    test('setiap izin dipakai minimal satu peran', () {
      final dipakai = matriksIzin.values.expand((s) => s).toSet();
      expect(Izin.values.where((i) => !dipakai.contains(i)), isEmpty);
    });
    test('kode unik dan bisa dibaca balik', () {
      expect(Izin.values.map((i) => i.kode).toSet(), hasLength(Izin.values.length));
      for (final i in Izin.values) {
        expect(Izin.dariKode(i.kode), i);
      }
      expect(Peran.dariKode('keuangan'), Peran.keuangan);
      expect(() => Peran.dariKode('petani'), throwsArgumentError);
    });
    test('pemisahan tugas', () {
      // Pengaju koreksi bukan penyetuju.
      for (final r in Peran.values) {
        expect(punyaIzin(r, Izin.koreksiAjukan) && (punyaIzin(r, Izin.koreksiSetujui) || punyaIzin(r, Izin.koreksiSetujuiDibayar)), isFalse, reason: r.name);
      }
      // Pencatat transaksi tidak mengelola pembayaran atau harga.
      expect(punyaIzin(Peran.pengumpul, Izin.bayarKelola), isFalse);
      expect(punyaIzin(Peran.pengumpul, Izin.hargaKelola), isFalse);
      // Pengubah parameter/harga (admin) tidak mengelola pembayaran.
      expect(punyaIzin(Peran.admin, Izin.bayarKelola), isFalse);
      // Pengurus hanya membaca.
      expect(matriksIzin[Peran.pengurus]!.every((i) => i.kode.contains('baca')), isTrue);
    });
    test('rekening hanya keuangan, kelola pengguna hanya admin', () {
      expect(Peran.values.where((r) => punyaIzin(r, Izin.petaniBacaRekening)), [Peran.keuangan]);
      expect(Peran.values.where((r) => punyaIzin(r, Izin.penggunaKelola)), [Peran.admin]);
    });
  });
}
