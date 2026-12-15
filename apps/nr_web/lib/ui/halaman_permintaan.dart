import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../sesi_web.dart';
import 'penawaran_pembeli.dart';
import 'umum_web.dart';

/// Tindak lanjut permintaan penawaran dari katalog publik (Perancangan Sistem v2, S2–S3).
/// baru -> dihubungi -> penawaran (harga/kg + masa berlaku) -> sepakat / batal. Setiap langkah tercatat di audit.
class HalamanPermintaan extends StatefulWidget {
  const HalamanPermintaan({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanPermintaan> createState() => _HalamanPermintaanState();
}

class _HalamanPermintaanState extends State<HalamanPermintaan> {
  String? _status;

  @override
  Widget build(BuildContext context) => MuatData(
    key: ValueKey(_status),
    muat: () => widget.sesi.api.rpc('daftar_permintaan', {'p_status': _status}),
    isi: (context, data, ulang) {
      final daftar = baris(data);
      return Halaman(
        judul: 'Permintaan penawaran',
        keterangan:
            'Masuk dari katalog publik (?katalog). Pembeli memegang kode PP sebagai bukti dan bisa melihat penawaran yang Anda kirim '
            'beserta masa berlakunya. Kontak pembeli hanya tampil di sini.',
        aksi: [
          DropdownButton<String?>(
            key: const Key('saringPermintaan'),
            value: _status,
            hint: const Text('Semua status'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('Semua status')),
              for (final e in statusPermintaan.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _status = v),
          ),
        ],
        isi: daftar.isEmpty
            ? const Center(child: Text('Belum ada permintaan.'))
            : ListView(
                children: [
                  for (final r in daftar)
                    Card(
                      key: Key('permintaan_${r['kode']}'),
                      child: ListTile(
                        title: Text('${r['kode']} · ${r['perusahaan']} (${r['negara']})', style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          [
                            '${Komoditas.dariKode('${r['komoditas']}').label} kelas ${r['kelas']} · ${r['jumlah_kg']} kg · kirim ${namaBulanTahun(r['bulan_kirim'])}',
                            'Kontak: ${r['kontak']} · masuk ${formatWaktu(r['dibuat_pada'])}',
                            if (r['penawaran'] is Map)
                              'Penawaran ${rp((r['penawaran'] as Map)['harga_per_kg'])}/kg s.d. ${formatTanggal((r['penawaran'] as Map)['berlaku_sampai'])}'
                                  '${(r['penawaran'] as Map)['kedaluwarsa'] == true ? ' (kedaluwarsa)' : ''}',
                            if (r['catatan'] != null) 'Catatan pembeli: ${r['catatan']}',
                            if (r['balasan'] is Map)
                              'Balasan pembeli (${formatWaktu((r['balasan'] as Map)['dibalas_pada'])}): '
                                  '${const {'terima': 'MENERIMA', 'nego': 'MINTA NEGO', 'tolak': 'MENOLAK'}[(r['balasan'] as Map)['jenis']]}'
                                  '${(r['balasan'] as Map)['harga_diminta_per_kg'] != null ? ' ${rp((r['balasan'] as Map)['harga_diminta_per_kg'])}/kg' : ''}'
                                  '${(r['balasan'] as Map)['catatan'] != null ? ' · "${(r['balasan'] as Map)['catatan']}"' : ''}',
                            if (r['nego_sebelumnya'] is Map)
                              'Nego sebelumnya: ${(r['nego_sebelumnya'] as Map)['harga_diminta_per_kg'] != null ? '${rp((r['nego_sebelumnya'] as Map)['harga_diminta_per_kg'])}/kg' : 'tanpa harga'}'
                                  '${(r['nego_sebelumnya'] as Map)['catatan'] != null ? ' · "${(r['nego_sebelumnya'] as Map)['catatan']}"' : ''}',
                          ].join('\n'),
                        ),
                        isThreeLine: true,
                        trailing: Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Lencana(statusPermintaan['${r['status']}'] ?? '${r['status']}'),
                            if (!const ['sepakat', 'batal'].contains(r['status']))
                              OutlinedButton(
                                key: Key('tindak_${r['kode']}'),
                                onPressed: () async {
                                  final ok = await showDialog<bool>(
                                    context: context,
                                    builder: (_) => DialogTindakPermintaan(sesi: widget.sesi, data: r),
                                  );
                                  if (ok == true) ulang();
                                },
                                child: const Text('Tindak lanjut'),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      );
    },
  );
}

class DialogTindakPermintaan extends StatefulWidget {
  const DialogTindakPermintaan({super.key, required this.sesi, required this.data});
  final SesiWeb sesi;
  final Map<String, dynamic> data;

  @override
  State<DialogTindakPermintaan> createState() => _DialogTindakPermintaanState();
}

class _DialogTindakPermintaanState extends State<DialogTindakPermintaan> {
  late final List<String> _pilihan;
  late String _status;
  final _harga = TextEditingController();
  final _catatan = TextEditingController();
  late DateTime _berlaku;

  @override
  void initState() {
    super.initState();
    final s = '${widget.data['status']}';
    _pilihan = switch (s) {
      'baru' => ['dihubungi', 'penawaran', 'batal'],
      'dihubungi' => ['penawaran', 'batal'],
      'diterima' => ['sepakat', 'batal'],
      'nego' => ['penawaran', 'batal'],
      _ => ['penawaran', 'sepakat', 'batal'],
    };
    _status = _pilihan.first;
    final n = DateTime.now();
    _berlaku = DateTime(n.year, n.month, n.day + 14);
    final pn = widget.data['penawaran'];
    if (pn is Map && pn['harga_per_kg'] != null) _harga.text = '${pn['harga_per_kg']}';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Tindak lanjut ${widget.data['kode']}'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const SizedBox(height: 4),
          if (widget.data['balasan'] is Map) _BalasanDiDialog(Map<String, dynamic>.from(widget.data['balasan'] as Map), harga: _harga),
          DropdownButtonFormField<String>(
            key: const Key('tpStatus'),
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Langkah'),
            items: [
              for (final s in _pilihan)
                DropdownMenuItem(
                  value: s,
                  child: Text(
                    s == 'penawaran' && const ['penawaran', 'nego'].contains(widget.data['status'])
                        ? 'Revisi penawaran'
                        : (s == 'sepakat' ? 'Konfirmasi sepakat' : statusPermintaan[s]!),
                  ),
                ),
            ],
            onChanged: (v) => setState(() => _status = v!),
          ),
          if (_status == 'penawaran') ...[
            TextField(
              key: const Key('tpHarga'),
              controller: _harga,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Harga per kg (Rp)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('tpBerlaku'),
              onPressed: () async {
                final n = DateTime.now();
                final d = await showDatePicker(context: context, firstDate: n, lastDate: n.add(const Duration(days: 90)), initialDate: _berlaku);
                if (d != null) setState(() => _berlaku = d);
              },
              icon: const Icon(Icons.event),
              label: Text('Berlaku sampai ${formatTanggal(_berlaku.toIso8601String())}'),
            ),
          ],
          TextField(
            key: const Key('tpCatatan'),
            controller: _catatan,
            maxLength: 300,
            decoration: InputDecoration(
              labelText: _status == 'batal' ? 'Alasan batal (wajib)' : (_status == 'penawaran' ? 'Syarat (mis. FOB Ambon, bayar 30 hari)' : 'Catatan'),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Batal')),
      FilledButton(
        key: const Key('tpSimpan'),
        onPressed: () async {
          final ok = await jalankan(
            context,
            () => widget.sesi.api.rpc('tindak_permintaan', {
              'p_id': widget.data['id'],
              'p_status': _status,
              'p_harga_per_kg': _status == 'penawaran' ? int.tryParse(_harga.text.replaceAll(RegExp(r'[^0-9]'), '')) : null,
              'p_berlaku_sampai': _status == 'penawaran' ? _berlaku.toIso8601String().substring(0, 10) : null,
              'p_catatan': _catatan.text.trim().isEmpty ? null : _catatan.text.trim(),
            }),
            berhasil: 'Tersimpan.',
          );
          if (ok && context.mounted) Navigator.of(context).pop(true);
        },
        child: const Text('Simpan'),
      ),
    ],
  );
}

/// Balasan pembeli di dialog tindak lanjut; untuk nego ada tombol memakai harga yang diminta pembeli.
class _BalasanDiDialog extends StatelessWidget {
  const _BalasanDiDialog(this.b, {required this.harga});
  final Map<String, dynamic> b;
  final TextEditingController harga;

  @override
  Widget build(BuildContext context) {
    final diminta = b['harga_diminta_per_kg'];
    return Container(
      key: const Key('tpBalasan'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Warna.kuning, borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (b['jenis']) {
            'terima' => 'Pembeli MENERIMA penawaran (${formatWaktu(b['dibalas_pada'])})',
            'nego' => 'Pembeli MINTA NEGO${diminta != null ? ': ${rp(diminta)} per kg' : ''} (${formatWaktu(b['dibalas_pada'])})',
            _ => 'Pembeli MENOLAK (${formatWaktu(b['dibalas_pada'])})',
          }, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (b['catatan'] != null) Text('"${b['catatan']}"'),
          if (b['jenis'] == 'nego' && diminta != null)
            TextButton(key: const Key('tpPakaiHargaPembeli'), onPressed: () => harga.text = '$diminta', child: const Text('Pakai harga pembeli')),
        ],
      ),
    );
  }
}
