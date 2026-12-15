import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import '../cakupan_audit.dart';
import '../sesi_web.dart';
import 'halaman_privasi.dart';
import 'umum_web.dart';

String _kom(Object? k) => Komoditas.values.where((x) => x.kode == '$k').firstOrNull?.label ?? '$k';

// ---------------------------------------------------------------- Persetujuan
class HalamanPersetujuan extends StatelessWidget {
  const HalamanPersetujuan({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () async => (
      sesi.punya('koreksi.setujui') ? await sesi.api.rpc('daftar_koreksi') : const [],
      sesi.punya('petani.setujui_ubah_sensitif') ? await sesi.api.rpc('daftar_pengajuan_petani') : const [],
    ),
    isi: (context, data, ulang) {
      final (kor, paj) = data as (dynamic, dynamic);
      final koreksi = baris(kor), pengajuan = baris(paj);
      return Halaman(
        judul: 'Persetujuan',
        keterangan: 'Koreksi transaksi dan perubahan data sensitif petani. Pengajuan Anda sendiri tidak bisa Anda setujui.',
        aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
        isi: ListView(
          children: [
            if (sesi.punya('koreksi.setujui')) ...[
              Text('Koreksi transaksi (${koreksi.length})', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (koreksi.isEmpty) const Text('Tidak ada koreksi menunggu.', style: TextStyle(color: Warna.abu)),
              for (final k in koreksi) _KartuKoreksi(sesi: sesi, k: k, ulang: ulang),
              const SizedBox(height: 24),
            ],
            if (sesi.punya('petani.setujui_ubah_sensitif')) ...[
              Text('Perubahan data petani (${pengajuan.length})', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (pengajuan.isEmpty) const Text('Tidak ada pengajuan menunggu.', style: TextStyle(color: Warna.abu)),
              for (final p in pengajuan)
                Card(
                  child: ListTile(
                    title: Text('${p['petani']} (${p['kode']}) · ubah ${p['jenis']}'),
                    subtitle: Text(
                      'Baru: ${_ringkas(p['nilai_baru'], sembunyikanRekening: true)}\n${p['keterangan'] ?? ''} · oleh ${p['pengaju']} · ${formatWaktu(p['diajukan_pada'])}',
                    ),
                    isThreeLine: true,
                    trailing: _TombolPutus(
                      onPutus: (setuju, alasan) => sesi.api.rpc('putuskan_pengajuan_petani', {'p_id': p['id'], 'p_setuju': setuju, 'p_alasan': alasan}),
                      ulang: ulang,
                    ),
                  ),
                ),
            ],
          ],
        ),
      );
    },
  );
}

String _ringkas(Object? j, {bool sembunyikanRekening = false}) {
  if (j is! Map) return '-';
  return j.entries
      .map((e) {
        var v = '${e.value}';
        if (sembunyikanRekening && e.key == 'nomor' && v.length > 4) v = '•••${v.substring(v.length - 4)}';
        if (e.key == 'berat_gram') v = kg(e.value);
        return '${e.key.replaceAll('_', ' ')}: $v';
      })
      .join(', ');
}

class _KartuKoreksi extends StatelessWidget {
  const _KartuKoreksi({required this.sesi, required this.k, required this.ulang});
  final SesiWeb sesi;
  final Map<String, dynamic> k;
  final VoidCallback ulang;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Struk ${k['kode_struk']} · ${k['petani']} · koreksi ${k['jenis']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('Lama: ${_ringkas(k['nilai_lama'])}'),
                  Text('Baru: ${_ringkas(k['nilai_baru'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${k['keterangan']} · diajukan ${k['pengaju']} · ${formatWaktu(k['diajukan_pada'])}', style: const TextStyle(color: Warna.abu)),
                  if (k['ada_foto'] == true)
                    TextButton.icon(onPressed: () => _foto(context), icon: const Icon(Icons.photo_outlined), label: const Text('Lihat foto bukti')),
                ],
              ),
            ),
            _TombolPutus(
              kunci: '${k['kode_struk']}',
              onPutus: (setuju, alasan) => sesi.api.rpc('putuskan_koreksi', {'p_id': k['id'], 'p_setuju': setuju, 'p_alasan': alasan}),
              ulang: ulang,
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _foto(BuildContext context) async {
    try {
      final mentah = await sesi.api.rpc('foto_bukti_koreksi', {'p_id': k['id']}) as String?;
      if (mentah == null || !context.mounted) return;
      final b64 = mentah.replaceAll(RegExp(r'\s'), '');
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(base64Decode(b64)))),
      );
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
    }
  }
}

