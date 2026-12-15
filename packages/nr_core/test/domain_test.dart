import 'package:nr_core/nr_core.dart';
import 'package:test/test.dart';

void main() {
  const p = Parameter();
  test('transaksi: berat, alasan mutu B/C, konfirmasi > batas', () {
    String? cek(int g, Kelas k, List<AlasanMutu> a, {bool konfirm = false}) =>
        periksaTransaksi(beratGram: g, kelas: k, alasan: a, hargaPerKg: 100000, p: p, beratBesarDikonfirmasi: konfirm);
    expect(cek(0, Kelas.a, []), 'input_tidak_valid:berat');
    expect(cek(12500, Kelas.a, []), isNull);
    expect(cek(12500, Kelas.b, []), 'input_tidak_valid:alasan_mutu');
    expect(cek(12500, Kelas.b, [AlasanMutu.kadarAir]), isNull);
    expect(cek(12500, Kelas.a, [AlasanMutu.kadarAir]), 'input_tidak_valid:alasan_mutu');
    expect(cek(500001, Kelas.a, []), 'perlu_konfirmasi_berat');
    expect(cek(500001, Kelas.a, [], konfirm: true), isNull);
  });
  test('tabel harga A >= B >= C', () {
    expect(periksaTabelHarga(a: 110000, b: 100000, c: 85000), isNull);
    expect(periksaTabelHarga(a: 100000, b: 110000, c: 85000), 'input_tidak_valid:urutan_harga');
    expect(periksaTabelHarga(a: 0, b: 0, c: 0), 'input_tidak_valid:harga');
    expect(perubahanHargaBesar(lama: 100000, baru: 115000), isFalse);
    expect(perubahanHargaBesar(lama: 100000, baru: 115001), isTrue);
  });
  test('kode struk acak tanpa simbol mirip, QR tanpa data pribadi', () {
    var i = 0;
    final k = buatKodeStruk(() => (i++ * 37) % 256);
    expect(kodeStrukSah(k), isTrue);
    expect(isiQrStruk(k), 'NRS1:$k');
    expect(kodeStrukSah('ABCDEFGHI0'), isFalse);
  });
  test('format & baca berat/rupiah', () {
    expect(formatRupiah(1250000), 'Rp1.250.000');
    expect(formatRupiah(0), 'Rp0');
    expect(formatKg(12500), '12,5 kg');
    expect(formatKg(12000), '12 kg');
    expect(formatKg(250), '0,25 kg');
    expect(bacaKg('12,5'), 12500);
    expect(bacaKg('0.25'), 250);
    expect(bacaKg('12,3456'), isNull);
    expect(bacaKg('abc'), isNull);
  });
  test('total = berat x harga (gram, pembulatan rupiah)', () {
    expect(hitungTotal(beratGram: 12500, hargaPerKg: 110000), 1375000);
    expect(hitungTotal(beratGram: 333, hargaPerKg: 100000), 33300);
  });

  test('fee transaksi (P2): dari berat diterima gudang, tidak lebih dari tercatat, dibulatkan ke rupiah', () {
    expect(feeTransaksi(totalRp: 1100000, beratTercatatGram: 10000, beratTimbangGram: 9900, basisPoin: 60), 6534);
    expect(feeTransaksi(totalRp: 1100000, beratTercatatGram: 10000, beratTimbangGram: 10500, basisPoin: 50), 5500);
    expect(feeTransaksi(totalRp: 1000001, beratTercatatGram: 1000, beratTimbangGram: 1000, basisPoin: 50), 5000);
    expect(feeTransaksi(totalRp: 1000100, beratTercatatGram: 1000, beratTimbangGram: 1000, basisPoin: 50), 5001);
    expect(feeTransaksi(totalRp: 1000, beratTercatatGram: 0, beratTimbangGram: 0, basisPoin: 50), 0);
  });
}
