import 'package:flutter/material.dart';

import '../api.dart';
import '../sesi_web.dart';
import 'umum_web.dart';

/// Parameter sistem (dokumen v3.2 Bagian 5 & 15.1): angka "usulan" disimpan di server, bukan di kode.
/// Ubah hanya admin (parameter.ubah), wajib alasan; fee wajib nomor keputusan board. Semua tercatat di audit.
class HalamanParameter extends StatelessWidget {
  const HalamanParameter({super.key, required this.sesi});
  final SesiWeb sesi;

  static String tampil(Map<String, dynamic> p) => switch (p['tipe']) {
    'tanggal' => formatTanggal(p['nilai']),
    'alamat' when '${p['nilai'] ?? ''}'.isEmpty => '(belum diisi)',
    _ => '${p['nilai']}',
  };

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('daftar_parameter'),
    isi: (context, data, ulang) {
      final d = baris(data);
      final ubah = sesi.punya('parameter.ubah');
      return Halaman(
        judul: 'Parameter',
        keterangan: 'Angka aturan yang bisa diubah tanpa mengubah aplikasi. Perubahan wajib beralasan dan tercatat di jejak audit.',
        aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
        isi: Tabel(
          kolom: const ['Parameter', 'Nilai', 'Batas', 'Keputusan board', 'Diubah', ''],
          baris: [
            for (final p in d)
              [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: '${p['keterangan']}',
                        child: Text(
                          '${p['keterangan']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text('${p['kunci']}', style: const TextStyle(fontSize: 12, color: Warna.abu)),
                    ],
                  ),
                ),
                Text(
                  tampil(p),
                  key: Key('nilaiParameter_${p['kunci']}'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(p['min_nilai'] == null ? '-' : '${p['min_nilai']}–${p['maks_nilai']}'),
                Text(p['butuh_keputusan_board'] == true ? (p['no_keputusan'] == null ? 'wajib' : 'No. ${p['no_keputusan']}') : '-'),
                Text(p['diubah_pada'] == null ? '-' : formatWaktu(p['diubah_pada'])),
                if (ubah)
                  TextButton(
                    key: Key('ubahParameter_${p['kunci']}'),
                    onPressed: () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (_) => _DialogUbah(api: sesi.api, p: p),
                      );
                      if (ok == true) ulang();
                    },
                    child: const Text('Ubah'),
                  )
                else
                  const SizedBox.shrink(),
              ],
          ],
        ),
      );
    },
  );
}

class _DialogUbah extends StatefulWidget {
  const _DialogUbah({required this.api, required this.p});
  final Api api;
  final Map<String, dynamic> p;

  @override
  State<_DialogUbah> createState() => _DialogUbahState();
}

class _DialogUbahState extends State<_DialogUbah> {
  late final _nilai = TextEditingController(text: '${widget.p['nilai']}');
  final _keputusan = TextEditingController();
  final _alasan = TextEditingController();
  String? _galat;
  bool _sibuk = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final board = p['butuh_keputusan_board'] == true;
    final petunjuk = switch (p['tipe']) {
      'tanggal' => 'Format TTTT-BB-HH, mis. 2027-11-17',
      'versi' => 'Format 1.2.3',
      'alamat' => 'Mis. https://nusarempah.id; kosongkan bila web belum dipasang',
      _ => p['min_nilai'] == null ? null : 'Bilangan bulat ${p['min_nilai']}–${p['maks_nilai']}',
    };
    return AlertDialog(
      title: Text('Ubah: ${p['keterangan']}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('nilaiBaru'),
              controller: _nilai,
              decoration: InputDecoration(labelText: 'Nilai baru', helperText: petunjuk),
            ),
            if (board)
              TextField(
                key: const Key('noKeputusan'),
                controller: _keputusan,
                decoration: const InputDecoration(labelText: 'Nomor keputusan board (wajib)'),
              ),
            TextField(
              key: const Key('alasanParameter'),
              controller: _alasan,
              decoration: const InputDecoration(labelText: 'Alasan (tercatat di audit)'),
            ),
            if (_galat != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _galat!,
                  key: const Key('galatParameter'),
                  style: const TextStyle(color: Warna.merah),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
        FilledButton(
          key: const Key('simpanParameter'),
          onPressed: _sibuk
              ? null
              : () async {
                  if (_alasan.text.trim().length < 3) return setState(() => _galat = 'Tulis alasan perubahan (minimal 3 huruf).');
                  setState(() => _sibuk = true);
                  try {
                    await widget.api.rpc('ubah_parameter', {
                      'p_kunci': p['kunci'],
                      'p_nilai': _nilai.text.trim(),
                      'p_alasan': _alasan.text.trim(),
                      'p_no_keputusan': board ? _keputusan.text.trim() : null,
                    });
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    setState(() {
                      _sibuk = false;
                      _galat = pesanGalat(e);
                    });
                  }
                },
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
