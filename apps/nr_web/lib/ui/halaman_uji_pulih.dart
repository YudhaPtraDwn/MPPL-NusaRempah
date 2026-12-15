import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

/// Uji pemulihan cadangan (dokumen v3.3: cadangan harian, RPO 24 jam, RTO 8 jam, uji pulih tiap 3 bulan).
/// Cadangan & uji pulih dijalankan koordinator TI dengan tools/cadangan/*.ps1; hasilnya dicatat di sini oleh admin
/// (append-only, tercatat di audit) supaya pengurus bisa memeriksa buktinya.
class HalamanUjiPulih extends StatelessWidget {
  const HalamanUjiPulih({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('status_cadangan'),
    isi: (context, data, ulang) {
      final d = Map<String, dynamic>.from(data as Map);
      final l = d['lulus_terakhir'] as Map?;
      final riwayat = baris(d['riwayat']);
      final t = Map<String, dynamic>.from(d['target'] as Map);
      final terlambat = d['terlambat'] == true;
      return Halaman(
        judul: 'Uji pemulihan cadangan',
        keterangan:
            'Cadangan basis data dibuat harian oleh koordinator TI (skrip tools/cadangan/cadangan.ps1). Tiap ${t['interval_bulan']} bulan '
            'cadangan dipulihkan ke basis data uji (uji_pulih.ps1) dan hasilnya dicatat di sini. Target: data hilang maksimal '
            '${t['rpo_jam']} jam, layanan pulih maksimal ${(t['rto_menit'] as num) ~/ 60} jam.',
        aksi: [
          if (sesi.punya('cadangan.kelola'))
            FilledButton.icon(
              key: const Key('catatUjiPulih'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => DialogUjiPulih(sesi: sesi),
                );
                if (ok == true) ulang();
              },
              icon: const Icon(Icons.add),
              label: const Text('Catat uji'),
            ),
        ],
        isi: ListView(
          children: [
            Card(
              key: const Key('statusUjiPulih'),
              color: terlambat ? Warna.kuning : Warna.tealMuda,
              child: ListTile(
                leading: Icon(terlambat ? Icons.warning_amber_rounded : Icons.verified_outlined, color: terlambat ? Warna.kuningTua : Warna.teal),
                title: Text(
                  l == null
                      ? 'Belum pernah ada uji pemulihan yang lulus.'
                      : 'Uji pulih terakhir lulus ${formatTanggal(l['tanggal_uji'])} · cadangan ${formatWaktu(l['waktu_cadangan'])} · '
                            'pulih ${l['durasi_menit']} menit',
                ),
                subtitle: Text(
                  [
                    if (l != null)
                      d['rto_terpenuhi'] == true
                          ? 'Durasi pulih basis data dalam batas RTO ${(t['rto_menit'] as num) ~/ 60} jam.'
                          : 'Durasi pulih melebihi RTO ${(t['rto_menit'] as num) ~/ 60} jam: perbaiki prosedur dan uji ulang.',
                    if (d['jatuh_tempo'] != null)
                      '${terlambat ? 'Terlambat: uji berikutnya seharusnya' : 'Uji berikutnya paling lambat'} ${formatTanggal(d['jatuh_tempo'])}.'
                    else
                      'Jalankan uji pemulihan pertama secepatnya.',
                  ].join(' '),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Tabel(
              kolom: const ['Tanggal uji', 'Cadangan', 'Berkas', 'Ukuran', 'SHA-256', 'Durasi', 'Tabel/baris', 'Hasil', 'Catatan', 'Pencatat'],
              kosong: 'Belum ada catatan uji pemulihan.',
              baris: [
                for (final x in riwayat)
                  [
                    Text(formatTanggal(x['tanggal_uji'])),
                    Text(formatWaktu(x['waktu_cadangan'])),
                    Text('${x['berkas']}'),
                    Text('${'${x['ukuran_mb']}'.replaceAll('.', ',')} MB'),
                    Tooltip(message: '${x['sha256']}', child: Text('${'${x['sha256']}'.substring(0, 12)}…')),
                    Text('${x['durasi_menit']} menit'),
                    Text('${x['jumlah_tabel']} / ${x['jumlah_baris']}'),
                    x['berhasil'] == true && x['baris_cocok'] == true
                        ? const Lencana('Lulus')
                        : Lencana(x['berhasil'] == true ? 'Baris tidak cocok' : 'Gagal', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
                    Text('${x['catatan'] ?? '-'}'),
                    Text('${x['pencatat'] ?? '-'}'),
                  ],
              ],
              ekspor: EksporCsv(
                sesi.api,
                'uji_pulih',
                kepala: const [
                  'tanggal_uji',
                  'waktu_cadangan',
                  'berkas',
                  'ukuran_mb',
                  'sha256',
                  'durasi_menit',
                  'jumlah_tabel',
                  'jumlah_baris',
                  'baris_cocok',
                  'berhasil',
                  'catatan',
                  'pencatat',
                ],
                baris: [
                  for (final x in riwayat)
                    [
                      x['tanggal_uji'],
                      x['waktu_cadangan'],
                      x['berkas'],
                      x['ukuran_mb'],
                      x['sha256'],
                      x['durasi_menit'],
                      x['jumlah_tabel'],
                      x['jumlah_baris'],
                      x['baris_cocok'],
                      x['berhasil'],
                      x['catatan'],
                      x['pencatat'],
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

/// Isian hasil uji pulih. Cara cepat: tempel isi berkas hasil-uji-pulih-*.json dari skrip, semua kolom terisi.
class DialogUjiPulih extends StatefulWidget {
  const DialogUjiPulih({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<DialogUjiPulih> createState() => _DialogUjiPulihState();
}

class _DialogUjiPulihState extends State<DialogUjiPulih> {
  final _k = {
    for (final k in ['waktu_cadangan', 'tanggal_uji', 'berkas', 'ukuran_mb', 'sha256', 'durasi_menit', 'jumlah_tabel', 'jumlah_baris', 'catatan'])
      k: TextEditingController(),
  };
  final _tempel = TextEditingController();
  bool _berhasil = true, _cocok = true;
  String? _galat;

  static const _label = {
    'waktu_cadangan': 'Waktu cadangan (mis. 2026-12-14T23:00:00Z)',
    'tanggal_uji': 'Tanggal uji (YYYY-MM-DD)',
    'berkas': 'Nama berkas cadangan',
    'ukuran_mb': 'Ukuran (MB)',
    'sha256': 'SHA-256',
    'durasi_menit': 'Durasi pulih (menit)',
    'jumlah_tabel': 'Jumlah tabel',
    'jumlah_baris': 'Jumlah baris',
    'catatan': 'Catatan (wajib bila gagal/tidak cocok)',
  };

  void _isiDariJson() {
    try {
      final j = Map<String, dynamic>.from(jsonDecode(_tempel.text.trim().replaceFirst('﻿', '')) as Map);
      setState(() {
        for (final e in _k.entries) {
          if (j[e.key] != null) e.value.text = '${j[e.key]}';
        }
        _berhasil = j['berhasil'] != false;
        _cocok = j['baris_cocok'] != false;
        _galat = null;
      });
    } catch (_) {
      setState(() => _galat = 'Isi tempelan bukan JSON hasil uji_pulih.ps1.');
    }
  }

  Future<void> _simpan() async {
    num? n(String k) => num.tryParse(_k[k]!.text.trim().replaceAll(',', '.'));
    try {
      await widget.sesi.api.rpc('catat_uji_pulih', {
        'p_waktu_cadangan': _k['waktu_cadangan']!.text.trim(),
        'p_tanggal_uji': _k['tanggal_uji']!.text.trim(),
        'p_berkas': _k['berkas']!.text.trim(),
        'p_ukuran_mb': n('ukuran_mb'),
        'p_sha256': _k['sha256']!.text.trim(),
        'p_durasi_menit': n('durasi_menit')?.toInt(),
        'p_jumlah_tabel': n('jumlah_tabel')?.toInt(),
        'p_jumlah_baris': n('jumlah_baris')?.toInt(),
        'p_baris_cocok': _cocok,
        'p_berhasil': _berhasil,
        'p_catatan': _k['catatan']!.text.trim().isEmpty ? null : _k['catatan']!.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Catat uji pemulihan'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('tempelHasilPulih'),
              controller: _tempel,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Tempel isi hasil-uji-pulih-*.json (opsional)'),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(key: const Key('isiDariJson'), onPressed: _isiDariJson, child: const Text('Isi dari tempelan')),
            ),
            for (final e in _k.entries)
              TextField(
                key: Key('pulih_${e.key}'),
                controller: e.value,
                decoration: InputDecoration(labelText: _label[e.key]),
              ),
            CheckboxListTile(
              key: const Key('pulihBerhasil'),
              contentPadding: EdgeInsets.zero,
              value: _berhasil,
              onChanged: (v) => setState(() => _berhasil = v!),
              title: const Text('Pemulihan berhasil (pg_restore tanpa galat, data bisa dipakai)'),
            ),
            CheckboxListTile(
              key: const Key('pulihCocok'),
              contentPadding: EdgeInsets.zero,
              value: _cocok,
              onChanged: (v) => setState(() => _cocok = v!),
              title: const Text('Jumlah baris tiap tabel cocok dengan manifes'),
            ),
            if (_galat != null)
              Text(
                _galat!,
                key: const Key('galatPulih'),
                style: const TextStyle(color: Warna.merah),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
      FilledButton(key: const Key('simpanUjiPulih'), onPressed: _simpan, child: const Text('Simpan')),
    ],
  );
}
