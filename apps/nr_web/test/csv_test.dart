import 'package:flutter_test/flutter_test.dart';
import 'package:nr_web/csv.dart';

void main() {
  test('CSV ekspor: titik koma, kutip, cegah rumus Excel', () {
    final c = keCsv(
      ['kode', 'nama', 'jumlah'],
      [
        ['NRABC234', 'Maria; "Ibu"', 1375000],
        ['NRXYZ234', '=HYPERLINK("x")', -5],
      ],
    );
    expect(c.startsWith('\uFEFF'), isTrue);
    expect(c, contains('NRABC234;"Maria; ""Ibu""";1375000'));
    expect(c, contains("'=HYPERLINK"));
    expect(c, contains(';-5'));
  });

  test('mutasi bank: kolom dari judul, berbagai format tanggal & angka', () {
    final r = bacaMutasiBank(
      'Tanggal;Keterangan;Debet;Referensi\n'
      '16/12/2026;TRSF NRABC234 MARIA;1.375.000,00;BCA001\n'
      '2026-12-16;"BIAYA; ADM";5.000;\n'
      'saldo awal;;;\n',
    );
    expect(r.dilewati, 1);
    expect(r.baris[0], {'tanggal': '2026-12-16', 'jumlah': 1375000, 'keterangan': 'TRSF NRABC234 MARIA', 'rujukan': 'BCA001'});
    expect(r.baris[1]['keterangan'], 'BIAYA; ADM');
    expect(jumlahRupiah('1,375,000.00'), 1375000);
    expect(jumlahRupiah('-1.375.000 DB'), 1375000);
  });

  test('mutasi bank tanpa judul: tanggal,keterangan,jumlah,rujukan', () {
    final r = bacaMutasiBank('2026-12-16,NRABC234,1375000,X1');
    expect(r.baris.single['jumlah'], 1375000);
  });
}
