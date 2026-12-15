import 'package:flutter/material.dart';

import '../sesi_web.dart';
import 'portal_petani.dart' show jenisAduan, statusAduan;
import 'umum_web.dart';

const _kanal = {'web': 'Web', 'sms': 'SMS', 'lisan': 'Lisan'};

/// P4 pengaduan: daftar dengan tenggat 3 hari kerja (merah bila lewat), tindak lanjut berjejak, penanda berulang.
/// Admin/pendamping mengelola semua; keuangan hanya membaca pengaduan terkait pembayaran.
class HalamanAduan extends StatefulWidget {
  const HalamanAduan({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  State<HalamanAduan> createState() => _HalamanAduanState();
}

class _HalamanAduanState extends State<HalamanAduan> {
  String? _status;

  @override
  Widget build(BuildContext context) {
    final s = widget.sesi;
    final kelola = s.punya('aduan.kelola');
    return MuatData(
      key: ValueKey(_status),
      muat: () => s.api.rpc('daftar_aduan', {'p_status': _status}),
      isi: (context, data, ulang) {
        final d = baris(data);
        final lewat = d.where((a) => a['lewat_tenggat'] == true).length;
        return Halaman(
          judul: 'Pengaduan',
          keterangan: kelola
              ? 'Ditindaklanjuti paling lambat 3 hari kerja. Pengaduan tidak bisa dihapus.${lewat > 0 ? ' $lewat lewat tenggat.' : ''}'
              : 'Pengaduan terkait pembayaran (hanya baca).',
          aksi: [
            DropdownButton<String?>(
              key: const Key('saringAduan'),
              value: _status,
              items: [
                const DropdownMenuItem(child: Text('Semua status')),
                for (final e in statusAduan.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() => _status = v),
            ),
            if (s.punya('aduan.catat'))
              FilledButton.icon(
                key: const Key('catatAduan'),
                onPressed: () async {
                  if (await showDialog<bool>(
                        context: context,
                        builder: (_) => _DialogCatat(sesi: s),
                      ) ==
                      true) {
                    ulang();
                  }
                },
                icon: const Icon(Icons.add),
                label: const Text('Catat SMS / lisan'),
              ),
          ],
          isi: Tabel(
            kosong: 'Belum ada pengaduan.',
            ekspor: EksporCsv(
              s.api,
              'aduan',
              kepala: const [
                'Kode',
                'Masuk',
                'Kanal',
                'Tentang',
                'Isi',
                'Struk',
                'Petani',
                'Tenggat',
                'Lewat tenggat',
                'Status',
                'Berulang',
                'Penanggung jawab',
              ],
              baris: [
                for (final a in d)
                  [
                    a['kode'],
                    formatWaktu(a['dibuat_pada']),
                    a['kanal'],
                    jenisAduan['${a['jenis']}'] ?? a['jenis'],
                    a['isi'],
                    a['kode_struk'],
                    a['petani'],
                    a['tenggat'],
                    a['lewat_tenggat'] == true ? 'ya' : 'tidak',
                    statusAduan['${a['status']}'] ?? a['status'],
                    a['berulang'] == true ? 'ya' : 'tidak',
                    a['penanggung_jawab'],
                  ],
              ],
            ),
            kolom: const ['Kode', 'Masuk', 'Tentang', 'Isi', 'Struk / petani', 'Tenggat', 'Status', 'Penanggung jawab', ''],
            baris: [
              for (final a in d)
                [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${a['kode']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (a['berulang'] == true) const Lencana('berulang', latar: Warna.kuning, warna: Warna.kuningTua),
                    ],
                  ),
                  Text('${formatTanggal(a['dibuat_pada'])} · ${_kanal[a['kanal']]}'),
                  Text(jenisAduan['${a['jenis']}'] ?? '${a['jenis']}'),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260),
                    child: Text('${a['isi']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                  Text([a['kode_struk'], a['petani']].where((x) => x != null).join(' · ').ifEmpty('anonim')),
                  Text(
                    formatTanggal(a['tenggat']),
                    key: Key('tenggat_${a['kode']}'),
                    style: a['lewat_tenggat'] == true ? const TextStyle(color: Warna.merah, fontWeight: FontWeight.w700) : null,
                  ),
                  Lencana(
                    statusAduan['${a['status']}'] ?? '${a['status']}',
                    latar: a['status'] == 'selesai' ? Warna.tealMuda : (a['lewat_tenggat'] == true ? Warna.merahMuda : Warna.kuning),
                    warna: a['status'] == 'selesai' ? Warna.teal : (a['lewat_tenggat'] == true ? Warna.merah : Warna.kuningTua),
                  ),
                  Text('${a['penanggung_jawab'] ?? '-'}'),
                  TextButton(
                    key: Key('bukaAduan_${a['kode']}'),
                    onPressed: () async {
                      if (await showDialog<bool>(
                            context: context,
                            builder: (_) => _DialogAduan(sesi: s, a: a, kelola: kelola),
                          ) ==
                          true) {
                        ulang();
                      }
                    },
                    child: Text(kelola ? 'Tindak lanjut' : 'Lihat'),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }
}

extension on String {
  String ifEmpty(String v) => isEmpty ? v : this;
}

class _DialogAduan extends StatefulWidget {
  const _DialogAduan({required this.sesi, required this.a, required this.kelola});
  final SesiWeb sesi;
  final Map<String, dynamic> a;
  final bool kelola;

  @override
  State<_DialogAduan> createState() => _DialogAduanState();
}

class _DialogAduanState extends State<_DialogAduan> {
  late String _status = widget.a['status'] == 'baru' ? 'ditindaklanjuti' : '${widget.a['status']}';
  late String? _pj = widget.a['penanggung_jawab_id'] as String?;
  late bool _berulang = widget.a['berulang'] == true;
  final _catatan = TextEditingController();
  List<Map<String, dynamic>> _calon = const [];

  @override
  void initState() {
    super.initState();
    if (widget.kelola) {
      widget.sesi.api.rpc('daftar_penanggung_jawab_aduan').then((r) {
        if (mounted) setState(() => _calon = baris(r));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a;
    final api = widget.sesi.api;
    return AlertDialog(
      title: Text('Pengaduan ${a['kode']}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${jenisAduan['${a['jenis']}']} · ${_kanal[a['kanal']]} · masuk ${formatWaktu(a['dibuat_pada'])}'
                '${a['dicatat_oleh'] != null ? ' · dicatat ${a['dicatat_oleh']}' : ''}',
                style: const TextStyle(color: Warna.abu),
              ),
              const SizedBox(height: 8),
              SelectableText('${a['isi']}'),
              const SizedBox(height: 8),
              if (a['kode_struk'] != null) Text('Struk: ${a['kode_struk']}'),
              if (a['petani'] != null) Text('Petani: ${a['petani']}'),
              if (a['kontak'] != null) Text('Kontak: ${a['kontak']}'),
              Text(
                'Tenggat: ${formatTanggal(a['tenggat'])}${a['lewat_tenggat'] == true ? ' (LEWAT)' : ''}',
                style: TextStyle(color: a['lewat_tenggat'] == true ? Warna.merah : null),
              ),
              const Divider(height: 24),
              const Text('Riwayat tindak lanjut', style: TextStyle(fontWeight: FontWeight.w700)),
              if (baris(a['tindak']).isEmpty) const Text('Belum ada.', style: TextStyle(color: Warna.abu)),
              for (final t in baris(a['tindak'])) Text('• ${formatWaktu(t['waktu'])} · ${t['oleh']} · ${statusAduan['${t['status']}']}: ${t['catatan']}'),
              if (widget.kelola) ...[
                const Divider(height: 24),
                DropdownButtonFormField<String>(
                  key: const Key('statusTindak'),
                  initialValue: _status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [for (final e in statusAduan.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => _status = v ?? _status),
                ),
                DropdownButtonFormField<String?>(
                  key: const Key('pjTindak'),
                  initialValue: _calon.any((c) => c['id'] == _pj) ? _pj : null,
                  decoration: const InputDecoration(labelText: 'Penanggung jawab (kosong = saya)'),
                  items: [
                    const DropdownMenuItem(child: Text('—')),
                    for (final c in _calon) DropdownMenuItem(value: c['id'] as String, child: Text('${c['nama']}')),
                  ],
                  onChanged: (v) => setState(() => _pj = v),
                ),
                TextField(
                  key: const Key('catatanTindak'),
                  controller: _catatan,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Catatan tindak lanjut (wajib; terlihat oleh pelapor)'),
                ),
                CheckboxListTile(
                  key: const Key('berulangAduan'),
                  contentPadding: EdgeInsets.zero,
                  value: _berulang,
                  onChanged: (v) => setState(() => _berulang = v ?? false),
                  title: const Text('Masalah berulang (bahas di sprint review)'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Tutup')),
        if (widget.kelola)
          FilledButton(
            key: const Key('simpanTindak'),
            style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
            onPressed: () async {
              if (_catatan.text.trim().length < 5) return pesan(context, 'Isi catatan tindak lanjut (min. 5 huruf).');
              final ok = await jalankan(context, () async {
                await api.rpc('tindak_aduan', {'p_id': a['id'], 'p_status': _status, 'p_catatan': _catatan.text.trim(), 'p_penanggung_jawab': _pj});
                if (_berulang != (a['berulang'] == true)) await api.rpc('tandai_aduan_berulang', {'p_id': a['id'], 'p_berulang': _berulang});
              }, berhasil: 'Tindak lanjut ${a['kode']} disimpan.');
              if (ok && context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Simpan'),
          ),
      ],
    );
  }
}

class _DialogCatat extends StatefulWidget {
  const _DialogCatat({required this.sesi});
  final SesiWeb sesi;

  @override
  State<_DialogCatat> createState() => _DialogCatatState();
}

class _DialogCatatState extends State<_DialogCatat> {
  String _kanal = 'lisan', _jenis = 'bayar';
  final _isi = TextEditingController(), _struk = TextEditingController(), _kontak = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Catat pengaduan SMS / lisan'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              key: const Key('kanalCatat'),
              initialValue: _kanal,
              decoration: const InputDecoration(labelText: 'Diterima lewat'),
              items: const [
                DropdownMenuItem(value: 'lisan', child: Text('Lisan (tatap muka / telepon)')),
                DropdownMenuItem(value: 'sms', child: Text('SMS / WhatsApp')),
              ],
              onChanged: (v) => setState(() => _kanal = v ?? 'lisan'),
            ),
            DropdownButtonFormField<String>(
              key: const Key('jenisCatat'),
              initialValue: _jenis,
              decoration: const InputDecoration(labelText: 'Tentang'),
              items: [for (final e in jenisAduan.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _jenis = v ?? 'lainnya'),
            ),
            TextField(
              key: const Key('isiCatat'),
              controller: _isi,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Isi pengaduan'),
            ),
            TextField(
              key: const Key('strukCatat'),
              controller: _struk,
              decoration: const InputDecoration(labelText: 'Kode struk terkait (boleh kosong)'),
            ),
            TextField(
              key: const Key('kontakCatat'),
              controller: _kontak,
              decoration: const InputDecoration(labelText: 'Nama / kontak pelapor (boleh kosong)'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
      FilledButton(
        key: const Key('simpanCatat'),
        style: FilledButton.styleFrom(minimumSize: const Size(100, 44)),
        onPressed: () async {
          Map<String, dynamic>? r;
          final ok = await jalankan(context, () async {
            r = Map<String, dynamic>.from(
              await widget.sesi.api.rpc('catat_aduan', {
                    'p_kanal': _kanal,
                    'p_jenis': _jenis,
                    'p_isi': _isi.text.trim(),
                    'p_kode_struk': _struk.text.trim().isEmpty ? null : _struk.text.trim(),
                    'p_kontak': _kontak.text.trim().isEmpty ? null : _kontak.text.trim(),
                  })
                  as Map,
            );
          });
          if (ok && context.mounted) {
            pesan(context, 'Pengaduan ${r?['kode']} dicatat. Beri tahu pelapor kode ini untuk cek status.');
            Navigator.pop(context, true);
          }
        },
        child: const Text('Simpan'),
      ),
    ],
  );
}
