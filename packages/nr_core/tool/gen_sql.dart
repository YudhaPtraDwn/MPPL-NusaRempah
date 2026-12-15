// Membuat migrasi data acuan (izin, matriks izin per peran, parameter bawaan)
// dari kode Dart, supaya aplikasi dan basis data tidak pernah berbeda.
//
//   dart run tool/gen_sql.dart            -> tulis ulang berkas migrasi
//   dart test                             -> gagal bila berkas tidak sinkron
import 'dart:io';

import 'package:nr_core/nr_core.dart';

// Berkas migrasi data acuan TERBARU. Migrasi yang sudah terpasang di produksi
// tidak boleh diubah: bila matriks berubah setelah dipasang, ganti nama berkas
// di sini ke nomor migrasi baru. Isinya idempoten (menyinkronkan, bukan menambah).
const berkasMigrasi = '../../supabase/migrations/20261218002800_data_acuan_r3d.sql';

String _q(String s) => "'${s.replaceAll("'", "''")}'";

String sqlDataAcuan() {
  final b = StringBuffer()
    ..writeln('-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.')
    ..writeln('-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.')
    ..writeln('-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.')
    ..writeln()
    ..writeln('insert into inti.izin (kode) values');
  b.writeln(Izin.values.map((i) => '  (${_q(i.kode)})').join(',\n'));
  b
    ..writeln('on conflict (kode) do nothing;')
    ..writeln();
  final pasangan = <String>[];
  for (final peran in Peran.values) {
    final izin = matriksIzin[peran]!.toList()..sort((a, c) => a.kode.compareTo(c.kode));
    for (final i in izin) {
      pasangan.add('  (${_q(peran.kode)}::inti.peran, ${_q(i.kode)})');
    }
  }
  b
    ..writeln('delete from inti.izin_peran where (peran, izin) not in (values')
    ..writeln(pasangan.join(',\n'))
    ..writeln(');')
    ..writeln()
    ..writeln('insert into inti.izin_peran (peran, izin) values')
    ..writeln(pasangan.join(',\n'))
    ..writeln('on conflict do nothing;')
    ..writeln()
    ..writeln('delete from inti.izin where kode not in (select izin from inti.izin_peran);')
    ..writeln()
    ..writeln('delete from inti.kombinasi_peran_terlarang;')
    ..writeln('insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values');
  b.writeln(kombinasiPeranTerlarang.map((k) => '  (${_q(k.$1.kode)}, ${_q(k.$2.kode)}, ${_q(k.$3)})').join(',\n'));
  b
    ..writeln(';')
    ..writeln()
    ..writeln('insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values');
  final bawaan = const Parameter().keMap();
  b.writeln(metaParameter.map((m) {
    final tipe = m.versi ? 'versi' : (m.tanggal ? 'tanggal' : (m.alamat ? 'alamat' : 'bulat'));
    return '  (${_q(m.kunci)}, ${_q(bawaan[m.kunci]!)}, ${_q(tipe)}, ${m.min ?? 'null'}, ${m.maks ?? 'null'}, '
        '${_q(m.keterangan)}, ${m.butuhKeputusanBoard})';
  }).join(',\n'));
  b
    ..writeln('on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,')
    ..writeln('  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,')
    ..writeln('  butuh_keputusan_board = excluded.butuh_keputusan_board;');
  return b.toString();
}

void main() {
  File(berkasMigrasi).writeAsStringSync(sqlDataAcuan());
  stdout.writeln('ditulis: $berkasMigrasi');
}
