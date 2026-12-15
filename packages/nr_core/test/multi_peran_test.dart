import 'package:nr_core/nr_core.dart';
import 'package:test/test.dart';

void main() {
  group('susunan peran', () {
    test('kosong ditolak', () {
      expect(periksaSusunanPeran({}, punyaWilayah: true), 'input_tidak_valid:peran_kosong');
    });
    test('kombinasi terlarang ditolak (pemisahan tugas)', () {
      for (final s in [
        {Peran.pengumpul, Peran.gudang},
        {Peran.pengumpul, Peran.mutu},
        {Peran.keuangan, Peran.admin},
        {Peran.pengumpul, Peran.gudang, Peran.pengurus},
      ]) {
        expect(periksaSusunanPeran(s, punyaWilayah: true), 'input_tidak_valid:kombinasi_peran', reason: '$s');
      }
    });
    test('kombinasi wajar diterima', () {
      for (final s in [
        {Peran.gudang, Peran.mutu},
        {Peran.admin, Peran.pendamping},
        {Peran.pengurus, Peran.gudang},
        {Peran.pengumpul},
      ]) {
        expect(periksaSusunanPeran(s, punyaWilayah: true), isNull, reason: '$s');
      }
    });
    test('wilayah wajib kecuali admin/keuangan/pengurus saja', () {
      expect(periksaSusunanPeran({Peran.admin, Peran.pengurus}, punyaWilayah: false), isNull);
      expect(periksaSusunanPeran({Peran.admin, Peran.pendamping}, punyaWilayah: false), 'input_tidak_valid:wilayah');
    });
  });

  group('izin gabungan per kanal', () {
    test('gudang + mutu di HP mendapat gabungan izin keduanya', () {
      final i = izinGabungan({Peran.gudang, Peran.mutu}, Kanal.aplikasi);
      expect(i.containsAll(matriksIzin[Peran.gudang]!), isTrue);
      expect(i.containsAll(matriksIzin[Peran.mutu]!), isTrue);
    });
    test('izin web tidak terbawa ke HP', () {
      final i = izinGabungan({Peran.gudang, Peran.pengurus}, Kanal.aplikasi);
      expect(i.contains(Izin.dasborBaca), isFalse);
      expect(izinGabungan({Peran.gudang, Peran.pengurus}, Kanal.web).contains(Izin.dasborBaca), isTrue);
    });
    test('peran untuk audit', () {
      expect(peranUntukIzin({Peran.gudang, Peran.mutu}, Izin.penerimaanCatat), Peran.mutu);
      expect(peranUntukIzin({Peran.gudang, Peran.mutu}, Izin.stokKelola), Peran.gudang);
      expect(peranUntukIzin({Peran.gudang}, Izin.bayarKelola), isNull);
    });
  });
}
