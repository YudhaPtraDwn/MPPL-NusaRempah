import 'package:flutter/material.dart';

import '../sesi_web.dart';
import 'halaman_aduan.dart';
import 'halaman_batch.dart';
import 'halaman_dasbor_mov.dart';
import 'halaman_data_bulanan.dart';
import 'halaman_cadangan.dart';
import 'halaman_privasi.dart';
import 'halaman_parameter.dart';
import 'halaman_bayar.dart';
import 'halaman_harga.dart';
import 'halaman_operasional.dart';
import 'halaman_pengguna.dart';
import 'halaman_permintaan.dart';
import 'halaman_uji_pulih.dart';
import 'katalog_pembeli.dart';
import 'masuk.dart';
import 'portal_eksportir.dart';
import 'portal_petani.dart';
import 'umum_web.dart';

class Menu {
  const Menu(this.judul, this.ikon, this.izin, this.halaman);
  final String judul;
  final IconData ikon;

  /// Tampil bila pengguna punya salah satu izin ini (kosong = semua).
  final List<String> izin;
  final Widget Function(SesiWeb) halaman;
}

final semuaMenu = <Menu>[
  Menu('Beranda', Icons.home_outlined, const [], (s) => Beranda(sesi: s)),
  Menu('Dasbor MOV', Icons.insights_outlined, const ['dasbor.baca'], (s) => HalamanDasborMov(sesi: s)),
  Menu('Persetujuan', Icons.fact_check_outlined, const ['koreksi.setujui', 'petani.setujui_ubah_sensitif'], (s) => HalamanPersetujuan(sesi: s)),
  Menu('Transaksi', Icons.receipt_long_outlined, const ['transaksi.baca_semua'], (s) => HalamanTransaksi(sesi: s)),
  Menu('Petani', Icons.people_outline, const ['petani.baca_semua'], (s) => HalamanPetani(sesi: s)),
  Menu('Tarik persetujuan', Icons.person_remove_outlined, const ['petani.tarik_persetujuan'], (s) => HalamanTarikPersetujuan(sesi: s)),
  Menu('Harga', Icons.sell_outlined, const ['harga.baca'], (s) => HalamanHarga(sesi: s)),
  Menu('Pembayaran', Icons.payments_outlined, const ['bayar.kelola'], (s) => HalamanPembayaran(sesi: s)),
  Menu('Fee pengumpul', Icons.account_balance_wallet_outlined, const ['fee.kelola'], (s) => HalamanFee(sesi: s)),
  Menu('Pengaduan', Icons.support_agent_outlined, const ['aduan.kelola', 'aduan.baca_bayar'], (s) => HalamanAduan(sesi: s)),
  Menu('Stok & opname', Icons.inventory_2_outlined, const ['stok.baca'], (s) => HalamanStok(sesi: s)),
  Menu('Batch', Icons.qr_code_2_outlined, const ['batch.baca'], (s) => HalamanBatch(sesi: s)),
  Menu('Permintaan pembeli', Icons.request_quote_outlined, const ['pembeli.kelola'], (s) => HalamanPermintaan(sesi: s)),
  Menu('Data bulanan', Icons.calendar_month_outlined, const ['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], (s) => HalamanDataBulanan(sesi: s)),
  Menu('Pengguna', Icons.manage_accounts_outlined, const ['pengguna.kelola'], (s) => HalamanPengguna(sesi: s)),
  Menu('Monitor sinkron', Icons.sync_outlined, const ['perangkat.kelola'], (s) => HalamanMonitor(sesi: s)),
  Menu('HP cadangan', Icons.phone_android_outlined, const ['perangkat.kelola'], (s) => HalamanCadangan(sesi: s)),
  Menu('Uji pemulihan', Icons.settings_backup_restore, const ['cadangan.kelola', 'cadangan.baca'], (s) => HalamanUjiPulih(sesi: s)),
  Menu('Parameter', Icons.tune_outlined, const ['parameter.baca'], (s) => HalamanParameter(sesi: s)),
  Menu('Audit', Icons.policy_outlined, const ['audit.baca'], (s) => HalamanAudit(sesi: s)),
];

List<Menu> menuUntuk(SesiWeb s) => [
  for (final m in semuaMenu)
    if (m.izin.isEmpty || m.izin.any(s.punya)) m,
];

class AplikasiWeb extends StatelessWidget {
  const AplikasiWeb({super.key, required this.sesi, this.modeDemo = false, this.portalAwal, this.batchAwal, this.katalog = false});
  final SesiWeb sesi;
  final bool modeDemo;

  /// Bukan null = buka portal petani publik (dari tautan `?struk=KODE` atau `?petani`); isi = kode struk awal.
  final String? portalAwal;

  /// Bukan null = buka portal telusur batch untuk pembeli/eksportir (`?batch=KODE` atau `?eksportir`).
  final String? batchAwal;

  /// true = buka katalog publik untuk calon pembeli (`?katalog` atau `?pembeli`).
  final bool katalog;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Web Koperasi NusaRempah',
    debugShowCheckedModeBanner: false,
    theme: temaWeb(),
    home: ListenableBuilder(
      listenable: sesi,
      builder: (context, _) => sesi.profil != null
          ? Kerangka(sesi: sesi, modeDemo: modeDemo)
          : katalog
          ? LayarKatalog(api: sesi.api)
          : batchAwal != null
          ? LayarPortalEksportir(api: sesi.api, awal: batchAwal!.isEmpty ? null : batchAwal)
          : portalAwal != null
          ? LayarPortalPetani(api: sesi.api, awalStruk: portalAwal!.isEmpty ? null : portalAwal)
          : LayarMasuk(sesi: sesi, modeDemo: modeDemo),
    ),
  );
}

class Kerangka extends StatefulWidget {
  const Kerangka({super.key, required this.sesi, this.modeDemo = false});
  final SesiWeb sesi;
  final bool modeDemo;

  @override
  State<Kerangka> createState() => _KerangkaState();
}

class _KerangkaState extends State<Kerangka> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final s = widget.sesi;
    final menu = menuUntuk(s);
    final i = _i.clamp(0, menu.length - 1);
    final p = s.profil!;
    final lebar = MediaQuery.sizeOf(context).width >= 900;
    final keluar = TextButton.icon(key: const Key('keluarWeb'), onPressed: () => s.keluar(), icon: const Icon(Icons.logout), label: const Text('Keluar'));
    final isi = KeyedSubtree(key: ValueKey(menu[i].judul), child: menu[i].halaman(s));
    return Listener(
      onPointerDown: (_) => s.aktivitas(),
      child: Focus(
        onKeyEvent: (_, _) {
          s.aktivitas();
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.white,
            title: Row(
              children: [
                const Icon(Icons.spa_outlined, color: Warna.teal),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    lebar ? 'NusaRempah · Web Koperasi' : 'NusaRempah',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                if (widget.modeDemo)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Lencana('DEMO', latar: Warna.kuning, warna: Warna.kuningTua),
                  ),
              ],
            ),
            actions: [
              if (lebar)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        p.nama,
                        key: const Key('namaWeb'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(p.peran.map(labelPeran).join(' · '), style: const TextStyle(fontSize: 12, color: Warna.abu)),
                    ],
                  ),
                ),
              if (lebar) keluar else IconButton(key: const Key('keluarWeb'), tooltip: 'Keluar', onPressed: () => s.keluar(), icon: const Icon(Icons.logout)),
              const SizedBox(width: 8),
            ],
          ),
          drawer: lebar
              ? null
              : Drawer(
                  child: ListView(
                    children: [
                      DrawerHeader(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(p.nama, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                            Text(p.peran.map(labelPeran).join(' · '), style: const TextStyle(color: Warna.abu)),
                          ],
                        ),
                      ),
                      for (final (j, m) in menu.indexed)
                        ListTile(
                          leading: Icon(m.ikon),
                          title: Text(m.judul),
                          selected: j == i,
                          onTap: () {
                            setState(() => _i = j);
                            Navigator.pop(context);
                          },
                        ),
                    ],
                  ),
                ),
          body: lebar
              ? Row(
                  children: [
                    NavigationRail(
                      key: const Key('menuWeb'),
                      extended: MediaQuery.sizeOf(context).width >= 1200,
                      selectedIndex: i,
                      labelType: MediaQuery.sizeOf(context).width >= 1200 ? NavigationRailLabelType.none : NavigationRailLabelType.all,
                      onDestinationSelected: (j) => setState(() => _i = j),
                      destinations: [for (final m in menu) NavigationRailDestination(icon: Icon(m.ikon), label: Text(m.judul))],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: isi),
                  ],
                )
              : isi,
        ),
      ),
    );
  }
}

