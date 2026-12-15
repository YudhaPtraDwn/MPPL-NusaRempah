import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../state/app_state.dart';
import 'akun.dart';
import 'gudang.dart';
import 'mutu.dart';
import 'panduan.dart';
import 'slip.dart';
import 'pembelian.dart';
import 'tema.dart';
import 'umum.dart';

/// Bagian menu bawah. Menu = gabungan izin semua peran HP orang ini
/// (keputusan multi-peran Rilis 1): tanpa tombol ganti peran.
enum Bagian {
  beranda('Beranda', Icons.home_outlined, Icons.home),
  pembelian('Pembelian', Icons.shopping_basket_outlined, Icons.shopping_basket),
  gudang('Gudang', Icons.warehouse_outlined, Icons.warehouse),
  mutu('Mutu', Icons.verified_outlined, Icons.verified),
  akun('Akun', Icons.person_outline, Icons.person);

  const Bagian(this.label, this.ikon, this.ikonAktif);
  final String label;
  final IconData ikon;
  final IconData ikonAktif;
}

List<Bagian> menuUntuk(Set<Izin> izin) => [
  Bagian.beranda,
  if (izin.contains(Izin.transaksiCatat)) Bagian.pembelian,
  if (izin.contains(Izin.stokKelola)) Bagian.gudang,
  if (izin.contains(Izin.penerimaanCatat)) Bagian.mutu,
  Bagian.akun,
];

class LayarUtama extends StatefulWidget {
  const LayarUtama({super.key, required this.state, this.modeDemo = false});
  final AppState state;
  final bool modeDemo;

  @override
  State<LayarUtama> createState() => _LayarUtamaState();
}

class _LayarUtamaState extends State<LayarUtama> with WidgetsBindingObserver {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) widget.state.keLatar();
    if (s == AppLifecycleState.resumed) widget.state.kembaliAktif();
  }

  Future<void> _sinkron() async {
    final pesan = await widget.state.sinkron();
    if (!mounted) return;
    pesanSingkat(context, widget.state.latihan ? 'Mode latihan tidak pernah dikirim.' : (pesan ?? 'Sinkron berhasil'));
  }

  void _ke(Bagian b) {
    final i = menuUntuk(widget.state.izin).indexOf(b);
    if (i >= 0) setState(() => _tab = i);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final menu = menuUntuk(s.izin);
    if (_tab >= menu.length) _tab = 0;
    final bagian = menu[_tab];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: s.latihan ? Warna.kuningTua : Warna.teal,
        foregroundColor: Colors.white,
        title: Text(s.latihan ? '${bagian.label} · LATIHAN' : bagian.label, style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            key: const Key('sinkron'),
            tooltip: 'Sinkron sekarang',
            onPressed: s.sedangSinkron ? null : _sinkron,
            icon: s.sedangSinkron
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Badge(isLabelVisible: s.data.tertunda > 0, label: Text('${s.data.tertunda}'), child: const Icon(Icons.sync)),
          ),
          IconButton(key: const Key('kunci'), tooltip: 'Kunci aplikasi', onPressed: s.kunciSekarang, icon: const Icon(Icons.lock_outline)),
        ],
      ),
      body: Column(
        children: [
          ..._spanduk(s),
          Expanded(
            child: switch (bagian) {
              Bagian.beranda => Beranda(state: s, ke: _ke),
              Bagian.pembelian => TabPembelian(state: s),
              Bagian.gudang => TabGudang(state: s),
              Bagian.mutu => TabMutu(state: s),
              Bagian.akun => LayarAkun(state: s),
            },
          ),
        ],
      ),
      floatingActionButton: bagian == Bagian.pembelian || (bagian == Bagian.beranda && s.punya(Izin.transaksiCatat))
          ? FloatingActionButton.extended(
              key: const Key('catat'),
              onPressed: (s.sesi?.nonaktif ?? false) ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => LayarCatat(state: s))),
              icon: const Icon(Icons.add),
              label: const Text('Catat pembelian'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [for (final m in menu) NavigationDestination(icon: Icon(m.ikon), selectedIcon: Icon(m.ikonAktif), label: m.label)],
      ),
    );
  }

  List<Widget> _spanduk(AppState s) => [
    if (widget.modeDemo)
      const Spanduk(warna: Warna.kuning, teks: Warna.kuningTua, ikon: Icons.science_outlined, pesan: 'MODE DEMO · data tidak dikirim ke server koperasi'),
    if (s.latihan)
      const Spanduk(
        key: Key('spandukLatihan'),
        warna: Warna.kuning,
        teks: Warna.kuningTua,
        ikon: Icons.school_outlined,
        pesan: 'MODE LATIHAN · data contoh, tidak pernah dikirim. Matikan di menu Akun.',
      ),
    if (s.sesi?.nonaktif ?? false)
      const Spanduk(
        warna: Warna.merahMuda,
        teks: Warna.merah,
        ikon: Icons.block,
        key: Key('spandukNonaktif'),
        pesan: 'Akun dinonaktifkan admin. Pencatatan baru dihentikan; data yang belum terkirim tetap disimpan.',
      ),
    if (s.perluUpdate)
      const Spanduk(
        warna: Warna.kuning,
        teks: Warna.kuningTua,
        ikon: Icons.system_update,
        key: Key('spandukUpdate'),
        pesan: 'Versi aplikasi terlalu lama. Perbarui aplikasi agar data bisa terkirim.',
      ),
    if (s.statusSinkronSaatIni == StatusSinkron.peringatan && !(s.sesi?.nonaktif ?? false) && !s.latihan)
      Spanduk(
        warna: Warna.kuning,
        teks: Warna.kuningTua,
        ikon: Icons.cloud_off,
        key: const Key('spandukSinkron'),
        pesan:
            'Sudah ${s.hariTanpaSinkron ?? '-'} hari belum sinkron. Pencatatan tetap jalan; '
            'cari sinyal agar data terkirim.',
      ),
    if (s.jamMencurigakan)
      const Spanduk(
        warna: Warna.kuning,
        teks: Warna.kuningTua,
        ikon: Icons.schedule,
        key: Key('spandukJam'),
        pesan: 'Jam HP berbeda dengan jam server. Atur tanggal & jam otomatis di pengaturan HP.',
      ),
  ];
}

