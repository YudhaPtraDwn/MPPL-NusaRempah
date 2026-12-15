import 'package:flutter/material.dart';
import 'package:nr_core/nr_core.dart';

import '../api.dart';
import 'penawaran_pembeli.dart';
import 'portal_eksportir.dart';
import 'umum_web.dart';

/// Satu entri katalog: satu komoditas dengan kelas yang tersedia.
class ProdukKatalog {
  const ProdukKatalog({required this.komoditas, required this.nama, required this.ringkas, required this.bentuk, required this.kegunaan, required this.kelas});
  final Komoditas komoditas;
  final String nama;
  final String ringkas;
  final String bentuk;
  final String kegunaan;
  final List<(Kelas, String)> kelas;
}

/// Isi katalog. Kriteria rinci tiap kelas mengikuti panduan mutu koperasi (berfoto) yang disahkan kepala mutu;
/// teks di sini hanya ringkasan untuk calon pembeli.
const katalogProduk = [
  ProdukKatalog(
    komoditas: Komoditas.cengkeh,
    nama: 'Cengkeh kering',
    ringkas: 'Bunga cengkeh yang dipetik, dijemur, dan dipilah petani anggota sebelum dibeli pengumpul koperasi.',
    bentuk: 'Utuh, curah dalam karung berlabel QR per batch',
    kegunaan: 'Rokok kretek, bumbu, minyak atsiri, farmasi',
    kelas: [
      (Kelas.a, 'Mutu terbaik: kering merata, utuh, bersih dari tangkai dan kotoran'),
      (Kelas.b, 'Mutu baik: kering, sebagian kecil berubah warna atau patah'),
      (Kelas.c, 'Mutu olahan: lebih banyak tangkai atau patah, cocok untuk penyulingan'),
    ],
  ),
  ProdukKatalog(
    komoditas: Komoditas.pala,
    nama: 'Pala biji',
    ringkas: 'Biji pala dari kebun petani anggota, dikeringkan dan dipilah sebelum dibeli pengumpul koperasi.',
    bentuk: 'Biji kering, curah dalam karung berlabel QR per batch',
    kegunaan: 'Bumbu, industri makanan, minyak atsiri',
    kelas: [
      (Kelas.a, 'Mutu terbaik: biji utuh, kering, bersih'),
      (Kelas.b, 'Mutu baik: kering, sebagian kecil cacat bentuk atau warna'),
      (Kelas.c, 'Mutu olahan: banyak yang pecah atau cacat, cocok untuk penyulingan'),
    ],
  ),
];

/// Nilai unik yang bisa dibuktikan dari cara kerja sistem (bukan klaim pemasaran).
const nilaiUnik = [
  (Icons.qr_code_2, 'Tertelusur sampai kebun', 'Setiap karung berlabel QR batch. Pindai atau ketik kodenya untuk melihat desa dan luas lahan petani asal.'),
  (
    Icons.rule,
    'Kelas mutu seragam',
    'Satu batch = satu komoditas dan satu kelas. Pengumpul menilai dengan panduan foto, lalu petugas mutu memeriksa ulang sampel karung tanpa melihat kelas awal.',
  ),
  (Icons.scale, 'Berat ditimbang ulang', 'Setiap karung ditimbang ulang di gudang sebelum masuk batch. Selisih di atas ambang ditandai dan diperiksa.'),
  (
    Icons.handshake_outlined,
    'Harga adil untuk petani',
    'Harga per kelas diumumkan terbuka dan petani menerima slip setiap transaksi. Pembayaran ke petani dipantau supaya tepat waktu.',
  ),
  (
    Icons.fact_check_outlined,
    'Masukan pembeli dipakai',
    'Hasil penerimaan Anda (turun kelas, ditolak, beserta alasannya) dicatat per batch dan dipakai melatih ulang penilai mutu.',
  ),
  (Icons.verified_user_outlined, 'Data petani dilindungi', 'Asal batch ditampilkan tanpa nama lengkap dan kontak petani, sesuai kebijakan data koperasi.'),
];

/// Halaman publik untuk calon pembeli & eksportir: katalog komoditas per kelas dan nilai unik koperasi.
/// Sengaja tanpa stok dan harga langsung (portal pembeli lengkap berada di luar lingkup pilot).
class LayarKatalog extends StatelessWidget {
  const LayarKatalog({super.key, required this.api});
  final Api api;

