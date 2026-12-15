import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import 'umum_web.dart';

const labelStatusBayar = {
  'belum': 'Belum dibayar',
  'dijadwalkan': 'Sedang dijadwalkan',
  'sebagian': 'Kurang bayar (setelah koreksi)',
  'dibayar': 'Lunas',
  'lebih_bayar': 'Lebih bayar (setelah koreksi)',
};
const jenisAduan = {
  'bayar': 'Pembayaran',
  'timbang': 'Timbangan / berat',
  'harga': 'Harga',
  'mutu': 'Penilaian mutu (kelas)',
  'perilaku': 'Perilaku petugas',
  'data': 'Data pribadi saya',
  'lainnya': 'Lainnya',
};
const statusAduan = {'baru': 'Baru diterima', 'ditindaklanjuti': 'Sedang ditindaklanjuti', 'selesai': 'Selesai'};

String _komoditas(Object? k) => Komoditas.values.where((x) => x.kode == k).firstOrNull?.label ?? '$k';

/// Halaman publik untuk petani (tanpa akun): cek struk (P3), riwayat saya (P12), laporkan masalah (P4).
class LayarPortalPetani extends StatefulWidget {
  const LayarPortalPetani({super.key, required this.api, this.awalStruk, this.tab = 0});
  final Api api;
  final String? awalStruk;
  final int tab;

  @override
  State<LayarPortalPetani> createState() => _LayarPortalPetaniState();
}

class _LayarPortalPetaniState extends State<LayarPortalPetani> {
  /// Token sesi riwayat (30 menit); dipakai juga agar pengaduan terhubung ke petani.
  String? token;
  String? nama;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    initialIndex: widget.tab,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('NusaRempah untuk petani'),
        bottom: const TabBar(
          tabs: [
            Tab(key: Key('tabCekStruk'), icon: Icon(Icons.qr_code_2), text: 'Cek struk'),
            Tab(key: Key('tabRiwayat'), icon: Icon(Icons.history), text: 'Riwayat saya'),
            Tab(key: Key('tabAduan'), icon: Icon(Icons.report_outlined), text: 'Laporkan masalah'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _CekStruk(api: widget.api, awal: widget.awalStruk),
          _Riwayat(portal: this),
          _Aduan(portal: this),
        ],
      ),
    ),
  );

  void masuk(String t, String n) => setState(() {
    token = t;
    nama = n;
  });

  Future<void> keluar() async {
    final t = token;
    setState(() {
      token = null;
      nama = null;
    });
    if (t != null) await widget.api.rpc('keluar_petani', {'p_token': t});
  }
}

Widget _lebar(Widget child) => Center(
  child: SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: child),
  ),
);

// ---------------------------------------------------------------- P3 cek struk
class _CekStruk extends StatefulWidget {
  const _CekStruk({required this.api, this.awal});
  final Api api;
  final String? awal;

  @override
  State<_CekStruk> createState() => _CekStrukState();
}

class _CekStrukState extends State<_CekStruk> with AutomaticKeepAliveClientMixin {
  late final _kode = TextEditingController(text: widget.awal ?? '');
  Map<String, dynamic>? _hasil;
  String? _galat;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if ((widget.awal ?? '').isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
  }

