import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../sesi_web.dart';
import 'umum_web.dart';

class HalamanPengguna extends StatelessWidget {
  const HalamanPengguna({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () async => (await sesi.api.rpc('daftar_pengguna'), await sesi.api.rpc('daftar_wilayah')),
    isi: (context, data, ulang) {
      final (pengguna, wilayah) = data as (dynamic, dynamic);
      final daftar = baris(pengguna);
      final w = {for (final x in baris(wilayah)) (x['id'] as num).toInt(): '${x['kecamatan']}'};
      final batasBaru = DateTime.now().subtract(const Duration(days: 7));
      final hpBaru = daftar.where((u) => u['perangkat_diaktifkan'] != null && DateTime.parse(u['perangkat_diaktifkan'] as String).isAfter(batasBaru)).toList();
      return Halaman(
        judul: 'Pengguna & perangkat',
        keterangan: 'Satu orang satu akun; peran boleh lebih dari satu kecuali kombinasi yang dilarang.',
        aksi: [
          OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang')),
          FilledButton.icon(
            key: const Key('tambahPengguna'),
            onPressed: () async {
              if (await showDialog<bool>(
                    context: context,
                    builder: (_) => DialogPengguna(sesi: sesi, wilayah: baris(wilayah)),
                  ) ==
                  true) {
                ulang();
              }
            },
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Tambah pengguna'),
          ),
        ],
        isi: ListView(
          children: [
            if (hpBaru.isNotEmpty) ...[
              Card(
                color: Warna.kuning,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'HP baru aktif (7 hari terakhir)',
                        style: TextStyle(fontWeight: FontWeight.w700, color: Warna.kuningTua),
                      ),
                      const Text('Periksa bahwa HP ini memang milik petugasnya. Bila tidak dikenal, cabut sekarang.', style: TextStyle(color: Warna.kuningTua)),
                      const SizedBox(height: 8),
                      for (final u in hpBaru)
                        Row(
                          children: [
                            Expanded(child: Text('${u['nama']} · ${u['perangkat_model'] ?? 'HP'} · aktif ${formatWaktu(u['perangkat_diaktifkan'])}')),
                            if (sesi.punya('perangkat.kelola'))
                              TextButton(
                                key: Key('cabut_${u['nama']}'),
                                onPressed: () => _cabut(context, u, ulang),
                                child: const Text('Cabut', style: TextStyle(color: Warna.merah)),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            SizedBox(
              height: 560,
              child: Tabel(
                ekspor: EksporCsv(
                  sesi.api,
                  'pengguna',
                  kepala: const ['Nama', 'No. HP', 'Peran', 'Wilayah', 'Status'],
                  baris: [
                    for (final u in daftar)
                      [
                        u['nama'],
                        u['no_hp'],
                        [for (final p in u['peran'] as List) labelPeran(p)].join(', '),
                        u['wilayah_id'] == null ? null : w[(u['wilayah_id'] as num).toInt()],
                        u['aktif'] == true ? 'aktif' : 'nonaktif',
                      ],
                  ],
                ),
                kolom: const ['Nama', 'Peran', 'Wilayah', 'Status', 'Akses', 'Aksi'],
                baris: [
                  for (final u in daftar)
                    [
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${u['nama']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('${u['no_hp']}', style: const TextStyle(fontSize: 12, color: Warna.abu)),
                        ],
                      ),
                      Wrap(children: [for (final p in u['peran'] as List) Lencana(labelPeran(p))]),
                      Text(u['wilayah_id'] == null ? '-' : (w[(u['wilayah_id'] as num).toInt()] ?? '-')),
                      u['aktif'] == true ? const Lencana('Aktif') : Lencana('Nonaktif', latar: lencanaMerah.$1, warna: lencanaMerah.$2),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: Text(
                          [
                            if (u['perangkat_id'] != null)
                              'HP ${u['perangkat_model'] ?? ''} · ${u['terakhir_sinkron'] == null ? 'belum sinkron' : 'sinkron ${formatWaktu(u['terakhir_sinkron'])}'}',
                            if (u['aktivasi_web'] == true) 'Web aktif',
                          ].join('\n').ifEmpty('Belum aktivasi'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      _AksiPengguna(sesi: sesi, u: u, wilayah: baris(wilayah), ulang: ulang),
                    ],
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Future<void> _cabut(BuildContext context, Map<String, dynamic> u, VoidCallback ulang) async {
    final a = await mintaAlasan(
      context,
      judul: 'Cabut HP ${u['nama']}?',
      isi: 'Data di HP itu akan terhapus saat tersambung. Petugas perlu QR baru.',
      tombol: 'Cabut',
    );
    if (a == null || !context.mounted) return;
    if (await jalankan(context, () => sesi.api.rpc('cabut_perangkat', {'p_perangkat_id': u['perangkat_id'], 'p_alasan': a}), berhasil: 'HP dicabut.')) ulang();
  }
}

class _AksiPengguna extends StatelessWidget {
  const _AksiPengguna({required this.sesi, required this.u, required this.wilayah, required this.ulang});
  final SesiWeb sesi;
  final Map<String, dynamic> u;
  final List<Map<String, dynamic>> wilayah;
  final VoidCallback ulang;

  @override
  Widget build(BuildContext context) {
    final peran = [for (final p in u['peran'] as List) Peran.dariKode('$p')];
    final punyaHp = peran.any((p) => p.kanal == Kanal.aplikasi);
    final punyaWeb = peran.any((p) => p.kanal == Kanal.web);
    final diriSendiri = u['id'] == sesi.profil?.id;
    return PopupMenuButton<String>(
      key: Key('aksi_${u['nama']}'),
      tooltip: 'Aksi',
      onSelected: (a) async {
        switch (a) {
          case 'qr':
            await _terbitkan(context, 'aplikasi', 'qr');
          case 'hp_jauh':
            await _terbitkan(context, 'aplikasi', 'jarak_jauh');
          case 'web':
            await _terbitkan(context, 'web', 'jarak_jauh');
          case 'peran':
            if (await showDialog<bool>(
                  context: context,
                  builder: (_) => DialogPengguna(sesi: sesi, wilayah: wilayah, ubah: u),
                ) ==
                true) {
              ulang();
            }
          case 'cabut':
            final al = await mintaAlasan(context, judul: 'Cabut HP ${u['nama']}?', tombol: 'Cabut');
            if (al != null &&
                context.mounted &&
                await jalankan(
                  context,
                  () => sesi.api.rpc('cabut_perangkat', {'p_perangkat_id': u['perangkat_id'], 'p_alasan': al}),
                  berhasil: 'HP dicabut.',
                )) {
              ulang();
            }
          case 'status':
            final aktif = u['aktif'] == true;
            final al = await mintaAlasan(
              context,
              judul: aktif ? 'Nonaktifkan ${u['nama']}?' : 'Aktifkan lagi ${u['nama']}?',
              isi: aktif ? 'Pencatatan baru dihentikan; data yang dicatat sebelumnya tetap diterima.' : null,
            );
            if (al != null &&
                context.mounted &&
                await jalankan(context, () => sesi.api.rpc('ubah_status_pengguna', {'p_pengguna_id': u['id'], 'p_aktif': !aktif, 'p_alasan': al}))) {
              ulang();
            }
        }
      },
      itemBuilder: (_) => [
        if (punyaHp) const PopupMenuItem(value: 'qr', child: Text('Tampilkan QR aktivasi HP (tatap muka)')),
        if (punyaHp) const PopupMenuItem(value: 'hp_jauh', child: Text('Kode HP lewat WhatsApp (jarak jauh)')),
        if (punyaWeb) const PopupMenuItem(value: 'web', child: Text('Kode akun web / reset kata sandi')),
        if (!diriSendiri) const PopupMenuItem(value: 'peran', child: Text('Ubah peran & wilayah')),
        if (u['perangkat_id'] != null && sesi.punya('perangkat.kelola')) const PopupMenuItem(value: 'cabut', child: Text('Cabut HP')),
        if (!diriSendiri) PopupMenuItem(value: 'status', child: Text(u['aktif'] == true ? 'Nonaktifkan' : 'Aktifkan lagi')),
      ],
    );
  }

  Future<void> _terbitkan(BuildContext context, String kanal, String metode) async {
    final al = await mintaAlasan(
      context,
      judul: 'Terbitkan kode untuk ${u['nama']}',
      isi: 'Kode lama yang belum dipakai otomatis dibatalkan.',
      tombol: 'Terbitkan',
    );
    if (al == null || !context.mounted) return;
    try {
      final r = Map<String, dynamic>.from(
        await sesi.api.rpc('terbitkan_kode_aktivasi', {'p_pengguna_id': u['id'], 'p_kanal': kanal, 'p_metode': metode, 'p_alasan': al}) as Map,
      );
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => DialogKode(u: u, hasil: r),
        );
      }
    } catch (e) {
      if (context.mounted) pesan(context, '$e');
    }
  }
}

/// Menampilkan QR (berlaku 15 menit, hitung mundur) atau kode jarak jauh + tombol WhatsApp.
class DialogKode extends StatefulWidget {
  const DialogKode({super.key, required this.u, required this.hasil});
  final Map<String, dynamic> u;
  final Map<String, dynamic> hasil;

  @override
  State<DialogKode> createState() => _DialogKodeState();
}

class _DialogKodeState extends State<DialogKode> {
  Timer? _t;
  late final DateTime _exp = DateTime.parse(widget.hasil['kedaluwarsa'] as String).toLocal();

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.hasil;
    final qr = h['metode'] == 'qr';
    final sisa = _exp.difference(DateTime.now());
    final habis = sisa.isNegative;
    final kode = '${h['kode_aktivasi']}';
    final web = h['kanal'] == 'web';
    final teksWa = web
        ? 'Kode akun web NusaRempah Anda: $kode. Buka web koperasi, pilih "Pertama kali / lupa kata sandi", isi kode ini + nomor HP Anda. Jangan bagikan ke siapa pun.'
        : 'Kode aktivasi aplikasi NusaRempah Anda: $kode. Di aplikasi, isi kode ini + nomor HP Anda. Jangan bagikan ke siapa pun.';
    final no = '${widget.u['no_hp']}'.replaceAll('+', '');
    return AlertDialog(
      title: Text(qr ? 'QR aktivasi HP · ${widget.u['nama']}' : 'Kode ${web ? 'akun web' : 'HP jarak jauh'} · ${widget.u['nama']}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (qr && !habis) QrImageView(key: const Key('qrAktivasi'), data: '${h['isi_qr']}', size: 260),
            if (qr && habis)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('QR sudah kedaluwarsa. Terbitkan lagi.', style: TextStyle(color: Warna.merah)),
              ),
            if (!qr)
              SelectableText(
                kode,
                key: const Key('kodeJauh'),
                style: const TextStyle(fontSize: 32, letterSpacing: 4, fontWeight: FontWeight.w700),
              ),
            const SizedBox(height: 8),
            Text(
              habis ? 'Kedaluwarsa' : 'Berlaku ${sisa.inHours > 0 ? '${sisa.inHours} jam ' : ''}${sisa.inMinutes % 60} menit ${sisa.inSeconds % 60} detik lagi',
              style: TextStyle(color: habis ? Warna.merah : Warna.abu),
            ),
            const SizedBox(height: 8),
            Text(
              qr
                  ? 'Minta petugas membuka aplikasi dan menekan "Pindai QR dari admin". Jangan memotret atau mengirim QR ini.'
                  : 'Kirim HANYA ke nomor terdaftar ${widget.u['no_hp']}. Kode hanya bisa dipakai bersama nomor itu.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        if (!qr)
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri.parse('https://wa.me/$no?text=${Uri.encodeComponent(teksWa)}')),
            icon: const Icon(Icons.chat_outlined),
            label: const Text('Kirim lewat WhatsApp'),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
      ],
    );
  }
}

/// Tambah pengguna atau ubah peran/wilayah. Kombinasi peran terlarang dicegah di sini dan di server.
class DialogPengguna extends StatefulWidget {
  const DialogPengguna({super.key, required this.sesi, required this.wilayah, this.ubah});
  final SesiWeb sesi;
  final List<Map<String, dynamic>> wilayah;
  final Map<String, dynamic>? ubah;

  @override
  State<DialogPengguna> createState() => _DialogPenggunaState();
}

class _DialogPenggunaState extends State<DialogPengguna> {
  final _nama = TextEditingController();
  final _hp = TextEditingController();
  late final Set<Peran> _peran = {for (final p in (widget.ubah?['peran'] as List? ?? const [])) Peran.dariKode('$p')};
  late int? _wilayah = (widget.ubah?['wilayah_id'] as num?)?.toInt();
  String? _galat;

  String? get _masalah {
    final butuhWilayah = _peran.any((p) => !peranTanpaWilayah.contains(p));
    return switch (periksaSusunanPeran(_peran, punyaWilayah: _wilayah != null || !butuhWilayah)) {
      'input_tidak_valid:peran_kosong' => 'Pilih minimal satu peran.',
      'input_tidak_valid:kombinasi_peran' => _alasanKombinasi(),
      'input_tidak_valid:wilayah' => 'Peran lapangan/pendamping wajib memilih wilayah.',
      _ => null,
    };
  }

  String _alasanKombinasi() {
    for (final (a, b, alasan) in kombinasiPeranTerlarang) {
      if (_peran.contains(a) && _peran.contains(b)) return 'Tidak boleh ${a.label} + ${b.label}: $alasan';
    }
    return 'Kombinasi peran dilarang.';
  }

  Future<void> _simpan() async {
    final m = _masalah;
    if (m != null) return setState(() => _galat = m);
    final kode = [for (final p in _peran) p.kode];
    final w = _peran.every(peranTanpaWilayah.contains) ? null : _wilayah;
    if (widget.ubah == null) {
      if (_nama.text.trim().length < 2 || _hp.text.trim().length < 9) return setState(() => _galat = 'Isi nama dan nomor HP.');
      final ok = await jalankan(
        context,
        () => widget.sesi.api.rpc('buat_pengguna', {'p_nama': _nama.text.trim(), 'p_no_hp': _hp.text.trim(), 'p_peran': kode, 'p_wilayah_id': w}),
        berhasil: 'Pengguna dibuat. Terbitkan QR/kode dari menu Aksi.',
      );
      if (ok && mounted) Navigator.pop(context, true);
    } else {
      final al = await mintaAlasan(context, judul: 'Alasan perubahan peran');
      if (al == null || !mounted) return;
      final ok = await jalankan(
        context,
        () => widget.sesi.api.rpc('ubah_peran_pengguna', {'p_pengguna_id': widget.ubah!['id'], 'p_peran': kode, 'p_wilayah_id': w, 'p_alasan': al}),
        berhasil: 'Peran diubah.',
      );
      if (ok && mounted) Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.ubah == null ? 'Tambah pengguna' : 'Ubah peran · ${widget.ubah!['nama']}'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.ubah == null) ...[
              TextField(
                key: const Key('namaBaru'),
                controller: _nama,
                decoration: const InputDecoration(labelText: 'Nama'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('hpBaru'),
                controller: _hp,
                decoration: const InputDecoration(labelText: 'Nomor HP (+62/08…)'),
              ),
              const SizedBox(height: 12),
            ],
            const Text('Peran', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(
              spacing: 6,
              children: [
                for (final p in Peran.values)
                  FilterChip(
                    key: Key('peran_${p.kode}'),
                    label: Text('${p.label} (${p.kanal == Kanal.aplikasi ? 'HP' : 'web'})'),
                    selected: _peran.contains(p),
                    onSelected: (v) => setState(() {
                      v ? _peran.add(p) : _peran.remove(p);
                      _galat = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              isExpanded: true,
              initialValue: _wilayah,
              decoration: const InputDecoration(labelText: 'Wilayah (untuk peran lapangan & pendamping)'),
              items: [
                const DropdownMenuItem(value: null, child: Text('— tanpa wilayah —')),
                for (final w in widget.wilayah) DropdownMenuItem(value: (w['id'] as num).toInt(), child: Text('${w['provinsi']} · ${w['kecamatan']}')),
              ],
              onChanged: (v) => setState(() => _wilayah = v),
            ),
            if ((_galat ?? _masalah) != null && _peran.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _galat ?? _masalah!,
                  key: const Key('galatPeran'),
                  style: const TextStyle(color: Warna.merah),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
      FilledButton(key: const Key('simpanPengguna'), onPressed: _simpan, child: const Text('Simpan')),
    ],
  );
}

class HalamanMonitor extends StatelessWidget {
  const HalamanMonitor({super.key, required this.sesi});
  final SesiWeb sesi;

  @override
  Widget build(BuildContext context) => MuatData(
    muat: () => sesi.api.rpc('monitor_sinkron'),
    isi: (context, data, ulang) {
      final d = baris(data);
      return Halaman(
        judul: 'Monitor sinkron',
        keterangan: 'Per HP aktif: kapan terakhir sinkron, berapa data tertunda di HP, dan kiriman yang ditolak (P14).',
        aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
        isi: Tabel(
          ekspor: EksporCsv(
            sesi.api,
            'monitor_sinkron',
            kepala: const ['Pengguna', 'Peran', 'HP', 'Versi', 'Terakhir sinkron', 'Tertunda', 'Kiriman 24 jam', 'Ditolak 7 hari'],
            baris: [
              for (final x in d)
                [
                  x['pengguna'],
                  [for (final p in x['peran'] as List) labelPeran(p)].join(', '),
                  x['model'],
                  x['versi_app'],
                  formatWaktu(x['terakhir_sinkron']),
                  x['tertunda'],
                  x['kiriman_24j'],
                  x['ditolak_7h'],
                ],
            ],
          ),
          kolom: const ['Pengguna', 'Peran', 'HP', 'Versi', 'Terakhir sinkron', 'Tertunda', 'Kiriman 24 jam', 'Ditolak 7 hari'],
          baris: [
            for (final x in d)
              [
                Text('${x['pengguna']}'),
                Text([for (final p in x['peran'] as List) labelPeran(p)].join(', ')),
                Text('${x['model'] ?? '-'}'),
                Text('${x['versi_app'] ?? '-'}'),
                _sinkron(x['terakhir_sinkron']),
                Text('${x['tertunda'] ?? '-'}'),
                Text('${x['kiriman_24j']}'),
                (x['ditolak_7h'] as num) > 0 ? TextButton(onPressed: () => _ditolak(context, x), child: Text('${x['ditolak_7h']} · lihat')) : const Text('0'),
              ],
          ],
        ),
      );
    },
  );

  Widget _sinkron(Object? v) {
    if (v == null) return Lencana('Belum pernah', latar: lencanaMerah.$1, warna: lencanaMerah.$2);
    final hari = DateTime.now().difference(DateTime.parse('$v')).inDays;
    return hari >= 5 ? Lencana('${formatWaktu(v)} · $hari hari', latar: lencanaKuning.$1, warna: lencanaKuning.$2) : Text(formatWaktu(v));
  }

  Future<void> _ditolak(BuildContext context, Map<String, dynamic> x) async {
    final d = baris(await sesi.api.rpc('kiriman_ditolak', {'p_perangkat': x['perangkat_id']}));
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Kiriman ditolak · ${x['pengguna']}'),
        content: SizedBox(
          width: 560,
          height: 360,
          child: Tabel(
            ekspor: EksporCsv(
              sesi.api,
              'kiriman_ditolak',
              kepala: const ['Pengguna', 'Waktu HP', 'Jenis', 'Galat'],
              baris: [
                for (final k in d) [x['pengguna'], formatWaktu(k['waktu_perangkat']), k['jenis'], k['galat']],
              ],
            ),
            kolom: const ['Waktu HP', 'Jenis', 'Galat'],
            baris: [
              for (final k in d) [Text(formatWaktu(k['waktu_perangkat'])), Text('${k['jenis']}'), Text('${k['galat']}')],
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup'))],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String lain) => isEmpty ? lain : this;
}