/// Beranda = "Tugas hari ini" lintas semua peran orang ini.
class Beranda extends StatelessWidget {
  const Beranda({super.key, required this.state, required this.ke});
  final AppState state;
  final void Function(Bagian) ke;

  @override
  Widget build(BuildContext context) {
    final s = state.sesi!;
    final d = state.data;
    final p = state.parameter;
    final t = Theme.of(context).textTheme;
    final hariIni = state.sekarang();
    bool samaHari(DateTime x) => x.year == hariIni.year && x.month == hariIni.month && x.day == hariIni.day;
    final trxHariIni = d.transaksi.where((x) => samaHari(x.waktu)).toList();
    final koreksiMenunggu = d.koreksi.where((k) => k.status == 'menunggu' || k.status == 'menunggu_keuangan').length;
    final kirimanMenunggu = {for (final x in d.trxGudang) '${x.pengumpulId}${x.komoditas.kode}${x.kelas.kode}'}.length;
    final perluPeriksa = d.penerimaan.where((x) => x.perluPeriksa && samaHari(x.waktu)).length;
    final opnameBulanIni = d.opname.any((o) => o.mode == 'bulanan' && o.periode.year == hariIni.year && o.periode.month == hariIni.month);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Text('Halo, ${s.nama}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        Text([state.peranSemua.map((p) => p.label).join(' · '), ?s.wilayah].join(' · '), style: t.bodySmall),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: Icon(d.tertunda == 0 ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined, color: d.tertunda == 0 ? Warna.teal : Warna.kuningTua),
            title: Text(d.tertunda == 0 ? 'Semua data terkirim' : '${d.tertunda} data belum terkirim', key: const Key('statusKirim')),
            subtitle: Text(
              'Terakhir sinkron: ${s.terakhirSinkron == null ? 'belum pernah' : formatWaktu(s.terakhirSinkron!)}',
              key: const Key('terakhirSinkron'),
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
        if (d.ditolak.isNotEmpty) ...[
          const JudulBagian('Perlu perhatian'),
          for (final x in d.ditolak)
            Card(
              color: Warna.merahMuda,
              child: ListTile(
                leading: const Icon(Icons.error_outline, color: Warna.merah),
                title: Text(x.ringkas),
                subtitle: Text(x.pesan),
                trailing: TextButton(
                  onPressed: () async {
                    if (await konfirmasi(
                      context,
                      judul: 'Buang catatan ini?',
                      isi: 'Catatan yang ditolak server dibuang dari HP. Catat ulang bila perlu.',
                      ya: 'Buang',
                    )) {
                      await d.buangDitolak(x.idKlien);
                    }
                  },
                  child: const Text('Buang'),
                ),
              ),
            ),
        ],
        const JudulBagian('Tugas hari ini'),
        if (state.punya(Izin.transaksiCatat) && (d.slipBelumDikirim.isNotEmpty || d.slipKoreksiBelum.isNotEmpty || d.ringkasanBulanan.any((r) => !r.terkirim)))
          Card(
            color: Warna.kuning,
            child: ListTile(
              key: const Key('bukaSlip'),
              leading: const Icon(Icons.chat_outlined, color: Warna.kuningTua),
              title: const Text('Slip petani perlu dikirim'),
              subtitle: Text(
                [
                  if (d.ringkasanBulanan.any((r) => !r.terkirim)) '${d.ringkasanBulanan.where((r) => !r.terkirim).length} ringkasan bulanan',
                  if (d.slipKoreksiBelum.isNotEmpty) '${d.slipKoreksiBelum.length} slip koreksi',
                  if (d.slipBelumDikirim.isNotEmpty) '${d.slipBelumDikirim.length} slip transaksi',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LayarSlip(state: state))),
            ),
          ),
        if (state.punya(Izin.transaksiCatat)) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pembelian hari ini', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  BarisInfo('Transaksi', '${trxHariIni.length}'),
                  BarisInfo('Berat', formatKg(trxHariIni.fold(0, (a, x) => a + x.beratGram))),
                  BarisInfo('Nilai', formatRupiah(trxHariIni.fold(0, (a, x) => a + x.total))),
                  if (koreksiMenunggu > 0) BarisInfo('Koreksi', '$koreksiMenunggu menunggu persetujuan admin'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(onPressed: () => ke(Bagian.pembelian), child: const Text('Riwayat & petani')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              key: const Key('bukaHargaPanduan'),
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Harga acuan & panduan mutu'),
              subtitle: const Text('Foto contoh tiap kelas, bisa dibuka tanpa sinyal'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LayarHargaPanduan(state: state))),
            ),
          ),
          if (d.hargaBerlaku(Komoditas.cengkeh, hariIni) == null && d.hargaBerlaku(Komoditas.pala, hariIni) == null)
            const Card(
              color: Warna.kuning,
              child: ListTile(
                leading: Icon(Icons.price_change_outlined, color: Warna.kuningTua),
                title: Text('Belum ada harga acuan di HP'),
                subtitle: Text('Sinkron saat ada sinyal. Pencatatan butuh harga dari koperasi.'),
              ),
            ),
        ],
        if (state.punya(Izin.stokKelola)) ...[
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const Key('tugasTerima'),
                  leading: const Icon(Icons.local_shipping_outlined),
                  title: Text(kirimanMenunggu == 0 ? 'Tidak ada kiriman menunggu timbang' : '$kirimanMenunggu kiriman menunggu timbang ulang'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => ke(Bagian.gudang),
                ),
                if (state.punya(Izin.notaKertasInput) && d.perluCocok.isNotEmpty)
                  ListTile(
                    key: const Key('tugasCocokNota'),
                    leading: const Icon(Icons.compare_arrows),
                    title: Text('${d.perluCocok.length} transaksi menunggu dicocokkan dengan nota kertas'),
                    subtitle: const Text('Uji paralel · target ≥ 98% cocok'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => ke(Bagian.gudang),
                  ),
                if (perluPeriksa > 0)
                  ListTile(
                    leading: const Icon(Icons.warning_amber, color: Warna.kuningTua),
                    title: Text('$perluPeriksa penerimaan hari ini selisih > ${p.ambangSelisihTimbangPersen}%'),
                    subtitle: const Text('Ditandai untuk diperiksa; fee terkait ditahan.'),
                  ),
                if (!d.saldoAwalAda)
                  ListTile(
                    leading: const Icon(Icons.fact_check_outlined, color: Warna.kuningTua),
                    title: const Text('Saldo awal gudang belum dicatat'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => ke(Bagian.gudang),
                  )
                else if (!opnameBulanIni)
                  ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: const Text('Opname bulan ini belum dicatat'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => ke(Bagian.gudang),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (state.punya(Izin.gradingCek))
          Card(
            child: ListTile(
              key: const Key('tugasCekGrading'),
              leading: const Icon(Icons.verified_outlined),
              title: const Text('Cek ulang kelas sampel karung'),
              subtitle: Text(
                state.data.persenGrading == null
                    ? 'Belum ada cek 30 hari ini. Target kesesuaian ≥ 90%.'
                    : 'Kesesuaian ${state.data.persenGrading!.toStringAsFixed(0)}% dari ${state.data.cekGrading.where((c) => c.cocok != null).length} karung · target ≥ 90%',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => ke(Bagian.mutu),
            ),
          ),
        if (state.punya(Izin.transaksiCatat)) ...[
          const JudulBagian('Aturan yang berlaku'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BarisInfo('Fee agen', '${formatPersenBp(p.feeBasisPoin)} dari nilai pembelian yang diterima gudang'),
                  BarisInfo('Batas berat', 'Di atas ${p.batasBeratKg} kg diminta konfirmasi ulang'),
                  BarisInfo('Selisih timbang', 'Di atas ${p.ambangSelisihTimbangPersen}% diperiksa dan menahan fee'),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
