import 'package:flutter/material.dart';

import '../api.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

/// HP cadangan (dokumen v3.3 Bagian 11: syarat serah terima "perangkat cadangan 10%").
/// Inventaris sederhana; target dihitung dari HP lapangan yang aktif. Setiap perubahan beralasan dan tercatat.
class HalamanCadangan extends StatelessWidget {
  const HalamanCadangan({super.key, required this.sesi});
  final SesiWeb sesi;

  static const status = {'siap': 'Siap', 'dipakai': 'Dipakai', 'rusak': 'Rusak', 'hilang': 'Hilang'};

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('daftar_perangkat_cadangan'),
    isi: (context, data, ulang) {
      final r = Map<String, dynamic>.from(data as Map);
      final d = baris(r['daftar']);
      final siap = (r['siap'] as num).toInt(), target = (r['target'] as num).toInt();
      Future<void> ubah([Map<String, dynamic>? x]) async {
        if (await showDialog<bool>(
              context: context,
              builder: (_) => _DialogCadangan(sesi: sesi, x: x),
            ) ==
            true) {
          ulang();
        }
      }

      return Halaman(
        judul: 'HP cadangan',
        keterangan: 'Cadangan untuk HP lapangan yang rusak atau hilang. Syarat serah terima: cadangan siap ≥ 10% dari HP aktif.',
        aksi: [FilledButton.icon(key: const Key('tambahCadangan'), onPressed: ubah, icon: const Icon(Icons.add), label: const Text('Tambah'))],
        isi: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Text(
                    key: const Key('ringkasCadangan'),
                    'Siap $siap dari target $target (10% dari ${r['perangkat_aktif']} HP aktif)',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 12),
                  if (siap < target) Lencana('Kurang ${target - siap}', latar: lencanaKuning.$1, warna: lencanaKuning.$2) else const Lencana('Cukup'),
                ],
              ),
            ),
            Expanded(
              child: Tabel(
                kosong: 'Belum ada HP cadangan tercatat.',
                ekspor: EksporCsv(
                  sesi.api,
                  'perangkat_cadangan',
                  kepala: const ['Label', 'Model', 'Wilayah', 'Status', 'Catatan', 'Diubah oleh', 'Diubah pada'],
                  baris: [
                    for (final x in d) [x['label'], x['model'], x['wilayah_id'], x['status'], x['catatan'], x['diubah_oleh'], formatWaktu(x['diubah_pada'])],
                  ],
                ),
                kolom: const ['Label', 'Model', 'Wilayah', 'Status', 'Catatan', 'Diubah', 'Aksi'],
                baris: [
                  for (final x in d)
                    [
                      Text('${x['label']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('${x['model'] ?? '-'}'),
                      Text(x['wilayah_id'] == null ? 'Kantor' : 'Wilayah ${x['wilayah_id']}'),
                      x['status'] == 'siap'
                          ? Lencana(status[x['status']]!)
                          : x['status'] == 'dipakai'
                          ? Text(status[x['status']]!)
                          : Lencana(status[x['status']] ?? '${x['status']}', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
                      Text('${x['catatan'] ?? '-'}', overflow: TextOverflow.ellipsis),
                      Text('${x['diubah_oleh']} · ${formatTanggal(x['diubah_pada'])}'),
                      TextButton(key: Key('ubahCadangan_${x['label']}'), onPressed: () => ubah(x), child: const Text('Ubah')),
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

class _DialogCadangan extends StatefulWidget {
  const _DialogCadangan({required this.sesi, this.x});
  final SesiWeb sesi;
  final Map<String, dynamic>? x;

  @override
  State<_DialogCadangan> createState() => _DialogCadanganState();
}

class _DialogCadanganState extends State<_DialogCadangan> {
  late final _label = TextEditingController(text: widget.x?['label'] as String?);
  late final _model = TextEditingController(text: widget.x?['model'] as String?);
  late final _catatan = TextEditingController(text: widget.x?['catatan'] as String?);
  final _alasan = TextEditingController();
  late String _status = '${widget.x?['status'] ?? 'siap'}';
  late int? _wilayah = (widget.x?['wilayah_id'] as num?)?.toInt();
  String? _galat;

  Future<void> _simpan() async {
    try {
      await widget.sesi.api.rpc('simpan_perangkat_cadangan', {
        'p_id': widget.x?['id'],
        'p_label': _label.text.trim(),
        'p_model': _model.text.trim(),
        'p_wilayah': _wilayah,
        'p_status': _status,
        'p_catatan': _catatan.text.trim(),
        'p_alasan': _alasan.text.trim(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.x == null ? 'Tambah HP cadangan' : 'Ubah ${widget.x!['label']}'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('labelCadangan'),
            controller: _label,
            decoration: const InputDecoration(labelText: 'Label (mis. CAD-01)'),
          ),
          TextField(
            key: const Key('modelCadangan'),
            controller: _model,
            decoration: const InputDecoration(labelText: 'Model HP'),
          ),
          DropdownButtonFormField<int?>(
            key: const Key('wilayahCadangan'),
            initialValue: _wilayah,
            decoration: const InputDecoration(labelText: 'Disimpan di'),
            items: const [
              DropdownMenuItem(value: null, child: Text('Kantor koperasi')),
              DropdownMenuItem(value: 1, child: Text('Wilayah 1')),
              DropdownMenuItem(value: 2, child: Text('Wilayah 2')),
            ],
            onChanged: (v) => setState(() => _wilayah = v),
          ),
          DropdownButtonFormField<String>(
            key: const Key('statusCadangan'),
            initialValue: _status,
            decoration: const InputDecoration(labelText: 'Status'),
            items: [for (final e in HalamanCadangan.status.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _status = v!),
          ),
          TextField(
            key: const Key('catatanCadangan'),
            controller: _catatan,
            decoration: const InputDecoration(labelText: 'Catatan (opsional)'),
          ),
          TextField(
            key: const Key('alasanCadangan'),
            controller: _alasan,
            decoration: const InputDecoration(labelText: 'Alasan (tercatat di audit)'),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _galat!,
                key: const Key('galatCadangan'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(key: const Key('simpanCadangan'), onPressed: _simpan, child: const Text('Simpan')),
    ],
  );
}