  void _telusur(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayarPortalEksportir(api: api)));

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).textTheme;
    final lebar = MediaQuery.sizeOf(context).width;
    final kolom = lebar >= 900 ? 3 : (lebar >= 600 ? 2 : 1);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Katalog rempah NusaRempah'),
        actions: [if (lebar >= 600) TextButton.icon(onPressed: () => _telusur(context), icon: const Icon(Icons.search), label: const Text('Telusur batch'))],
      ),
      body: SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Pembuka
                  Container(
                    key: const Key('katalogPembuka'),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(color: Warna.teal, borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cengkeh dan pala dari petani Maluku, Sulawesi Utara, dan NTT',
                          style: tema.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Dibeli langsung dari petani anggota koperasi, dipilah per kelas mutu, dan dapat ditelusuri sampai kebun asalnya.',
                          style: tema.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: 0.9)),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          key: const Key('katalogKeTelusur'),
                          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Warna.teal, minimumSize: const Size(0, 48)),
                          onPressed: () => _telusur(context),
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('Sudah punya karung? Telusuri kode batch'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  Text(
                    'Katalog',
                    style: tema.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: Warna.navy),
                  ),
                  const SizedBox(height: 4),
                  const Text('Dijual per batch: satu komoditas dan satu kelas mutu dalam karung berlabel QR.', style: TextStyle(color: Warna.abu)),
                  const SizedBox(height: 12),
                  _Grid(kolom: lebar >= 760 ? 2 : 1, children: [for (final p in katalogProduk) _KartuProduk(p)]),
                  const SizedBox(height: 32),
                  Text(
                    'Yang membedakan rempah kami',
                    style: tema.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: Warna.navy),
                  ),
                  const SizedBox(height: 12),
                  _Grid(
                    kolom: kolom,
                    children: [for (final n in nilaiUnik) _KartuNilai(ikon: n.$1, judul: n.$2, isi: n.$3)],
                  ),
                  const SizedBox(height: 32),
                  Text(
                    'Bukti mutu dari data koperasi',
                    style: tema.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: Warna.navy),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Angka bulan yang sudah dikunci admin koperasi, sama dengan yang dilaporkan ke pengurus. Bulan berjalan tidak ditampilkan.',
                    style: TextStyle(color: Warna.abu),
                  ),
                  const SizedBox(height: 12),
                  BuktiMutu(api: api),
                  const SizedBox(height: 32),
                  PanelPenawaran(api: api),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.kolom, required this.children});
  final int kolom;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final baris = <Widget>[];
    for (var i = 0; i < children.length; i += kolom) {
      final isi = children.sublist(i, (i + kolom).clamp(0, children.length));
      baris.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = 0; j < kolom; j++) ...[if (j > 0) const SizedBox(width: 12), Expanded(child: j < isi.length ? isi[j] : const SizedBox())],
            ],
          ),
        ),
      );
      if (i + kolom < children.length) baris.add(const SizedBox(height: 12));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: baris);
  }
}

class _KartuProduk extends StatelessWidget {
  const _KartuProduk(this.p);
  final ProdukKatalog p;

  @override
  Widget build(BuildContext context) => Card(
    key: Key('produk_${p.komoditas.kode}'),
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                backgroundColor: Warna.tealMuda,
                child: Icon(Icons.spa_outlined, color: Warna.teal),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(p.nama, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(p.ringkas),
          const SizedBox(height: 12),
          _Info('Bentuk', p.bentuk),
          _Info('Kegunaan', p.kegunaan),
          const Divider(height: 24),
          for (final (k, ket) in p.kelas)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Lencana('Kelas ${k.kode}'),
                  const SizedBox(width: 8),
                  Expanded(child: Text(ket, style: const TextStyle(fontSize: 14))),
                ],
              ),
            ),
          const SizedBox(height: 4),
          const Text('Kriteria rinci per kelas mengikuti panduan mutu berfoto koperasi.', style: TextStyle(color: Warna.abu, fontSize: 13)),
        ],
      ),
    ),
  );
}

class _Info extends StatelessWidget {
  const _Info(this.label, this.isi);
  final String label;
  final String isi;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: isi),
        ],
      ),
    ),
  );
}

class _KartuNilai extends StatelessWidget {
  const _KartuNilai({required this.ikon, required this.judul, required this.isi});
  final IconData ikon;
  final String judul;
  final String isi;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ikon, color: Warna.teal, size: 28),
          const SizedBox(height: 10),
          Text(
            judul,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: Warna.navy),
          ),
          const SizedBox(height: 6),
          Text(isi, style: const TextStyle(fontSize: 14, height: 1.4)),
        ],
      ),
    ),
  );
}