class _TombolPutus extends StatelessWidget {
  const _TombolPutus({required this.onPutus, required this.ulang, this.kunci = ''});
  final Future<dynamic> Function(bool setuju, String alasan) onPutus;
  final VoidCallback ulang;
  final String kunci;

  Future<void> _putus(BuildContext context, bool setuju) async {
    final al = await mintaAlasan(context, judul: setuju ? 'Setujui?' : 'Tolak?', tombol: setuju ? 'Setujui' : 'Tolak');
    if (al == null || !context.mounted) return;
    if (await jalankan(context, () => onPutus(setuju, al), berhasil: setuju ? 'Disetujui.' : 'Ditolak.')) ulang();
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      OutlinedButton(key: Key('tolak_$kunci'), onPressed: () => _putus(context, false), child: const Text('Tolak')),
      FilledButton(key: Key('setujui_$kunci'), onPressed: () => _putus(context, true), child: const Text('Setujui')),
    ],
  );
}

// ---------------------------------------------------------------- Petani
class HalamanPetani extends StatefulWidget {
  const HalamanPetani({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanPetani> createState() => _HalamanPetaniState();
}

class _HalamanPetaniState extends State<HalamanPetani> {
  bool _hanyaGanda = false;
  String _cari = '';
  Key _muat = UniqueKey();

  void _ulang() => setState(() => _muat = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final sesi = widget.sesi;
    return MuatData(
      key: _muat,
      muat: () => sesi.api.rpc('daftar_petani', {'p_cari': _cari.isEmpty ? null : _cari, 'p_hanya_ganda': _hanyaGanda}),
      isi: (context, data, _) {
        final d = baris(data);
        return Halaman(
          judul: 'Petani',
          keterangan: 'Data petani semua wilayah. Nomor rekening hanya bisa dibuka keuangan dan setiap pembukaan tercatat di audit.',
          aksi: [
            SizedBox(
              width: 220,
              child: TextField(
                decoration: const InputDecoration(hintText: 'Cari nama/kode/desa', prefixIcon: Icon(Icons.search)),
                onSubmitted: (v) {
                  _cari = v.trim();
                  _ulang();
                },
              ),
            ),
            FilterChip(
              label: const Text('Kemungkinan ganda'),
              selected: _hanyaGanda,
              onSelected: (v) {
                _hanyaGanda = v;
                _ulang();
              },
            ),
            if (sesi.punya('petani.kelola'))
              FilledButton.icon(
                key: const Key('imporPetani'),
                onPressed: () async {
                  if (await showDialog<bool>(
                        context: context,
                        builder: (_) => DialogImpor(sesi: sesi),
                      ) ==
                      true) {
                    _ulang();
                  }
                },
                icon: const Icon(Icons.upload_file),
                label: const Text('Impor data lama'),
              ),
            if (sesi.punya('petani.kelola'))
              OutlinedButton.icon(
                key: const Key('retensiPetani'),
                onPressed: () async {
                  if (await dialogRetensi(context, sesi)) _ulang();
                },
                icon: const Icon(Icons.auto_delete_outlined),
                label: const Text('Retensi kontak'),
              ),
          ],
          isi: Tabel(
            ekspor: EksporCsv(
              sesi.api,
              'petani',
              kepala: const ['Kode', 'Nama', 'Desa', 'Pengumpul', 'Luas (ha)', 'Transaksi', 'Status', 'Kemungkinan ganda', 'Digabung ke'],
              baris: [
                for (final p in d)
                  [
                    p['kode'],
                    p['nama'],
                    p['desa'],
                    p['pengumpul'],
                    p['luas_ha'],
                    p['jumlah_transaksi'],
                    p['status'],
                    p['kemungkinan_ganda'] == true ? 'ya' : 'tidak',
                    p['digabung_ke'],
                  ],
              ],
            ),
            kolom: const ['Kode', 'Nama', 'Desa', 'Pengumpul', 'Luas (ha)', 'Transaksi', 'Status', 'Aksi'],
            baris: [
              for (final p in d)
                [
                  Text('${p['kode']}'),
                  Text('${p['nama']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text('${p['desa']}'),
                  Text('${p['pengumpul'] ?? '-'}'),
                  Text('${p['luas_ha'] ?? '-'}'),
                  Text('${p['jumlah_transaksi']}'),
                  p['digabung_ke'] != null
                      ? const Text('digabung')
                      : p['status'] == 'arsip'
                      ? Lencana('Arsip', latar: lencanaMerah.$1, warna: lencanaMerah.$2)
                      : p['kemungkinan_ganda'] == true
                      ? Lencana('Kemungkinan ganda', latar: lencanaKuning.$1, warna: lencanaKuning.$2)
                      : Text('${p['status']}'),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (sesi.punya('petani.baca_rekening'))
                        IconButton(
                          tooltip: 'Buka rekening (tercatat)',
                          icon: const Icon(Icons.account_balance_outlined),
                          onPressed: () => _rekening(context, p),
                        ),
                      if (sesi.punya('petani.kelola') && p['kemungkinan_ganda'] == true && p['digabung_ke'] == null) ...[
                        TextButton(onPressed: () => _gabung(context, p, d), child: const Text('Gabungkan')),
                        TextButton(
                          onPressed: () async {
                            final al = await mintaAlasan(context, judul: 'Bukan data ganda?');
                            if (al != null &&
                                context.mounted &&
                                await jalankan(context, () => sesi.api.rpc('tandai_bukan_ganda', {'p_petani': p['id'], 'p_alasan': al}))) {
                              _ulang();
                            }
                          },
                          child: const Text('Bukan ganda'),
                        ),
                      ],
                      if (sesi.punya('petani.kelola') && p['status'] == 'aktif')
                        TextButton(
                          key: Key('arsipkan_${p['kode']}'),
                          onPressed: () =>
                              _ubahStatus(context, 'arsipkan_petani', 'Arsipkan ${p['nama']}?', p, 'Diarsipkan. Pengumpul tidak bisa memilih petani ini.'),
                          child: const Text('Arsipkan'),
                        ),
                      if (sesi.punya('petani.kelola') && p['status'] == 'arsip')
                        TextButton(
                          key: Key('bukaArsip_${p['kode']}'),
                          onPressed: () => p['digabung_ke'] != null
                              ? _pulihkanGabung(context, p)
                              : _ubahStatus(context, 'buka_arsip_petani', 'Buka arsip ${p['nama']}?', p, 'Arsip dibuka. Petani aktif lagi.'),
                          child: Text(p['digabung_ke'] != null ? 'Pulihkan' : 'Buka arsip'),
                        ),
                    ],
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _ubahStatus(BuildContext context, String fungsi, String judul, Map<String, dynamic> p, String berhasil) async {
    final al = await mintaAlasan(context, judul: judul);
    if (al != null &&
        context.mounted &&
        await jalankan(context, () => widget.sesi.api.rpc(fungsi, {'p_petani': p['id'], 'p_alasan': al}), berhasil: berhasil)) {
      _ulang();
    }
  }

  /// Gabung bisa dibatalkan dalam 30 hari (dokumen Bagian 6.3); sesudahnya data ganda tetap digabung.
  Future<void> _pulihkanGabung(BuildContext context, Map<String, dynamic> p) async {
    final Map<String, dynamic> s;
    try {
      s = Map<String, dynamic>.from(await widget.sesi.api.rpc('status_petani', {'p_petani': p['id']}) as Map);
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
      return;
    }
    if (!context.mounted) return;
    final sampai = s['bisa_pulih_sampai'];
    final lewat = sampai == null || DateTime.parse('$sampai').isBefore(DateTime.now());
    if (lewat) {
      pesan(context, 'Gabung dengan ${s['digabung_ke_kode']} sudah lewat 30 hari; tidak bisa dipulihkan.');
      return;
    }
    final al = await mintaAlasan(
      context,
      judul: 'Pulihkan ${p['kode']} dari gabung?',
      isi: 'Digabung ke ${s['digabung_ke_kode']} pada ${formatTanggal(s['digabung_pada'])}. Bisa dipulihkan sampai ${formatTanggal(sampai)}.',
      tombol: 'Pulihkan',
    );
    if (al != null &&
        context.mounted &&
        await jalankan(
          context,
          () => widget.sesi.api.rpc('pulihkan_gabung_petani', {'p_duplikat': p['id'], 'p_alasan': al}),
          berhasil: '${p['kode']} dipulihkan sebagai petani tersendiri.',
        )) {
      _ulang();
    }
  }

  Future<void> _rekening(BuildContext context, Map<String, dynamic> p) async {
    try {
      final r = baris(await widget.sesi.api.rpc('baca_rekening_petani', {'p_petani': p['id']}));
      if (!context.mounted) return;
      final x = r.firstOrNull;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Rekening ${p['nama']}'),
          content: Text(
            x == null || x['nomor'] == null ? 'Belum ada rekening.' : '${x['bank']}\n${x['nomor']}\na.n. ${x['atas_nama']}\n\nPembukaan ini tercatat di audit.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup'))],
        ),
      );
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
    }
  }

  Future<void> _gabung(BuildContext context, Map<String, dynamic> dup, List<Map<String, dynamic>> semua) async {
    final calon = semua
        .where((x) => x['id'] != dup['id'] && x['digabung_ke'] == null && '${x['nama']}'.toLowerCase() == '${dup['nama']}'.toLowerCase())
        .toList();
    if (calon.isEmpty) {
      pesan(context, 'Cari dulu nama yang sama (kolom cari) agar data utama tampil di daftar.');
      return;
    }
    final utama = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text('Gabungkan ${dup['kode']} ke…'),
        children: [
          for (final c in calon)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, c),
              child: Text('${c['kode']} · ${c['nama']} · ${c['desa']} (${c['jumlah_transaksi']} transaksi)'),
            ),
        ],
      ),
    );
    if (utama == null || !context.mounted) return;
    final al = await mintaAlasan(
      context,
      judul: 'Gabungkan ${dup['kode']} → ${utama['kode']}?',
      isi: 'Transaksi ${dup['kode']} akan dihitung sebagai milik ${utama['kode']}. Data asli tetap disimpan.',
    );
    if (al != null &&
        context.mounted &&
        await jalankan(
          context,
          () => widget.sesi.api.rpc('gabung_petani', {'p_utama': utama['id'], 'p_duplikat': dup['id'], 'p_alasan': al}),
          berhasil: 'Digabungkan.',
        )) {
      _ulang();
    }
  }
}

/// Impor data petani lama dari CSV (nama;desa;no_hp;komoditas;luas_ha), satu wilayah sekali impor.
class DialogImpor extends StatefulWidget {
  const DialogImpor({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<DialogImpor> createState() => _DialogImporState();
}

class _DialogImporState extends State<DialogImpor> {
  final _teks = TextEditingController();
  int? _wilayah;
  String? _pengumpul;
  String? _hasil;
  late final Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _pilihan = _muatPilihan();

  Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _muatPilihan() async => (
    baris(await widget.sesi.api.rpc('daftar_wilayah')),
    baris(await widget.sesi.api.rpc('daftar_pengguna')).where((u) => (u['peran'] as List).contains('pengumpul') && u['aktif'] == true).toList(),
  );

  static List<Map<String, String>> urai(String teks) {
    final hasil = <Map<String, String>>[];
    for (final l in const LineSplitter().convert(teks)) {
      final b = l.trim();
      if (b.isEmpty || b.toLowerCase().startsWith('nama')) continue;
      final k = b.split(RegExp(r'[;,\t]')).map((x) => x.trim()).toList();
      hasil.add({
        'nama': k[0],
        'desa': k.length > 1 ? k[1] : '',
        'no_hp': k.length > 2 ? k[2] : '',
        'komoditas': k.length > 3 ? k[3].toLowerCase() : '',
        'luas_ha': k.length > 4 ? k[4].replaceAll(',', '.') : '',
      });
    }
    return hasil;
  }

  Future<void> _impor() async {
    final b = urai(_teks.text);
    if (b.isEmpty || _wilayah == null || _pengumpul == null) return setState(() => _hasil = 'Isi data, wilayah, dan pengumpul penanggung jawab.');
    final al = await mintaAlasan(context, judul: 'Impor ${b.length} petani?', tombol: 'Impor');
    if (al == null) return;
    try {
      final r = Map<String, dynamic>.from(
        await widget.sesi.api.rpc('impor_petani', {'p_baris': b, 'p_wilayah_id': _wilayah, 'p_pengumpul_pj': _pengumpul, 'p_alasan': al}) as Map,
      );
      final gagal = r['gagal'] as List;
      setState(
        () => _hasil =
            '${r['masuk']} masuk, ${r['kemungkinan_ganda']} ditandai kemungkinan ganda, ${gagal.length} gagal.'
            '${gagal.isEmpty ? '' : '\n${gagal.map((g) => 'Baris ${g['baris']}: ${g['galat']}').join('\n')}'}',
      );
    } catch (e) {
      setState(() => _hasil = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Impor data petani lama'),
    content: SizedBox(
      width: 620,
      child: FutureBuilder(
        future: _pilihan,
        builder: (context, s) {
          if (!s.hasData) return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
          final (wil, peng) = s.data!;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Tempel dari Excel/CSV, satu petani per baris: nama; desa; no HP; komoditas (cengkeh/pala); luas ha. '
                'Persetujuan petani impor dicatat "kertas" (formulir dikumpulkan saat impor) dan kodenya diberikan server.',
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('teksImpor'),
                controller: _teks,
                maxLines: 8,
                decoration: const InputDecoration(hintText: 'Maria Tuhumury; Hila; 081234567890; cengkeh; 1,5'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Wilayah'),
                      items: [for (final w in wil) DropdownMenuItem(value: (w['id'] as num).toInt(), child: Text('${w['kecamatan']}'))],
                      onChanged: (v) => setState(() => _wilayah = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Pengumpul penanggung jawab'),
                      items: [
                        for (final u in peng.where((u) => _wilayah == null || (u['wilayah_id'] as num?)?.toInt() == _wilayah))
                          DropdownMenuItem(value: '${u['id']}', child: Text('${u['nama']}')),
                      ],
                      onChanged: (v) => setState(() => _pengumpul = v),
                    ),
                  ),
                ],
              ),
              if (_hasil != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_hasil!, key: const Key('hasilImpor')),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, _hasil != null), child: const Text('Tutup')),
      FilledButton(onPressed: _impor, child: const Text('Impor')),
    ],
  );
}

// ---------------------------------------------------------------- Transaksi
class HalamanTransaksi extends StatelessWidget {
  const HalamanTransaksi({super.key, required this.sesi});
  final SesiWeb sesi;

  static const _tanda = {
    'berat_besar': 'berat > 500 kg',
    'harga_kedaluwarsa': 'harga kedaluwarsa',
    'harga_bukan_versi_berlaku': 'bukan versi harga berlaku',
    'jam_mencurigakan': 'jam HP janggal',
    'nota_kertas': null,
    'pengecualian': 'pengecualian manajer',
  };

  Future<void> _fotoNota(BuildContext context, Map<String, dynamic> t) async {
    try {
      final mentah = await sesi.api.rpc('foto_nota', {'p_transaksi': t['id']}) as String?;
      if (!context.mounted) return;
      if (mentah == null) return pesan(context, 'Foto nota tidak ditemukan.');
      await showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          key: const Key('dialogFotoNota'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(padding: const EdgeInsets.all(12), child: Text('Nota ${t['no_nota']} · struk ${t['kode_struk']}')),
              Flexible(child: InteractiveViewer(child: Image.memory(base64Decode(mentah.replaceAll(RegExp(r'\s'), ''))))),
            ],
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('daftar_transaksi', {'p_dari': null, 'p_sampai': null, 'p_wilayah': null}),
    isi: (context, data, ulang) {
      final d = baris(data);
      final total = d.fold<int>(0, (s, t) => s + (t['total'] as num).toInt());
      final berat = d.fold<int>(0, (s, t) => s + (t['berat_gram'] as num).toInt());
      final kertas = d.where((t) => t['sumber'] == 'kertas').toList();
      return Halaman(
        judul: 'Transaksi pembelian',
        keterangan:
            '${d.length} transaksi · ${kg(berat)} · ${rp(total)} (nilai berlaku setelah koreksi disetujui)'
            '${kertas.isEmpty ? '' : ' · ${kertas.length} dari nota kertas (${rp(kertas.fold<int>(0, (s, t) => s + (t['total'] as num).toInt()))})'}',
        aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
        isi: Tabel(
          ekspor: EksporCsv(
            sesi.api,
            'transaksi',
            kepala: const [
              'Waktu',
              'Waktu server',
              'Struk',
              'Wilayah',
              'Pengumpul',
              'Petani',
              'Kode petani',
              'Komoditas',
              'Kelas',
              'Berat (gram)',
              'Harga/kg (Rp)',
              'Total (Rp)',
              'Sumber',
              'No. nota',
              'Dikoreksi',
              'Diterima gudang',
              'Tanda',
            ],
            baris: [
              for (final t in d)
                [
                  formatWaktu(t['waktu']),
                  formatWaktu(t['waktu_server']),
                  t['kode_struk'],
                  t['wilayah_id'],
                  t['pengumpul'],
                  t['petani'],
                  t['petani_kode'],
                  t['komoditas'],
                  t['kelas'],
                  t['berat_gram'],
                  t['harga_per_kg'],
                  t['total'],
                  t['sumber'],
                  t['no_nota'],
                  t['dikoreksi'] == true ? 'ya' : 'tidak',
                  t['diterima_gudang'] == true ? 'ya' : 'tidak',
                  (t['tanda'] as List? ?? const []).join(' '),
                ],
            ],
          ),
          kolom: const ['Waktu', 'Struk', 'Pengumpul', 'Petani', 'Komoditas', 'Berat', 'Harga/kg', 'Total', 'Catatan'],
          baris: [
            for (final t in d)
              [
                Text(formatWaktu(t['waktu'])),
                Text('${t['kode_struk']}'),
                Text('${t['pengumpul']}'),
                Text('${t['petani']}'),
                Text('${_kom(t['komoditas'])} ${t['kelas']}'),
                Text(kg(t['berat_gram'])),
                Text(rp(t['harga_per_kg'])),
                Text(rp(t['total']), style: const TextStyle(fontWeight: FontWeight.w600)),
                Wrap(
                  children: [
                    if (t['dikoreksi'] == true) const Lencana('dikoreksi'),
                    if (t['diterima_gudang'] == true) const Lencana('di gudang'),
                    if (t['sumber'] == 'kertas')
                      InkWell(
                        key: Key('fotoNota_${t['kode_struk']}'),
                        onTap: () => _fotoNota(context, t),
                        child: Lencana('nota kertas ${t['no_nota'] ?? ''} · foto', latar: Warna.kuning, warna: Warna.kuningTua),
                      )
                    else if (t['no_nota'] != null)
                      Lencana('nota ${t['no_nota']}'),
                    for (final x in (t['tanda'] as List? ?? const []))
                      if (_tanda['$x'] != null || !_tanda.containsKey('$x')) Lencana(_tanda['$x'] ?? '$x', latar: lencanaKuning.$1, warna: lencanaKuning.$2),
                  ],
                ),
              ],
          ],
        ),
      );
    },
  );
}

// ---------------------------------------------------------------- Stok & opname
class HalamanStok extends StatelessWidget {
  const HalamanStok({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () async => (
      await sesi.api.rpc('lihat_stok', {'p_wilayah': null}),
      await sesi.api.rpc('daftar_opname', {'p_status': null}),
      await sesi.api.rpc('daftar_mutasi', {'p_wilayah': null, 'p_batas': 500}),
    ),
    isi: (context, data, ulang) {
      final (st, op, mu) = data as (dynamic, dynamic, dynamic);
      final stok = baris(st), opname = baris(op), mutasi = baris(mu);
      return Halaman(
        judul: 'Stok & opname',
        keterangan: 'Stok dihitung dari mutasi. Opname dan saldo awal dari gudang terkunci setelah ditandatangani keuangan.',
        aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
        isi: ListView(
          children: [
            SizedBox(
              height: 260,
              child: Tabel(
                ekspor: EksporCsv(
                  sesi.api,
                  'stok',
                  kepala: const ['Gudang', 'Komoditas', 'Kelas', 'Stok (gram)'],
                  baris: [
                    for (final s in stok) [s['gudang'], s['komoditas'], s['kelas'], s['berat_gram']],
                  ],
                ),
                kolom: const ['Gudang', 'Komoditas', 'Kelas', 'Stok'],
                baris: [
                  for (final s in stok) [Text('${s['gudang']}'), Text(_kom(s['komoditas'])), Text('${s['kelas']}'), Text(kg(s['berat_gram']))],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: Text('Opname & saldo awal', style: Theme.of(context).textTheme.titleMedium)),
                TombolEkspor(
                  EksporCsv(
                    sesi.api,
                    'opname',
                    kepala: const [
                      'Gudang',
                      'Jenis',
                      'Periode',
                      'Komoditas',
                      'Kelas',
                      'Fisik (gram)',
                      'Sistem (gram)',
                      'Alasan selisih',
                      'Dicatat oleh',
                      'Status',
                      'TTD keuangan',
                    ],
                    baris: [
                      for (final o in opname)
                        for (final b in (o['baris'] as List).cast<Map>())
                          [
                            o['gudang'],
                            o['mode'],
                            o['periode'],
                            b['komoditas'],
                            b['kelas'],
                            b['fisik_gram'],
                            b['sistem_gram'],
                            b['alasan'],
                            o['dicatat_oleh'],
                            o['status'],
                            o['ttd_keuangan'],
                          ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (opname.isEmpty) const Text('Belum ada opname.', style: TextStyle(color: Warna.abu)),
            for (final o in opname)
              Card(
                child: ListTile(
                  title: Text(
                    '${o['gudang']} · ${o['mode'] == 'saldo_awal' ? 'Saldo awal' : 'Opname'} ${formatTanggal(o['periode'])} · oleh ${o['dicatat_oleh']}',
                  ),
                  subtitle: Text(
                    [
                      for (final b in (o['baris'] as List).cast<Map>())
                        '${_kom(b['komoditas'])} ${b['kelas']}: fisik ${kg(b['fisik_gram'])}'
                            '${o['mode'] == 'saldo_awal' ? '' : ' · sistem ${kg(b['sistem_gram'])} · selisih ${kg(((b['fisik_gram'] as num) - (b['sistem_gram'] as num)).abs())}${b['alasan'] == null ? '' : ' (${b['alasan']})'}'}',
                    ].join('\n'),
                  ),
                  trailing: o['status'] == 'terkunci'
                      ? Lencana('Terkunci · ${o['ttd_keuangan']}')
                      : sesi.punya('opname.ttd_keuangan')
                      ? FilledButton(
                          key: Key('ttd_${o['id']}'),
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (d) => AlertDialog(
                                title: const Text('Tanda tangani & kunci?'),
                                content: const Text('Selisih akan dibukukan sebagai penyesuaian stok. Tidak bisa diubah setelah dikunci.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Batal')),
                                  FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Tanda tangani')),
                                ],
                              ),
                            );
                            if (ok == true &&
                                context.mounted &&
                                await jalankan(context, () => sesi.api.rpc('ttd_opname', {'p_id': o['id']}), berhasil: 'Opname dikunci.')) {
                              ulang();
                            }
                          },
                          child: const Text('Tanda tangani'),
                        )
                      : Lencana('Menunggu TTD keuangan', latar: lencanaKuning.$1, warna: lencanaKuning.$2),
                ),
              ),
            const SizedBox(height: 16),
            Text('Riwayat keluar-masuk (kartu stok)', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text('Stok = saldo awal + masuk − keluar ± penyesuaian opname. 500 mutasi terakhir.', style: TextStyle(color: Warna.abu)),
            const SizedBox(height: 8),
            if (mutasi.isEmpty)
              const Text(
                'Belum ada mutasi.',
                key: Key('mutasiKosong'),
                style: TextStyle(color: Warna.abu),
              )
            else
              SizedBox(
                key: const Key('tabelMutasi'),
                height: 360,
                child: Tabel(
                  ekspor: EksporCsv(
                    sesi.api,
                    'mutasi_stok',
                    kepala: const ['Waktu', 'Gudang', 'Jenis', 'Komoditas', 'Kelas', 'Berat (gram, + masuk / − keluar)', 'Keterangan', 'Dicatat oleh'],
                    baris: [
                      for (final m in mutasi)
                        [formatWaktu(m['waktu']), m['gudang'], m['jenis'], m['komoditas'], m['kelas'], m['berat_gram'], m['keterangan'], m['dicatat_oleh']],
                    ],
                  ),
                  kolom: const ['Waktu', 'Gudang', 'Jenis', 'Komoditas', 'Kelas', 'Berat', 'Keterangan', 'Dicatat'],
                  baris: [
                    for (final m in mutasi)
                      [
                        Text(formatWaktu(m['waktu'])),
                        Text('${m['gudang']}'),
                        Text(_jenisMutasi('${m['jenis']}')),
                        Text(_kom(m['komoditas'])),
                        Text('${m['kelas']}'),
                        Text(
                          '${(m['berat_gram'] as num) < 0 ? '−' : '+'}${kg((m['berat_gram'] as num).abs())}',
                          style: TextStyle(fontWeight: FontWeight.w600, color: (m['berat_gram'] as num) < 0 ? Warna.merah : Warna.teal),
                        ),
                        Text('${m['keterangan'] ?? '-'}'),
                        Text('${m['dicatat_oleh'] ?? '-'}'),
                      ],
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

String _jenisMutasi(String j) => switch (j) {
  'saldo_awal' => 'Saldo awal',
  'masuk' => 'Masuk',
  'keluar' => 'Keluar',
  _ => 'Penyesuaian',
};

// ---------------------------------------------------------------- Audit
class HalamanAudit extends StatelessWidget {
  const HalamanAudit({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () async => (await sesi.api.rpc('baca_audit', {'p_batas': 100, 'p_sebelum_id': null}), await sesi.api.rpc('verifikasi_audit')),
    isi: (context, data, ulang) {
      final (a, v) = data as (dynamic, dynamic);
      final utuh = (v as Map)['utuh'] == true;
      return Halaman(
        judul: 'Jejak audit',
        keterangan:
            'Setiap tindakan tercatat berantai (hash). Perubahan diam-diam akan terdeteksi. '
            '${keteranganCakupanAudit(sesi.profil?.peran ?? const [])}',
        aksi: [
          utuh
              ? Lencana('Rantai utuh · ${v['jumlah']} catatan')
              : Lencana('RANTAI RUSAK di #${v['id_rusak_pertama']}', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
          OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang')),
        ],
        isi: Tabel(
          ekspor: EksporCsv(
            sesi.api,
            'audit',
            kepala: const ['#', 'Waktu', 'Pelaku', 'Izin', 'Aksi', 'Objek', 'ID objek', 'Alasan'],
            baris: [
              for (final x in baris(a))
                [x['id'], formatWaktu(x['waktu']), x['nama_pelaku'] ?? 'sistem', x['izin'], x['aksi'], x['objek'], x['objek_id'], x['alasan']],
            ],
          ),
          kolom: const ['#', 'Waktu', 'Pelaku', 'Izin', 'Aksi', 'Objek', 'Alasan'],
          baris: [
            for (final x in baris(a))
              [
                Text('${x['id']}'),
                Text(formatWaktu(x['waktu'])),
                Text('${x['nama_pelaku'] ?? 'sistem'}'),
                Text('${x['izin'] ?? '-'}'),
                Text('${x['aksi']}'),
                Text('${x['objek']}'),
                Text('${x['alasan'] ?? '-'}'),
              ],
          ],
        ),
      );
    },
  );
}