/// Beranda: tugas hari ini dari semua peran web pengguna.
class Beranda extends StatelessWidget {
  const Beranda({super.key, required this.sesi});
  final SesiWeb sesi;

  Future<List<(String, String, bool)>> _tugas() async {
    final t = <(String, String, bool)>[];
    final a = sesi.api;
    if (sesi.punya('koreksi.setujui')) {
      final n = (await a.rpc('daftar_koreksi') as List).length;
      t.add(('$n koreksi transaksi menunggu persetujuan', 'Persetujuan', n > 0));
    }
    if (sesi.punya('petani.setujui_ubah_sensitif')) {
      final n = (await a.rpc('daftar_pengajuan_petani') as List).length;
      t.add(('$n perubahan data petani menunggu', 'Persetujuan', n > 0));
    }
    if (sesi.punya('petani.kelola')) {
      final n = (await a.rpc('daftar_petani', {'p_cari': null, 'p_hanya_ganda': true}) as List).length;
      t.add(('$n petani kemungkinan ganda perlu diperiksa', 'Petani', n > 0));
    }
    if (sesi.punya('opname.ttd_keuangan')) {
      final n = (await a.rpc('daftar_opname', {'p_status': 'menunggu_ttd'}) as List).length;
      t.add(('$n opname/saldo awal menunggu tanda tangan', 'Stok & opname', n > 0));
    }
    if (sesi.punya('bayar.kelola')) {
      final r = Map<String, dynamic>.from(await a.rpc('ringkasan_bayar', {'p_hari': 30}) as Map);
      final n = (r['lewat_8_hari'] as num).toInt();
      t.add(('$n transaksi belum lunas lebih dari 8 hari', 'Pembayaran', n > 0));
    }
    if (sesi.punya('dasbor.baca')) {
      final r = Map<String, dynamic>.from(await a.rpc('ringkasan_slip', {'p_hari': 30}) as Map);
      final persen = r['persen'] == null ? null : double.parse('${r['persen']}');
      final teks = persen == null
          ? 'Slip terkirim (30 hari): belum ada transaksi'
          : 'Slip terkirim (30 hari): ${persen.toStringAsFixed(1).replaceAll('.', ',')}% dari ${r['transaksi']} transaksi · target ≥ 95%';
      t.add((
        '$teks · ringkasan bulanan ${r['ringkasan_terkirim']}/${r['ringkasan_petani']} petani',
        'Beranda (pengumpul mengirim dari HP)',
        persen != null && persen < 95,
      ));
    }
    if (sesi.punya('dasbor.baca')) {
      final r = Map<String, dynamic>.from(await a.rpc('ringkasan_nota', {'p_hari': 30}) as Map);
      final ps = baris(r['per_sumber']);
      int n(String s) => (ps.where((x) => x['sumber'] == s).firstOrNull?['transaksi'] as num? ?? 0).toInt();
      final persen = r['persen_cocok'] == null ? null : double.parse('${r['persen_cocok']}');
      t.add((
        'Nota kertas (30 hari): ${n('kertas')} transaksi · aplikasi ${n('aplikasi')} · '
            '${persen == null ? 'belum ada pencocokan' : 'cocok ${persen.toStringAsFixed(1).replaceAll('.', ',')}% dari ${r['dicocokkan']} dicocokkan'}'
            ' · target ≥ 98% · akhir nota kertas ${formatTanggal(r['akhir_nota_kertas'])}',
        'Transaksi (gudang mencocokkan dari HP)',
        persen != null && persen < 98,
      ));
      // F7 / Gate 3: kesesuaian grading pengumpul vs cek ulang petugas mutu.
      final g = Map<String, dynamic>.from(await a.rpc('ringkasan_grading', {'p_hari': 30}) as Map);
      final pg = g['persen'] == null ? null : double.parse('${g['persen']}');
      final latih = [
        for (final x in baris(g['per_pengumpul']))
          if (x['perlu_pelatihan'] == true) x['pengumpul'],
      ];
      t.add((
        'Kesesuaian grading (30 hari): '
            '${pg == null ? 'belum ada cek ulang mutu' : '${pg.toStringAsFixed(1).replaceAll('.', ',')}% dari ${g['dicek']} karung dicek'}'
            ' · target ≥ 90%${latih.isEmpty ? '' : ' · pelatihan ulang: ${latih.join(', ')}'}',
        'Beranda · cek ulang oleh petugas mutu di HP',
        pg != null && pg < 90,
      ));
    }
    if (sesi.punya('dasbor.baca')) {
      final r = Map<String, dynamic>.from(await a.rpc('dasbor_mov', {'p_periode': null}) as Map);
      final ind = baris(r['indikator']);
      int n(String st) => ind.where((x) => x['status'] == st).length;
      final ok = n('tercapai_3') + n('tercapai_6');
      t.add((
        'MOV ${namaPeriode(r['periode'])}: $ok dari 7 indikator mencapai target 3 bulan (${n('tercapai_6')} sudah target 6 bulan)'
            '${n('tanpa_data') > 0 ? ' · ${n('tanpa_data')} belum ada data' : ''}',
        'Dasbor MOV',
        n('belum') > 0 || n('tanpa_data') > 0,
      ));
    }
    if (sesi.punya('aduan.kelola') || sesi.punya('aduan.baca_bayar')) {
      final d = baris(await a.rpc('daftar_aduan', {'p_status': null})).where((x) => x['status'] != 'selesai').toList();
      final lewat = d.where((x) => x['lewat_tenggat'] == true).length;
      t.add(('${d.length} pengaduan terbuka${lewat > 0 ? ' · $lewat lewat tenggat 3 hari kerja' : ''}', 'Pengaduan', lewat > 0));
    }
    if (sesi.punya('perangkat.kelola')) {
      final m = baris(await a.rpc('monitor_sinkron'));
      final lama = m.where((x) => x['terakhir_sinkron'] == null || DateTime.now().difference(DateTime.parse('${x['terakhir_sinkron']}')).inDays >= 5).length;
      t.add(('$lama HP belum sinkron ≥ 5 hari', 'Monitor sinkron', lama > 0));
      final ditolak = m.fold<int>(0, (s, x) => s + (x['ditolak_7h'] as num).toInt());
      t.add(('$ditolak kiriman HP ditolak (7 hari)', 'Monitor sinkron', ditolak > 0));
    }
    if (sesi.punya('cadangan.kelola') || sesi.punya('cadangan.baca')) {
      final r = Map<String, dynamic>.from(await a.rpc('status_cadangan') as Map);
      final l = r['lulus_terakhir'] as Map?;
      t.add((
        l == null
            ? 'Uji pemulihan cadangan belum pernah lulus · wajib tiap 3 bulan'
            : 'Uji pemulihan terakhir lulus ${formatTanggal(l['tanggal_uji'])} · berikutnya paling lambat ${formatTanggal(r['jatuh_tempo'])}',
        'Uji pemulihan',
        r['terlambat'] == true || r['rto_terpenuhi'] == false,
      ));
    }
    return t;
  }

  @override
  Widget build(BuildContext context) {
    final p = sesi.profil!;
    return MuatData(
      muat: _tugas,
      isi: (context, data, ulang) {
        final t = data as List<(String, String, bool)>;
        return Halaman(
          judul: 'Halo, ${p.nama}',
          keterangan: [p.peran.map(labelPeran).join(' · '), ?p.wilayah].join(' · '),
          aksi: [OutlinedButton.icon(onPressed: ulang, icon: const Icon(Icons.refresh), label: const Text('Muat ulang'))],
          isi: ListView(
            children: [
              Text('Tugas hari ini', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (t.isEmpty)
                const Card(
                  child: Padding(padding: EdgeInsets.all(16), child: Text('Tidak ada tugas untuk peran Anda saat ini.')),
                ),
              for (final (teks, menu, penting) in t)
                Card(
                  child: ListTile(
                    leading: Icon(penting ? Icons.error_outline : Icons.check_circle_outline, color: penting ? Warna.kuningTua : Warna.teal),
                    title: Text(teks),
                    subtitle: Text('Menu: $menu'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
