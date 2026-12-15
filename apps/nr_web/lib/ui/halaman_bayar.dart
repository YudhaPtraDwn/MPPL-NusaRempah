import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart';
import '../csv.dart';
import '../peramban/peramban.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

String _tglIni() => DateTime.now().toIso8601String().substring(0, 10);

const _labelHasil = {
  'cocok': 'Cocok — lunas',
  'jumlah_beda': 'Tidak cocok: jumlah beda',
  'kode_tidak_ditemukan': 'Tidak cocok: kode bayar tidak ada',
  'sudah_dibayar': 'Sudah lunas sebelumnya',
  'bayar_dibatalkan': 'Pembayaran sudah dibatalkan',
  'bukan_transfer': 'Bukan pembayaran transfer',
  'sudah_diimpor': 'Baris ini sudah pernah diimpor',
  'baris_tidak_valid': 'Baris tidak terbaca',
};

// ---------------------------------------------------------------- Pembayaran petani (F5, F6)
class HalamanPembayaran extends StatefulWidget {
  const HalamanPembayaran({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanPembayaran> createState() => _HalamanPembayaranState();
}

class _HalamanPembayaranState extends State<HalamanPembayaran> {
  final _pilih = <String>{};

  SesiWeb get sesi => widget.sesi;

  Future<void> _jadwalkan(BuildContext context, String cara, VoidCallback ulang) async {
    final catatan = await mintaAlasan(
      context,
      judul: cara == 'transfer' ? 'Jadwalkan transfer ${_pilih.length} transaksi?' : 'Jadwalkan bayar tunai lewat pengumpul?',
      isi: cara == 'transfer'
          ? 'Satu pembayaran per petani. Kode bayar dipakai sebagai berita transfer supaya mutasi bank bisa dicocokkan otomatis.'
          : 'Uang diserahkan ke pengumpul pencatat transaksi; lunas setelah pengumpul mengonfirmasi serah terima di HP.',
      tombol: 'Jadwalkan',
    );
    if (catatan == null || !context.mounted) return;
    final ok = await jalankan(
      context,
      () => sesi.api.rpc('jadwalkan_bayar', {'p_transaksi': _pilih.toList(), 'p_cara': cara, 'p_tanggal': _tglIni(), 'p_catatan': catatan}),
      berhasil: 'Pembayaran dijadwalkan.',
    );
    if (ok) {
      _pilih.clear();
      ulang();
    }
  }

  Future<void> _ekspor(BuildContext context) async {
    try {
      final r = baris(await sesi.api.rpc('ekspor_daftar_bayar'));
      if (r.isEmpty) {
        if (context.mounted) pesan(context, 'Tidak ada transfer yang dijadwalkan.');
        return;
      }
      unduhTeks(
        'daftar-bayar-${_tglIni()}.csv',
        keCsv(
          ['Kode bayar (berita transfer)', 'Petani', 'Bank', 'No. rekening', 'Atas nama', 'Jumlah', 'Tanggal jadwal'],
          [
            for (final x in r) [x['kode'], x['petani'], x['bank'], x['nomor_rekening'], x['atas_nama'], x['jumlah'], x['tanggal_jadwal']],
          ],
        ),
      );
      if (context.mounted) pesan(context, '${r.length} baris diekspor. Unduhan tercatat di jejak audit.');
    } catch (e) {
      if (context.mounted) pesan(context, pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bolehKoreksi = sesi.punya('koreksi.setujui_dibayar');
    return MuatData(
      muat: () async => (
        await sesi.api.rpc('ringkasan_bayar', {'p_hari': 30}),
        await sesi.api.rpc('daftar_tagihan', {'p_wilayah': null}),
        await sesi.api.rpc('daftar_bayar', {'p_status': null, 'p_batas': 500}),
        bolehKoreksi ? await sesi.api.rpc('daftar_koreksi_dibayar') : const [],
      ),
      isi: (context, data, ulang) {
        final (rg, tg, by, ko) = data as (dynamic, dynamic, dynamic, dynamic);
        final r = Map<String, dynamic>.from(rg as Map);
        final tagihan = baris(tg), semua = baris(by), koreksi = baris(ko);
        final jadwal = semua.where((b) => b['status'] == 'dijadwalkan').toList();
        final riwayat = semua.where((b) => b['status'] != 'dijadwalkan').toList();
        final lebih = baris(r['lebih_bayar']);
        _pilih.retainAll(tagihan.map((t) => '${t['transaksi_id']}'));
        final rata = r['rata_hari_bayar'] == null ? null : double.tryParse('${r['rata_hari_bayar']}');
        return Halaman(
          judul: 'Pembayaran petani',
          keterangan: 'Petani dibayar sesuai struk. Transfer lunas dari impor mutasi bank atau ditandai manual; tunai lunas setelah pengumpul konfirmasi.',
          aksi: [
            OutlinedButton.icon(
              key: const Key('imporMutasi'),
              onPressed: () async {
                if (await showDialog<bool>(
                      context: context,
                      builder: (_) => DialogImporMutasi(sesi: sesi),
                    ) ==
                    true) {
                  ulang();
                }
              },
              icon: const Icon(Icons.upload_file),
              label: const Text('Impor mutasi bank'),
            ),
            FilledButton.icon(
              key: const Key('eksporBayar'),
              onPressed: () => _ekspor(context),
              icon: const Icon(Icons.download),
              label: const Text('Ekspor daftar bayar'),
            ),
          ],
          isi: ListView(
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _Angka(
                    'Rata-rata hari bayar (30 hari)',
                    rata == null ? '-' : '${rata.toStringAsFixed(1).replaceAll('.', ',')} hari',
                    catatan: 'Target ≤ 8 hari',
                    peringatan: rata != null && rata > 8,
                  ),
                  _Angka('Tagihan belum dijadwalkan', rp(r['tagihan_belum'])),
                  _Angka('Sedang dijadwalkan', rp(r['dijadwalkan'])),
                  _Angka('Belum lunas > 8 hari', '${r['lewat_8_hari']} transaksi', peringatan: (r['lewat_8_hari'] as num) > 0),
                ],
              ),
              if (koreksi.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Koreksi transaksi yang sudah dibayar', style: Theme.of(context).textTheme.titleMedium),
                const Text(
                  'Sudah disetujui admin; berlaku setelah keuangan setuju. Selisihnya muncul sebagai tagihan atau lebih bayar.',
                  style: TextStyle(color: Warna.abu),
                ),
                for (final k in koreksi) _KartuKoreksiDibayar(sesi: sesi, k: k, ulang: ulang),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(child: Text('Tagihan belum dijadwalkan (${tagihan.length})', style: Theme.of(context).textTheme.titleMedium)),
                  OutlinedButton(
                    key: const Key('jadwalTunai'),
                    onPressed: _pilih.isEmpty ? null : () => _jadwalkan(context, 'tunai', ulang),
                    child: const Text('Bayar tunai lewat pengumpul'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('jadwalTransfer'),
                    onPressed: _pilih.isEmpty ? null : () => _jadwalkan(context, 'transfer', ulang),
                    child: Text('Jadwalkan transfer (${_pilih.length})'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 300,
                child: Tabel(
                  kosong: 'Semua tagihan sudah dijadwalkan atau lunas.',
                  ekspor: EksporCsv(
                    sesi.api,
                    'tagihan',
                    kepala: const [
                      'Struk',
                      'Tanggal',
                      'Petani',
                      'Pengumpul',
                      'Total (Rp)',
                      'Terbayar (Rp)',
                      'Sisa (Rp)',
                      'Umur (hari)',
                      'Rekening ada',
                      'Dikoreksi',
                    ],
                    baris: [
                      for (final t in tagihan)
                        [
                          t['kode_struk'],
                          formatTanggal(t['waktu']),
                          t['petani'],
                          t['pengumpul'],
                          t['total'],
                          t['terbayar'],
                          t['sisa'],
                          t['umur_hari'],
                          t['rekening_ada'] == true ? 'ya' : 'tidak',
                          t['dikoreksi'] == true ? 'ya' : 'tidak',
                        ],
                    ],
                  ),
                  kolom: const ['', 'Struk', 'Tanggal', 'Petani', 'Pengumpul', 'Sisa', 'Umur', 'Rekening'],
                  baris: [
                    for (final t in tagihan)
                      [
                        Checkbox(
                          key: Key('pilih_${t['kode_struk']}'),
                          value: _pilih.contains('${t['transaksi_id']}'),
                          onChanged: (v) => setState(() => v == true ? _pilih.add('${t['transaksi_id']}') : _pilih.remove('${t['transaksi_id']}')),
                        ),
                        Text('${t['kode_struk']}${t['dikoreksi'] == true ? ' (dikoreksi)' : ''}'),
                        Text(formatTanggal(t['waktu'])),
                        Text('${t['petani']}'),
                        Text('${t['pengumpul']}'),
                        Text(rp(t['sisa'])),
                        Text('${t['umur_hari']} hari', style: TextStyle(color: (t['umur_hari'] as num) > 8 ? Warna.merah : null)),
                        t['rekening_ada'] == true ? const Text('Ada') : const Lencana('Belum ada', latar: Warna.kuning, warna: Warna.kuningTua),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Text('Dijadwalkan (${jadwal.length})', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SizedBox(
                height: 280,
                child: Tabel(
                  kosong: 'Tidak ada pembayaran yang menunggu.',
                  ekspor: EksporCsv(
                    sesi.api,
                    'pembayaran',
                    kepala: const ['Kode bayar', 'Petani', 'Cara', 'Pengumpul (tunai)', 'Jumlah (Rp)', 'Jadwal', 'Struk', 'Status'],
                    baris: [
                      for (final b in jadwal)
                        [
                          b['kode'],
                          b['petani'],
                          b['cara'],
                          b['cara'] == 'tunai' ? b['pengumpul'] : null,
                          b['jumlah'],
                          b['tanggal_jadwal'],
                          (b['struk'] as List).join(' '),
                          'dijadwalkan',
                        ],
                    ],
                  ),
                  kolom: const ['Kode', 'Petani', 'Cara', 'Jumlah', 'Jadwal', 'Struk', ''],
                  baris: [
                    for (final b in jadwal)
                      [
                        SelectableText('${b['kode']}'),
                        Text('${b['petani']}'),
                        Text(b['cara'] == 'tunai' ? 'Tunai via ${b['pengumpul']}' : 'Transfer'),
                        Text(rp(b['jumlah'])),
                        Text(formatTanggal(b['tanggal_jadwal'])),
                        Text((b['struk'] as List).join(', ')),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (b['cara'] == 'transfer')
                              TextButton(
                                key: Key('lunas_${b['kode']}'),
                                onPressed: () async {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (_) => _DialogLunas(sesi: sesi, b: b),
                                  );
                                  if (ok == true) ulang();
                                },
                                child: const Text('Tandai lunas'),
                              ),
                            TextButton(
                              key: Key('batalBayar_${b['kode']}'),
                              onPressed: () async {
                                final al = await mintaAlasan(context, judul: 'Batalkan pembayaran ${b['kode']}?', tombol: 'Batalkan');
                                if (al == null || !context.mounted) return;
                                if (await jalankan(
                                  context,
                                  () => sesi.api.rpc('batalkan_bayar', {'p_bayar': b['id'], 'p_alasan': al}),
                                  berhasil: 'Dibatalkan.',
                                )) {
                                  ulang();
                                }
                              },
                              child: const Text('Batalkan'),
                            ),
                          ],
                        ),
                      ],
                  ],
                ),
              ),
              if (lebih.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Lebih bayar setelah koreksi', style: Theme.of(context).textTheme.titleMedium),
                const Text('Diperhitungkan pada pembayaran berikutnya ke petani yang sama.', style: TextStyle(color: Warna.abu)),
                for (final x in lebih)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.warning_amber, color: Warna.kuningTua),
                      title: Text('${x['petani']} · struk ${x['kode_struk']}'),
                      subtitle: Text('Nilai berlaku ${rp(x['total'])}, sudah dibayar ${rp(x['terbayar'])}'),
                      trailing: Text('+${rp(x['selisih'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
              ],
              const SizedBox(height: 20),
              Text('Riwayat pembayaran', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SizedBox(
                height: 300,
                child: Tabel(
                  ekspor: EksporCsv(
                    sesi.api,
                    'pembayaran',
                    kepala: const ['Kode bayar', 'Petani', 'Cara', 'Jumlah (Rp)', 'Status', 'Waktu lunas', 'Sumber lunas', 'Rujukan'],
                    baris: [
                      for (final b in riwayat)
                        [b['kode'], b['petani'], b['cara'], b['jumlah'], b['status'], formatWaktu(b['dibayar_pada']), b['sumber_lunas'], b['rujukan']],
                    ],
                  ),
                  kolom: const ['Kode', 'Petani', 'Cara', 'Jumlah', 'Status', 'Lunas', 'Sumber', 'Rujukan'],
                  baris: [
                    for (final b in riwayat)
                      [
                        Text('${b['kode']}'),
                        Text('${b['petani']}'),
                        Text(b['cara'] == 'tunai' ? 'Tunai' : 'Transfer'),
                        Text(rp(b['jumlah'])),
                        b['status'] == 'dibayar' ? const Lencana('Lunas') : const Lencana('Batal', latar: Warna.merahMuda, warna: Warna.merah),
                        Text(formatWaktu(b['dibayar_pada'])),
                        Text(switch (b['sumber_lunas']) {
                          'impor' => 'Mutasi bank',
                          'hp' => 'Konfirmasi pengumpul',
                          'manual' => 'Manual',
                          _ => '-',
                        }),
                        Text('${b['rujukan'] ?? '-'}'),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}

class _Angka extends StatelessWidget {
  const _Angka(this.judul, this.nilai, {this.catatan, this.peringatan = false});
  final String judul, nilai;
  final String? catatan;
  final bool peringatan;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 230,
    child: Card(
      color: peringatan ? Warna.kuning : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(judul, style: const TextStyle(color: Warna.abu)),
            const SizedBox(height: 4),
            Text(nilai, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            if (catatan != null) Text(catatan!, style: const TextStyle(fontSize: 12, color: Warna.abu)),
          ],
        ),
      ),
    ),
  );
}

class _KartuKoreksiDibayar extends StatelessWidget {
  const _KartuKoreksiDibayar({required this.sesi, required this.k, required this.ulang});
  final SesiWeb sesi;
  final Map<String, dynamic> k;
  final VoidCallback ulang;

  Future<void> _putus(BuildContext context, bool setuju) async {
    final al = await mintaAlasan(context, judul: setuju ? 'Setujui koreksi?' : 'Tolak koreksi?', tombol: setuju ? 'Setujui' : 'Tolak');
    if (al == null || !context.mounted) return;
    if (await jalankan(
      context,
      () => sesi.api.rpc('putuskan_koreksi_dibayar', {'p_id': k['id'], 'p_setuju': setuju, 'p_alasan': al}),
      berhasil: setuju ? 'Disetujui. Selisih masuk tagihan / lebih bayar.' : 'Ditolak.',
    )) {
      ulang();
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    key: Key('koreksiDibayar_${k['kode_struk']}'),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Struk ${k['kode_struk']} · ${k['petani']} · ${k['jenis']}', style: const TextStyle(fontWeight: FontWeight.w700)),
          Text('Diajukan ${k['pengaju']}: ${k['keterangan']}'),
          Text('Disetujui admin ${k['disetujui_admin']}: ${k['alasan_admin']}'),
          Text('Nilai sekarang ${rp(k['total_lama'])}, sudah dibayar ${rp(k['terbayar'])} · baru: ${jsonEncode(k['nilai_baru'])}'),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              if (k['ada_foto'] == true)
                TextButton.icon(
                  onPressed: () async {
                    try {
                      final b64 = '${await sesi.api.rpc('foto_bukti_koreksi_dibayar', {'p_id': k['id']})}'.replaceAll(RegExp(r'\s'), '');
                      if (!context.mounted) return;
                      await showDialog<void>(
                        context: context,
                        builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(base64Decode(b64)))),
                      );
                    } catch (e) {
                      if (context.mounted) pesan(context, pesanGalat(e));
                    }
                  },
                  icon: const Icon(Icons.photo_outlined),
                  label: const Text('Lihat foto bukti'),
                ),
              OutlinedButton(onPressed: () => _putus(context, false), child: const Text('Tolak')),
              FilledButton(key: Key('setujuiDibayar_${k['kode_struk']}'), onPressed: () => _putus(context, true), child: const Text('Setujui')),
            ],
          ),
        ],
      ),
    ),
  );
}

class _DialogLunas extends StatefulWidget {
  const _DialogLunas({required this.sesi, required this.b});
  final SesiWeb sesi;
  final Map<String, dynamic> b;

  @override
  State<_DialogLunas> createState() => _DialogLunasState();
}

class _DialogLunasState extends State<_DialogLunas> {
  final _ruj = TextEditingController(), _alasan = TextEditingController();
  String? _galat;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Tandai lunas ${widget.b['kode']}'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${widget.b['petani']} · ${rp(widget.b['jumlah'])}. Pakai bila bank tidak menyediakan berkas mutasi.'),
          TextField(
            key: const Key('rujukanLunas'),
            controller: _ruj,
            decoration: const InputDecoration(labelText: 'No. referensi transfer'),
          ),
          TextField(
            key: const Key('alasanLunas'),
            controller: _alasan,
            decoration: const InputDecoration(labelText: 'Alasan'),
          ),
          if (_galat != null) Text(_galat!, style: const TextStyle(color: Warna.merah)),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(
        key: const Key('simpanLunas'),
        onPressed: () async {
          try {
            await widget.sesi.api.rpc('tandai_dibayar', {'p_bayar': widget.b['id'], 'p_rujukan': _ruj.text.trim(), 'p_alasan': _alasan.text.trim()});
            if (context.mounted) Navigator.pop(context, true);
          } on GalatApi catch (e) {
            setState(() => _galat = pesanGalat(e));
          }
        },
        child: const Text('Simpan'),
      ),
    ],
  );
}

class DialogImporMutasi extends StatefulWidget {
  const DialogImporMutasi({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<DialogImporMutasi> createState() => _DialogImporMutasiState();
}

class _DialogImporMutasiState extends State<DialogImporMutasi> {
  final _teks = TextEditingController();
  List<Map<String, dynamic>>? _hasil;
  String? _galat;
  bool _sibuk = false;

  Future<void> _impor() async {
    final b = bacaMutasiBank(_teks.text);
    if (b.baris.isEmpty) return setState(() => _galat = 'Tidak ada baris mutasi yang terbaca. Kolom: tanggal; keterangan; jumlah; referensi.');
    setState(() => _sibuk = true);
    try {
      final r = baris(await widget.sesi.api.rpc('impor_mutasi_bank', {'p_baris': b.baris}));
      setState(() {
        _hasil = r;
        _galat = b.dilewati > 0 ? '${b.dilewati} baris dilewati (bukan mutasi: judul, saldo, atau kosong).' : null;
      });
    } on GalatApi catch (e) {
      setState(() => _galat = pesanGalat(e));
    } finally {
      if (mounted) setState(() => _sibuk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _hasil;
    final cocok = h?.where((x) => x['hasil'] == 'cocok').length ?? 0;
    return AlertDialog(
      title: const Text('Impor mutasi bank'),
      content: SizedBox(
        width: 720,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (h == null) ...[
              const Text(
                'Unduh mutasi rekening koperasi dari internet banking (CSV), lalu pilih berkasnya atau tempel isinya. '
                'Baris yang keterangannya memuat kode bayar (NR……) dan jumlahnya sama akan ditandai lunas.',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('pilihCsvMutasi'),
                onPressed: () async {
                  final t = await pilihBerkasTeks();
                  if (t != null) setState(() => _teks.text = t);
                },
                icon: const Icon(Icons.attach_file),
                label: const Text('Pilih berkas CSV'),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('teksMutasi'),
                controller: _teks,
                maxLines: 8,
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Tanggal;Keterangan;Jumlah;Referensi'),
              ),
            ] else ...[
              Text(
                '$cocok dari ${h.length} baris cocok dan ditandai lunas.',
                key: const Key('ringkasImpor'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 320,
                child: Tabel(
                  ekspor: EksporCsv(
                    widget.sesi.api,
                    'hasil_impor_mutasi',
                    kepala: const ['Baris', 'Tanggal', 'Keterangan', 'Jumlah (Rp)', 'Hasil', 'Petani'],
                    baris: [
                      for (final x in h) [x['baris'], x['tanggal'], x['keterangan'], x['jumlah'], _labelHasil['${x['hasil']}'] ?? x['hasil'], x['petani']],
                    ],
                  ),
                  kolom: const ['#', 'Tanggal', 'Keterangan', 'Jumlah', 'Hasil', 'Petani'],
                  baris: [
                    for (final x in h)
                      [
                        Text('${x['baris']}'),
                        Text('${x['tanggal'] ?? '-'}'),
                        Text('${x['keterangan'] ?? ''}'),
                        Text(x['jumlah'] == null ? '-' : rp(x['jumlah'])),
                        x['hasil'] == 'cocok'
                            ? const Lencana('Cocok — lunas')
                            : Lencana(_labelHasil['${x['hasil']}'] ?? '${x['hasil']}', latar: Warna.kuning, warna: Warna.kuningTua),
                        Text('${x['petani'] ?? '-'}'),
                      ],
                  ],
                ),
              ),
            ],
            if (_galat != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_galat!, style: const TextStyle(color: Warna.kuningTua)),
              ),
          ],
        ),
      ),
      actions: [
        if (h == null) ...[
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(key: const Key('jalankanImpor'), onPressed: _sibuk ? null : _impor, child: const Text('Impor & cocokkan')),
        ] else
          FilledButton(key: const Key('selesaiImpor'), onPressed: () => Navigator.pop(context, true), child: const Text('Selesai')),
      ],
    );
  }
}

// ---------------------------------------------------------------- Fee pengumpul (P2)
class HalamanFee extends StatelessWidget {
  const HalamanFee({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('daftar_fee'),
    isi: (context, data, ulang) {
      final d = baris(data);
      return Halaman(
        judul: 'Fee pengumpul',
        keterangan: 'Fee dari berat yang diterima gudang. Selisih timbang di atas batas ditahan sampai diperiksa. Dibayar mingguan.',
        isi: Tabel(
          kosong: 'Belum ada transaksi.',
          ekspor: EksporCsv(
            sesi.api,
            'fee',
            kepala: const [
              'Pengumpul',
              'Siap dibayar (Rp)',
              'Transaksi siap',
              'Ditahan (Rp)',
              'Transaksi ditahan',
              'Menyusul (Rp)',
              'Transaksi menyusul',
              'Sudah dibayar (Rp)',
              'Terakhir dibayar',
            ],
            baris: [
              for (final f in d)
                [f['pengumpul'], f['siap'], f['n_siap'], f['ditahan'], f['n_ditahan'], f['menyusul'], f['n_menyusul'], f['dibayar'], f['terakhir_dibayar']],
            ],
          ),
          kolom: const ['Pengumpul', 'Siap dibayar', 'Ditahan', 'Menyusul ±', 'Sudah dibayar', ''],
          baris: [
            for (final f in d)
              [
                Text('${f['pengumpul']}'),
                Text('${rp(f['siap'])} (${f['n_siap']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${rp(f['ditahan'])} (${f['n_ditahan']})', style: TextStyle(color: (f['n_ditahan'] as num) > 0 ? Warna.kuningTua : null)),
                Text('${rp(f['menyusul'])} (${f['n_menyusul']})'),
                Text(f['terakhir_dibayar'] == null ? rp(f['dibayar']) : '${rp(f['dibayar'])} · ${formatTanggal(f['terakhir_dibayar'])}'),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      key: Key('rinciFee_${f['pengumpul']}'),
                      onPressed: () async {
                        await showDialog<void>(
                          context: context,
                          builder: (_) => _DialogRinciFee(sesi: sesi, f: f),
                        );
                        ulang();
                      },
                      child: const Text('Rincian'),
                    ),
                    FilledButton(
                      key: Key('bayarFee_${f['pengumpul']}'),
                      onPressed: (f['siap'] as num) <= 0
                          ? null
                          : () async {
                              final al = await mintaAlasan(
                                context,
                                judul: 'Bayar fee ${f['pengumpul']} ${rp(f['siap'])}?',
                                isi: 'Isi nomor referensi transfer / bukti kas sebagai alasan.',
                                tombol: 'Bayar',
                              );
                              if (al == null || !context.mounted) return;
                              if (await jalankan(
                                context,
                                () => sesi.api.rpc('bayar_fee', {'p_pengumpul': f['pengumpul_id'], 'p_rujukan': al, 'p_alasan': al}),
                                berhasil: 'Fee dicatat terbayar.',
                              )) {
                                ulang();
                              }
                            },
                      child: const Text('Bayar'),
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

class _DialogRinciFee extends StatefulWidget {
  const _DialogRinciFee({required this.sesi, required this.f});
  final SesiWeb sesi;
  final Map<String, dynamic> f;

  @override
  State<_DialogRinciFee> createState() => _DialogRinciFeeState();
}

class _DialogRinciFeeState extends State<_DialogRinciFee> {
  late final Future<dynamic> _data = _muat();

  Future<dynamic> _muat() => widget.sesi.api.rpc('rinci_fee', {'p_pengumpul': widget.f['pengumpul_id']});

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Fee ${widget.f['pengumpul']}'),
    content: SizedBox(
      width: 760,
      height: 420,
      child: FutureBuilder(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) return Text(pesanGalat(snap.error!));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          return Tabel(
            ekspor: EksporCsv(
              widget.sesi.api,
              'rinci_fee',
              kepala: const ['Pengumpul', 'Struk', 'Tanggal', 'Nilai (Rp)', 'Fee (Rp)', 'Status', 'Selisih timbang (%)'],
              baris: [
                for (final r in baris(snap.data))
                  [widget.f['pengumpul'], r['kode_struk'], formatTanggal(r['waktu']), r['total'], r['fee'], r['status'], r['selisih_persen']],
              ],
            ),
            kolom: const ['Struk', 'Tanggal', 'Nilai', 'Fee', 'Status', ''],
            baris: [
              for (final r in baris(snap.data))
                [
                  Text('${r['kode_struk']}'),
                  Text(formatTanggal(r['waktu'])),
                  Text(rp(r['total'])),
                  Text(rp(r['fee'])),
                  Text(switch (r['status']) {
                    'siap' => 'Siap',
                    'ditahan' => 'Ditahan (selisih ${r['selisih_persen']}%)',
                    'menyusul' => 'Menyusul',
                    _ => 'Dibayar',
                  }),
                  if (r['status'] == 'ditahan')
                    TextButton(
                      key: Key('lepasTahan_${r['kode_struk']}'),
                      onPressed: () async {
                        final al = await mintaAlasan(context, judul: 'Lepas tahanan fee?', isi: 'Tulis hasil pemeriksaan selisih timbang.', tombol: 'Lepas');
                        if (al == null || !context.mounted) return;
                        final ok = await jalankan(
                          context,
                          () => widget.sesi.api.rpc('lepas_tahan_fee', {'p_penerimaan': r['penerimaan_id'], 'p_alasan': al}),
                          berhasil: 'Fee struk ${r['kode_struk']} siap dibayar.',
                        );
                        if (ok && context.mounted) Navigator.pop(context);
                      },
                      child: const Text('Sudah diperiksa'),
                    )
                  else
                    const SizedBox.shrink(),
                ],
            ],
          );
        },
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup'))],
  );
}
