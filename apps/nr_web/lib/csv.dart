/// CSV untuk Excel Indonesia: pemisah titik koma, kutip ganda bila perlu, BOM UTF-8 supaya huruf tidak rusak.
String keCsv(List<String> kepala, Iterable<List<Object?>> baris) {
  String sel(Object? v) {
    final t = v == null ? '' : '$v';
    // Cegah rumus Excel (=, +, -, @) dari data pengguna (CSV injection).
    final aman = t.isNotEmpty && '=+-@'.contains(t[0]) && double.tryParse(t) == null ? "'$t" : t;
    return aman.contains(RegExp('[;"\\n\\r]')) ? '"${aman.replaceAll('"', '""')}"' : aman;
  }

  final b = StringBuffer('\uFEFF')..writeln(kepala.map(sel).join(';'));
  for (final r in baris) {
    b.writeln(r.map(sel).join(';'));
  }
  return b.toString();
}

/// Memecah satu baris CSV (pemisah ; atau ,) dengan dukungan kutip ganda.
List<String> pecahBaris(String baris, String pemisah) {
  final hasil = <String>[];
  final sel = StringBuffer();
  var kutip = false;
  for (var i = 0; i < baris.length; i++) {
    final c = baris[i];
    if (kutip) {
      if (c == '"' && i + 1 < baris.length && baris[i + 1] == '"') {
        sel.write('"');
        i++;
      } else if (c == '"') {
        kutip = false;
      } else {
        sel.write(c);
      }
    } else if (c == '"') {
      kutip = true;
    } else if (c == pemisah) {
      hasil.add(sel.toString().trim());
      sel.clear();
    } else {
      sel.write(c);
    }
  }
  hasil.add(sel.toString().trim());
  return hasil;
}

/// Tanggal "2026-12-16", "16/12/2026", atau "16-12-2026" -> "2026-12-16". null bila tidak dikenali.
String? tanggalIso(String t) {
  final s = t.trim();
  var m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (m != null) return '${m[1]}-${m[2]!.padLeft(2, '0')}-${m[3]!.padLeft(2, '0')}';
  m = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})').firstMatch(s);
  if (m != null) return '${m[3]}-${m[2]!.padLeft(2, '0')}-${m[1]!.padLeft(2, '0')}';
  return null;
}

/// Jumlah rupiah dari teks bank: "1.375.000", "1,375,000.00", "-1.375.000,00", "1375000 DB" -> 1375000.
int? jumlahRupiah(String t) {
  var s = t.trim().toUpperCase().replaceAll(RegExp(r'(DB|CR|D|K|RP|IDR|\s)'), '');
  // Buang desimal 2 digit di akhir (",00" atau ".00").
  s = s.replaceFirst(RegExp(r'[.,]\d{2}$'), '');
  s = s.replaceAll(RegExp(r'[^0-9]'), '');
  return s.isEmpty ? null : int.tryParse(s);
}

/// Mutasi bank dari CSV: kolom dikenali dari judul (tanggal, keterangan/berita/uraian, jumlah/nominal/debet,
/// rujukan/referensi). Tanpa judul: tanggal;keterangan;jumlah;rujukan.
({List<Map<String, Object?>> baris, int dilewati}) bacaMutasiBank(String teks) {
  final barisMentah = teks.replaceAll('\uFEFF', '').split(RegExp(r'\r?\n')).where((b) => b.trim().isNotEmpty).toList();
  if (barisMentah.isEmpty) return (baris: const [], dilewati: 0);
  final pemisah = barisMentah.first.split(';').length >= barisMentah.first.split(',').length ? ';' : ',';
  final kepala = pecahBaris(barisMentah.first, pemisah).map((x) => x.toLowerCase()).toList();
  int cari(List<String> kata) => kepala.indexWhere((k) => kata.any(k.contains));
  var iTgl = cari(['tanggal', 'tgl', 'date']);
  var iKet = cari(['keterangan', 'berita', 'uraian', 'deskripsi', 'description']);
  var iJml = cari(['jumlah', 'nominal', 'debet', 'debit', 'mutasi', 'amount']);
  var iRuj = cari(['rujukan', 'referensi', 'ref', 'no. transaksi']);
  var mulai = 1;
  if (iTgl < 0 || iJml < 0) {
    (iTgl, iKet, iJml, iRuj, mulai) = (0, 1, 2, 3, 0);
  }
  final hasil = <Map<String, Object?>>[];
  var dilewati = 0;
  for (final b in barisMentah.skip(mulai)) {
    final k = pecahBaris(b, pemisah);
    String ambil(int i) => i >= 0 && i < k.length ? k[i] : '';
    final tgl = tanggalIso(ambil(iTgl));
    final jml = jumlahRupiah(ambil(iJml));
    if (tgl == null || jml == null || jml == 0) {
      dilewati++;
      continue;
    }
    hasil.add({'tanggal': tgl, 'jumlah': jml, 'keterangan': ambil(iKet), 'rujukan': ambil(iRuj)});
  }
  return (baris: hasil, dilewati: dilewati);
}