  Future<void> _cek() async {
    setState(() => _galat = null);
    if (_kode.text.trim().length < 6) return setState(() => _galat = 'Ketik kode struk (10 huruf/angka di bawah QR).');
    try {
      final r = Map<String, dynamic>.from(await widget.api.rpc('verifikasi_struk', {'p_kode': _kode.text.trim()}) as Map);
      setState(() {
        _hasil = r['galat'] == null ? r : null;
        _galat = r['galat'] == null ? null : pesanGalat(r['galat'] as String);
      });
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final h = _hasil;
    return _lebar(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Pastikan struk Anda tercatat di koperasi. Ketik kode di bawah QR struk.'),
          const SizedBox(height: 12),
          TextField(
            key: const Key('kodeCekStruk'),
            controller: _kode,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Kode struk', hintText: 'contoh: K7M2Q9XA3B'),
            onSubmitted: (_) => _cek(),
          ),
          const SizedBox(height: 12),
          FilledButton(key: const Key('tombolCekStruk'), onPressed: _cek, child: const Text('Cek struk')),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
            ),
          if (h != null) ...[
            const SizedBox(height: 16),
            if (h['sah'] != true)
              const Card(
                key: Key('strukTidakSah'),
                color: Warna.merahMuda,
                child: ListTile(
                  leading: Icon(Icons.gpp_bad_outlined, color: Warna.merah),
                  title: Text('Struk tidak ditemukan'),
                  subtitle: Text(
                    'Periksa kembali kodenya. Bila struk baru dibuat dan HP pengumpul belum bersinyal, coba lagi nanti. '
                    'Bila tetap tidak ada, laporkan lewat tab "Laporkan masalah".',
                  ),
                ),
              )
            else
              Card(
                key: const Key('strukSah'),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.verified, color: Warna.teal),
                          SizedBox(width: 8),
                          Text(
                            'Struk SAH tercatat di koperasi',
                            style: TextStyle(fontWeight: FontWeight.w700, color: Warna.teal),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      _baris('Kode struk', '${h['kode_struk']}'),
                      _baris('Tanggal', formatWaktu(h['waktu'])),
                      _baris('Petani', '${h['petani']}'),
                      _baris('Komoditas', '${_komoditas(h['komoditas'])} kelas ${h['kelas']}'),
                      _baris('Berat', formatKg((h['berat_gram'] as num).toInt())),
                      _baris('Harga/kg', rp(h['harga_per_kg'])),
                      _baris('Nilai', rp(h['total']), tebal: true),
                      _baris('Status bayar', labelStatusBayar['${h['status_bayar']}'] ?? '${h['status_bayar']}'),
                      if (h['dikoreksi'] == true)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: Text('Transaksi ini pernah dikoreksi; nilai di atas adalah nilai yang berlaku.', style: TextStyle(color: Warna.kuningTua)),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

Widget _baris(String a, String b, {bool tebal = false}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Row(
    children: [
      SizedBox(
        width: 120,
        child: Text(a, style: const TextStyle(color: Warna.abu)),
      ),
      Expanded(
        child: Text(b, style: TextStyle(fontWeight: tebal ? FontWeight.w700 : null)),
      ),
    ],
  ),
);

// ---------------------------------------------------------------- P12 riwayat saya
class _Riwayat extends StatefulWidget {
  const _Riwayat({required this.portal});
  final _LayarPortalPetaniState portal;

  @override
  State<_Riwayat> createState() => _RiwayatState();
}

class _RiwayatState extends State<_Riwayat> with AutomaticKeepAliveClientMixin {
  final _kode = TextEditingController(), _hp4 = TextEditingController();
  Map<String, dynamic>? _data;
  String? _galat;

  @override
  bool get wantKeepAlive => true;

  Api get api => widget.portal.widget.api;

  Future<void> _masuk() async {
    setState(() => _galat = null);
    try {
      final r = Map<String, dynamic>.from(await api.rpc('masuk_petani', {'p_kode_struk': _kode.text.trim(), 'p_hp4': _hp4.text.trim()}) as Map);
      if (r['galat'] != null) return setState(() => _galat = pesanGalat(r['galat'] as String));
      widget.portal.masuk('${r['token']}', '${r['nama']}');
      await _muat();
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  Future<void> _muat() async {
    try {
      final d = Map<String, dynamic>.from(await api.rpc('riwayat_petani', {'p_token': widget.portal.token}) as Map);
      setState(() => _data = d);
    } catch (e) {
      await widget.portal.keluar();
      setState(() {
        _data = null;
        _galat = pesanGalat(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = widget.portal;
    if (p.token == null || _data == null) {
      return _lebar(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Lihat semua transaksi dan status bayar Anda. Masuk dengan kode salah satu struk Anda dan 4 angka terakhir nomor HP yang terdaftar.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('kodeMasukPetani'),
              controller: _kode,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Kode struk'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('hp4MasukPetani'),
              controller: _hp4,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              decoration: const InputDecoration(labelText: '4 angka terakhir nomor HP'),
              onSubmitted: (_) => _masuk(),
            ),
            FilledButton(key: const Key('tombolMasukPetani'), onPressed: _masuk, child: const Text('Lihat riwayat saya')),
            if (_galat != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _galat!,
                  key: const Key('galatPetani'),
                  style: const TextStyle(color: Warna.merah),
                ),
              ),
            const SizedBox(height: 16),
            const Text('Tidak punya nomor HP terdaftar? Minta pendamping koperasi mencetak riwayat Anda.', style: TextStyle(color: Warna.abu, fontSize: 13)),
          ],
        ),
      );
    }
    final trx = baris(_data!['transaksi']);
    final aduan = baris(_data!['aduan']);
    final total = trx.fold<int>(0, (a, t) => a + (t['total'] as num).toInt());
    final terbayar = trx.fold<int>(0, (a, t) => a + (t['terbayar'] as num).toInt());
    return ListView(
      key: const Key('riwayatPetani'),
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(child: Text('Halo, ${p.nama}', style: Theme.of(context).textTheme.titleLarge)),
            TextButton.icon(
              key: const Key('keluarPetani'),
              onPressed: () async {
                await p.keluar();
                setState(() => _data = null);
              },
              icon: const Icon(Icons.logout),
              label: const Text('Keluar'),
            ),
          ],
        ),
        Text('${trx.length} transaksi (13 bulan) · nilai ${rp(total)} · sudah dibayar ${rp(terbayar)}'),
        const SizedBox(height: 12),
        for (final t in trx)
          Card(
            child: ListTile(
              title: Text('${formatTanggal(t['waktu'])} · ${_komoditas(t['komoditas'])} ${t['kelas']} · ${formatKg((t['berat_gram'] as num).toInt())}'),
              subtitle: Text('Struk ${t['kode_struk']} · ${rp(t['harga_per_kg'])}/kg${t['dikoreksi'] == true ? ' · dikoreksi' : ''}'),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(rp(t['total']), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    labelStatusBayar['${t['status_bayar']}'] ?? '',
                    style: TextStyle(fontSize: 12, color: t['status_bayar'] == 'dibayar' ? Warna.teal : Warna.kuningTua),
                  ),
                ],
              ),
            ),
          ),
        if (aduan.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Pengaduan saya', style: Theme.of(context).textTheme.titleMedium),
          for (final a in aduan)
            Card(
              child: ListTile(
                title: Text('${a['kode']} · ${jenisAduan['${a['jenis']}']}'),
                subtitle: Text('${formatTanggal(a['dibuat_pada'])} · ${statusAduan['${a['status']}']}'),
              ),
            ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- P4 laporkan masalah
class _Aduan extends StatefulWidget {
  const _Aduan({required this.portal});
  final _LayarPortalPetaniState portal;

  @override
  State<_Aduan> createState() => _AduanState();
}

class _AduanState extends State<_Aduan> with AutomaticKeepAliveClientMixin {
  String _jenis = 'bayar';
  final _isi = TextEditingController(), _struk = TextEditingController(), _kontak = TextEditingController(), _cek = TextEditingController();
  Map<String, dynamic>? _terkirim, _status;
  String? _galat;

  @override
  bool get wantKeepAlive => true;

  Api get api => widget.portal.widget.api;

  Future<void> _kirim() async {
    setState(() => _galat = null);
    if (_isi.text.trim().length < 10) return setState(() => _galat = pesanGalat('input_tidak_valid:isi'));
    try {
      final r = Map<String, dynamic>.from(
        await api.rpc('kirim_aduan', {
              'p_jenis': _jenis,
              'p_isi': _isi.text.trim(),
              'p_kode_struk': _struk.text.trim().isEmpty ? null : _struk.text.trim(),
              'p_kontak': _kontak.text.trim().isEmpty ? null : _kontak.text.trim(),
              'p_token': widget.portal.token,
            })
            as Map,
      );
      if (r['galat'] != null) return setState(() => _galat = pesanGalat(r['galat'] as String));
      setState(() {
        _terkirim = r;
        _isi.clear();
      });
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  Future<void> _cekStatus() async {
    try {
      final r = Map<String, dynamic>.from(await api.rpc('cek_aduan', {'p_kode': _cek.text.trim()}) as Map);
      setState(() => _status = r);
    } catch (e) {
      setState(() => _galat = pesanGalat(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = _status;
    return _lebar(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_terkirim != null)
            Card(
              key: const Key('aduanTerkirim'),
              color: Warna.tealMuda,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pengaduan diterima', style: TextStyle(fontWeight: FontWeight.w700)),
                    SelectableText('Kode pengaduan: ${_terkirim!['kode']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text('Simpan kode ini untuk cek status. Ditindaklanjuti paling lambat ${formatTanggal(_terkirim!['tenggat'])}.'),
                  ],
                ),
              ),
            ),
          const Text('Laporkan masalah ke koperasi. Boleh tanpa nama; kontak hanya bila ingin dihubungi.'),
          if (widget.portal.token != null) Text('Terhubung ke data Anda (${widget.portal.nama}).', style: const TextStyle(color: Warna.teal)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('jenisAduan'),
            initialValue: _jenis,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Masalah tentang'),
            items: [for (final e in jenisAduan.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _jenis = v ?? 'lainnya'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('isiAduan'),
            controller: _isi,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(labelText: 'Ceritakan masalahnya', border: OutlineInputBorder()),
          ),
          TextField(
            key: const Key('strukAduan'),
            controller: _struk,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Kode struk terkait (boleh kosong)'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('kontakAduan'),
            controller: _kontak,
            decoration: const InputDecoration(labelText: 'Nomor HP / kontak (boleh kosong)'),
          ),
          const SizedBox(height: 12),
          FilledButton(key: const Key('kirimAduan'), onPressed: _kirim, child: const Text('Kirim pengaduan')),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
            ),
          const Divider(height: 40),
          const Text('Cek status pengaduan', style: TextStyle(fontWeight: FontWeight.w700)),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('kodeCekAduan'),
                  controller: _cek,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Kode pengaduan (AD……)'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(key: const Key('tombolCekAduan'), onPressed: _cekStatus, child: const Text('Cek')),
            ],
          ),
          if (s != null)
            Card(
              key: const Key('statusAduan'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: s['ada'] != true
                    ? const Text('Kode pengaduan tidak ditemukan.')
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${s['kode']} · ${statusAduan['${s['status']}']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('Tenggat tindak lanjut: ${formatTanggal(s['tenggat'])}'),
                          for (final t in baris(s['tindak'])) Text('• ${formatTanggal(t['waktu'])}: ${t['catatan']}'),
                        ],
                      ),
              ),
            ),
        ],
      ),
    );
  }
}
