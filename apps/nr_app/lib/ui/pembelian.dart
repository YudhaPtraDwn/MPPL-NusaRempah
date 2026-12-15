import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nr_core/nr_core.dart';

import '../data/backend.dart';
import '../state/app_state.dart';
import '../state/data_lapangan.dart';
import 'bayar.dart';
import 'panduan.dart';
import 'struk.dart';
import 'tema.dart';
import 'umum.dart';

/// Bagian "Pembelian" untuk pengumpul: Riwayat · Petani · Bayar & fee.
class TabPembelian extends StatelessWidget {
  const TabPembelian({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Column(
      children: [
        const Material(
          color: Colors.white,
          child: TabBar(
            tabs: [
              Tab(text: 'Riwayat'),
              Tab(text: 'Petani'),
              Tab(text: 'Bayar & fee'),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            children: [
              RiwayatTransaksi(state: state),
              DaftarPetani(state: state),
              TabBayarFee(state: state),
            ],
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Petani
// ---------------------------------------------------------------------------

class DaftarPetani extends StatefulWidget {
  const DaftarPetani({super.key, required this.state});
  final AppState state;

  @override
  State<DaftarPetani> createState() => _DaftarPetaniState();
}

class _DaftarPetaniState extends State<DaftarPetani> {
  String _cari = '';

  @override
  Widget build(BuildContext context) {
    final d = widget.state.data;
    final q = _cari.toLowerCase();
    final daftar = d.petani
        .where((p) => q.isEmpty || p.nama.toLowerCase().contains(q) || p.desa.toLowerCase().contains(q) || (p.kode ?? '').toLowerCase().contains(q))
        .toList();
    return Scaffold(
      floatingActionButton: widget.state.punya(Izin.petaniDaftar)
          ? FloatingActionButton.extended(
              key: const Key('daftarPetaniBaru'),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FormPetani(state: widget.state))),
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Daftar petani'),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          TextField(
            key: const Key('cariPetani'),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama, desa, atau kode'),
            onChanged: (v) => setState(() => _cari = v),
          ),
          const SizedBox(height: 12),
          if (daftar.isEmpty)
            Kosong(
              ikon: Icons.people_outline,
              judul: d.petani.isEmpty ? 'Belum ada petani binaan' : 'Tidak ditemukan',
              pesan: d.petani.isEmpty ? 'Daftarkan petani dengan persetujuannya. Bisa tanpa sinyal.' : 'Coba kata lain.',
            ),
          for (final p in daftar)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  key: Key('petani_${p.nama}'),
                  title: Text(p.nama, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${p.kode ?? 'Kode menyusul'} · ${p.desa}'),
                  trailing: LabelKirim(p.status),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DetailPetani(state: widget.state, petaniId: p.id),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class FormPetani extends StatefulWidget {
  const FormPetani({super.key, required this.state});
  final AppState state;

  @override
  State<FormPetani> createState() => _FormPetaniState();
}

class _FormPetaniState extends State<FormPetani> {
  final _nama = TextEditingController();
  final _desa = TextEditingController();
  final _hp = TextEditingController();
  final _luas = TextEditingController();
  Komoditas _komoditas = Komoditas.cengkeh;
  bool _setuju = false;
  String? _galat;

  @override
  void dispose() {
    for (final c in [_nama, _desa, _hp, _luas]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _simpan() async {
    final nama = _nama.text.trim(), desa = _desa.text.trim(), hp = _hp.text.trim();
    final luas = double.tryParse(_luas.text.trim().replaceAll(',', '.'));
    String? g;
    if (nama.length < 2) g = 'Nama petani wajib diisi.';
    if (g == null && desa.length < 2) g = 'Desa wajib diisi.';
    if (g == null && hp.isNotEmpty && !RegExp(r'^(\+?62|0)8\d{7,12}$').hasMatch(hp.replaceAll(RegExp(r'[\s-]'), ''))) {
      g = 'Nomor HP tidak valid. Contoh: 0812 3456 7890.';
    }
    if (g == null && (luas == null || luas <= 0 || luas >= 1000)) g = 'Luas kebun wajib diisi dalam hektare, contoh 1,5.';
    if (g == null && !_setuju) g = 'Petani harus menyetujui penggunaan datanya.';
    if (g != null) return setState(() => _galat = g);
    final d = widget.state.data;
    final mirip = d.petaniMirip(nama, desa, hp.replaceAll(RegExp(r'[\s-]'), ''));
    if (mirip.isNotEmpty &&
        !await konfirmasi(
          context,
          judul: 'Mungkin sudah terdaftar',
          isi: 'Sudah ada ${mirip.first.nama} (${mirip.first.desa}). Tetap daftarkan sebagai petani baru? Admin akan meninjau data ganda.',
          ya: 'Tetap daftarkan',
        )) {
      return;
    }
    final id = await d.daftarPetani(nama: nama, desa: desa, noHp: hp.replaceAll(RegExp(r'[\s-]'), ''), lahan: [(_komoditas, luas!)]);
    widget.state.sinkron();
    if (!mounted) return;
    pesanSingkat(context, 'Petani $nama tersimpan.');
    Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Daftar petani baru')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          key: const Key('namaPetani'),
          controller: _nama,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Nama lengkap'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('desaPetani'),
          controller: _desa,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Desa'),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('hpPetani'),
          controller: _hp,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Nomor HP/WhatsApp (boleh kosong)', helperText: 'Untuk slip transaksi'),
        ),
        const JudulBagian('Kebun'),
        PilihChip<Komoditas>(pilihan: Komoditas.values, label: (k) => k.label, terpilih: _komoditas, onPilih: (k) => setState(() => _komoditas = k)),
        const SizedBox(height: 12),
        TextField(
          key: const Key('luasKebun'),
          controller: _luas,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Luas kebun (hektare)', suffixText: 'ha'),
        ),
        const SizedBox(height: 12),
        Card(
          child: CheckboxListTile(
            key: const Key('setuju'),
            value: _setuju,
            onChanged: (v) => setState(() => _setuju = v ?? false),
            title: const Text('Petani setuju datanya dipakai koperasi'),
            subtitle: const Text('Hanya untuk transaksi, pembayaran, dan laporan koperasi. Bisa ditarik lewat pendamping.'),
          ),
        ),
        if (_galat != null) ...[
          const SizedBox(height: 12),
          Text(
            _galat!,
            key: const Key('galatForm'),
            style: const TextStyle(color: Warna.merah),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(key: const Key('simpanPetani'), onPressed: _simpan, child: const Text('Simpan')),
      ],
    ),
  );
}

class DetailPetani extends StatelessWidget {
  const DetailPetani({super.key, required this.state, required this.petaniId});
  final AppState state;
  final String petaniId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final p = state.data.cariPetani(petaniId);
      if (p == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Petani tidak ditemukan')),
        );
      }
      final trx = state.data.transaksi.where((t) => t.petaniId == p.id).toList();
      return Scaffold(
        appBar: AppBar(title: Text(p.nama)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(p.kode ?? 'Kode anggota menyusul setelah sinkron', style: const TextStyle(color: Warna.abu)),
                        ),
                        LabelKirim(p.status),
                      ],
                    ),
                    const SizedBox(height: 8),
                    BarisInfo('Desa', p.desa),
                    BarisInfo('Nomor HP', p.noHp ?? '-'),
                    for (final l in p.lahan) BarisInfo('Kebun', '${l.komoditas.label} · ${l.luasHa.toStringAsFixed(2).replaceAll('.', ',')} ha'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (state.punya(Izin.transaksiCatat) && p.status != StatusKirim.ditolak)
              FilledButton.icon(
                key: const Key('catatUntukPetani'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => LayarCatat(state: state, petaniAwal: p),
                  ),
                ),
                icon: const Icon(Icons.add),
                label: const Text('Catat pembelian'),
              ),
            const SizedBox(height: 8),
            if (state.punya(Izin.petaniUbahKontak) && p.status == StatusKirim.terkirim)
              OutlinedButton.icon(onPressed: () => _ubahKontak(context, p), icon: const Icon(Icons.edit_outlined), label: const Text('Ubah desa / nomor HP')),
            const SizedBox(height: 8),
            if (state.punya(Izin.petaniAjukanUbahSensitif) && p.status == StatusKirim.terkirim)
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FormAjukanPetani(state: state, petani: p),
                  ),
                ),
                icon: const Icon(Icons.verified_user_outlined),
                label: const Text('Ajukan ubah nama / rekening'),
              ),
            const JudulBagian('Transaksi'),
            if (trx.isEmpty) const Text('Belum ada transaksi.', style: TextStyle(color: Warna.abu)),
            for (final t in trx) KartuTransaksi(state: state, t: t),
          ],
        ),
      );
    },
  );

  Future<void> _ubahKontak(BuildContext context, PetaniV p) async {
    final desa = TextEditingController(text: p.desa);
    final hp = TextEditingController(text: p.noHp ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ubah kontak'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: desa,
              decoration: const InputDecoration(labelText: 'Desa'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: hp,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Nomor HP'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Simpan')),
        ],
      ),
    );
    if (ok == true && desa.text.trim().length >= 2) {
      await state.data.ubahKontakPetani(p.id, desa: desa.text, noHp: hp.text.replaceAll(RegExp(r'[\s-]'), ''));
      state.sinkron();
    }
  }
}

class FormAjukanPetani extends StatefulWidget {
  const FormAjukanPetani({super.key, required this.state, required this.petani});
  final AppState state;
  final PetaniV petani;

  @override
  State<FormAjukanPetani> createState() => _FormAjukanPetaniState();
}

class _FormAjukanPetaniState extends State<FormAjukanPetani> {
  String _jenis = 'nama';
  final _nama = TextEditingController();
  final _bank = TextEditingController();
  final _nomor = TextEditingController();
  final _atasNama = TextEditingController();
  final _ket = TextEditingController();
  String? _galat;

  Future<void> _kirim() async {
    final Map<String, String> nilai = _jenis == 'nama'
        ? {'nama': _nama.text.trim()}
        : {'bank': _bank.text.trim(), 'nomor': _nomor.text.trim(), 'atas_nama': _atasNama.text.trim()};
    if (nilai.values.any((v) => v.length < 2) || (_jenis == 'rekening' && nilai['nomor']!.length < 5)) {
      return setState(() => _galat = 'Lengkapi semua isian.');
    }
    await widget.state.data.ajukanUbahPetani(widget.petani.id, _jenis, nilai, _ket.text.trim());
    widget.state.sinkron();
    if (!mounted) return;
    pesanSingkat(context, 'Pengajuan dikirim ke admin untuk disetujui.');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajukan perubahan')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Nama dan rekening petani hanya berubah setelah disetujui admin.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        PilihChip<String>(
          pilihan: const ['nama', 'rekening'],
          label: (j) => j == 'nama' ? 'Nama' : 'Rekening bank',
          terpilih: _jenis,
          onPilih: (j) => setState(() => _jenis = j),
        ),
        const SizedBox(height: 12),
        if (_jenis == 'nama')
          TextField(
            controller: _nama,
            decoration: const InputDecoration(labelText: 'Nama baru'),
          )
        else ...[
          TextField(
            controller: _bank,
            decoration: const InputDecoration(labelText: 'Bank'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nomor,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Nomor rekening'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _atasNama,
            decoration: const InputDecoration(labelText: 'Atas nama'),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _ket,
          decoration: const InputDecoration(labelText: 'Keterangan (boleh kosong)'),
        ),
        if (_galat != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_galat!, style: const TextStyle(color: Warna.merah)),
          ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _kirim, child: const Text('Kirim pengajuan')),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Catat pembelian (F2)
// ---------------------------------------------------------------------------

class LayarCatat extends StatefulWidget {
  const LayarCatat({super.key, required this.state, this.petaniAwal});
  final AppState state;
  final PetaniV? petaniAwal;

  @override
  State<LayarCatat> createState() => _LayarCatatState();
}

class _LayarCatatState extends State<LayarCatat> {
  PetaniV? _petani;
  Komoditas _komoditas = Komoditas.cengkeh;
  Kelas? _kelas;
  final Set<AlasanMutu> _alasan = {};
  final _berat = TextEditingController();
  final _noNota = TextEditingController();
  String? _galat;
  bool _menyimpan = false;

  @override
  void initState() {
    super.initState();
    _petani = widget.petaniAwal;
    if (_petani != null && _petani!.lahan.isNotEmpty) _komoditas = _petani!.lahan.first.komoditas;
  }

  @override
  void dispose() {
    _berat.dispose();
    _noNota.dispose();
    super.dispose();
  }

  Future<void> _pilihPetani() async {
    final s = widget.state;
    var p = await showModalBottomSheet<PetaniV>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _PemilihPetani(daftar: s.data.petani.where((p) => p.status != StatusKirim.ditolak).toList(), bolehDaftar: s.punya(Izin.petaniDaftar)),
    );
    if (identical(p, _PemilihPetani.daftarBaru)) {
      if (!mounted) return;
      final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => FormPetani(state: s)));
      p = id == null ? null : s.data.petani.where((x) => x.id == id).firstOrNull;
    }
    final dipilih = p;
    if (dipilih != null) {
      setState(() {
        _petani = dipilih;
        if (dipilih.lahan.isNotEmpty) _komoditas = dipilih.lahan.first.komoditas;
      });
    }
  }

  Future<void> _simpan() async {
    final s = widget.state;
    final d = s.data;
    final gram = bacaKg(_berat.text);
    final harga = d.hargaBerlaku(_komoditas, s.sekarang());
    if (_petani == null) return setState(() => _galat = 'Pilih petani dulu.');
    if (_kelas == null) return setState(() => _galat = 'Pilih kelas mutu.');
    if (gram == null) return setState(() => _galat = 'Isi berat dalam kg, contoh 12,5.');
    if (harga == null) return setState(() => _galat = 'Belum ada harga acuan ${_komoditas.label}. Sinkron dulu atau hubungi admin.');
    var konfirm = false;
    var masalah = periksaTransaksi(
      beratGram: gram,
      kelas: _kelas!,
      alasan: _alasan.toList(),
      hargaPerKg: harga.perKg(_kelas!),
      p: s.parameter,
      beratBesarDikonfirmasi: false,
    );
    if (masalah == 'perlu_konfirmasi_berat') {
      konfirm = await konfirmasi(
        context,
        judul: 'Berat di atas ${s.parameter.batasBeratKg} kg',
        isi: 'Berat ${formatKg(gram)} melebihi batas biasa. Pastikan timbangan benar. Lanjutkan?',
        ya: 'Ya, berat benar',
      );
      if (!konfirm) return;
      masalah = null;
    }
    if (masalah != null) {
      return setState(
        () => _galat = switch (masalah) {
          'input_tidak_valid:berat' => 'Berat harus lebih dari 0.',
          'input_tidak_valid:alasan_mutu' => 'Kelas B atau C wajib memilih alasan mutu.',
          _ => 'Periksa isian.',
        },
      );
    }
    if (!mounted) return;
    setState(() => _menyimpan = true);
    final t = await d.catatTransaksi(
      petani: _petani!,
      komoditas: _komoditas,
      kelas: _kelas!,
      alasan: _alasan.toList(),
      beratGram: gram,
      harga: harga,
      beratBesarDikonfirmasi: konfirm,
      noNota: _noNota.text,
    );
    s.sinkron();
    if (!mounted) return;
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => LayarStruk(state: s, transaksiId: t.id, baru: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final d = s.data;
    final harga = d.hargaBerlaku(_komoditas, s.sekarang());
    final gram = bacaKg(_berat.text);
    final perKg = (harga != null && _kelas != null) ? harga.perKg(_kelas!) : null;
    final total = (perKg != null && gram != null && gram > 0) ? hitungTotal(beratGram: gram, hargaPerKg: perKg) : null;
    final kedaluwarsa =
        harga != null && hargaKedaluwarsa(berlakuSampai: harga.sampai.add(const Duration(days: 1)), waktuTransaksi: s.sekarang(), p: s.parameter);
    return Scaffold(
      appBar: AppBar(title: const Text('Catat pembelian')),
      body: ListView(
        key: const Key('formCatat'),
        padding: const EdgeInsets.all(16),
        children: [
          if (s.sesi?.nonaktif ?? false)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Spanduk(warna: Warna.merahMuda, teks: Warna.merah, ikon: Icons.block, pesan: 'Akun dinonaktifkan admin. Pencatatan baru dihentikan.'),
            ),
          Card(
            child: ListTile(
              key: const Key('pilihPetani'),
              leading: const Icon(Icons.person_outline),
              title: Text(_petani?.nama ?? 'Pilih petani'),
              subtitle: Text(_petani == null ? 'Wajib' : '${_petani!.kode ?? 'Kode menyusul'} · ${_petani!.desa}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pilihPetani,
            ),
          ),
          const JudulBagian('Komoditas'),
          PilihChip<Komoditas>(pilihan: Komoditas.values, label: (k) => k.label, terpilih: _komoditas, onPilih: (k) => setState(() => _komoditas = k)),
          Row(
            children: [
              const Expanded(child: JudulBagian('Kelas mutu')),
              TextButton.icon(
                key: const Key('bukaPanduan'),
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Lihat panduan'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => LayarHargaPanduan(state: s, komoditas: _komoditas),
                  ),
                ),
              ),
            ],
          ),
          PilihChip<Kelas>(
            awalanKunci: 'kelas_',
            pilihan: Kelas.values,
            label: (k) => perKgLabel(harga, k),
            terpilih: _kelas,
            onPilih: (k) => setState(() {
              _kelas = k;
              if (!k.butuhAlasan) _alasan.clear();
            }),
          ),
          if (_kelas?.butuhAlasan ?? false) ...[
            const JudulBagian('Alasan mutu (wajib)'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in AlasanMutu.values)
                  FilterChip(
                    key: Key('alasan_${a.kode}'),
                    label: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Text(a.label, style: const TextStyle(fontSize: 15)),
                    ),
                    selected: _alasan.contains(a),
                    onSelected: (v) => setState(() => v ? _alasan.add(a) : _alasan.remove(a)),
                  ),
              ],
            ),
          ],
          const JudulBagian('Berat timbang'),
          TextField(
            key: const Key('berat'),
            controller: _berat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(suffixText: 'kg', hintText: '0,0'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('noNotaTrx'),
            controller: _noNota,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9/-]')), LengthLimitingTextInputFormatter(20)],
            decoration: const InputDecoration(labelText: 'Nomor nota kertas (hanya saat uji paralel, boleh kosong)', isDense: true),
          ),
          const SizedBox(height: 12),
          Card(
            color: Warna.tealMuda,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BarisInfo(
                    'Harga/kg',
                    perKg == null ? (harga == null ? 'Belum ada harga acuan' : 'Pilih kelas') : '${formatRupiah(perKg)} (versi ${harga!.versi})',
                  ),
                  BarisInfo('Total bayar', total == null ? '-' : formatRupiah(total), tebal: true),
                  if (kedaluwarsa)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Harga acuan sudah lewat masa berlakunya. Transaksi tetap sah dan akan ditinjau; segera sinkron.',
                        style: TextStyle(color: Warna.kuningTua, fontSize: 13),
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Harga dari tabel koperasi, tidak bisa diubah pengumpul.', style: TextStyle(fontSize: 12, color: Warna.abu)),
                  ),
                ],
              ),
            ),
          ),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _galat!,
                key: const Key('galatCatat'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('simpanTransaksi'),
            onPressed: _menyimpan || (s.sesi?.nonaktif ?? false) ? null : _simpan,
            child: const Text('Simpan & tampilkan struk'),
          ),
        ],
      ),
    );
  }
}

String perKgLabel(HargaV? h, Kelas k) => h == null ? k.kode : '${k.kode} · ${formatRupiah(h.perKg(k))}';

class _PemilihPetani extends StatefulWidget {
  const _PemilihPetani({required this.daftar, required this.bolehDaftar});
  final List<PetaniV> daftar;
  final bool bolehDaftar;

  /// Penanda "daftarkan petani baru" (bukan petani sungguhan).
  static const daftarBaru = PetaniV(id: '__daftar_baru__', nama: '', desa: '');

  @override
  State<_PemilihPetani> createState() => _PemilihPetaniState();
}

class _PemilihPetaniState extends State<_PemilihPetani> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final daftar = widget.daftar.where((p) => q.isEmpty || p.nama.toLowerCase().contains(q) || p.desa.toLowerCase().contains(q)).toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * .75,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  autofocus: false,
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari petani'),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              if (widget.bolehDaftar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('daftarDariPilih'),
                      onPressed: () => Navigator.pop(context, _PemilihPetani.daftarBaru),
                      icon: const Icon(Icons.person_add_alt),
                      label: const Text('Daftar petani baru'),
                    ),
                  ),
                ),
              Expanded(
                child: daftar.isEmpty
                    ? Kosong(
                        ikon: Icons.people_outline,
                        judul: widget.daftar.isEmpty ? 'Belum ada petani binaan' : 'Tidak ditemukan',
                        pesan: widget.bolehDaftar ? 'Ketuk "Daftar petani baru" di atas. Bisa tanpa sinyal.' : 'Hubungi admin koperasi.',
                      )
                    : ListView(
                        children: [
                          for (final p in daftar)
                            ListTile(key: Key('pilih_${p.nama}'), title: Text(p.nama), subtitle: Text(p.desa), onTap: () => Navigator.pop(context, p)),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Riwayat, detail, koreksi
// ---------------------------------------------------------------------------

class RiwayatTransaksi extends StatelessWidget {
  const RiwayatTransaksi({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final trx = state.data.transaksi;
    if (trx.isEmpty) {
      return const Kosong(
        ikon: Icons.receipt_long_outlined,
        judul: 'Belum ada transaksi',
        pesan: 'Transaksi yang dicatat tampil di sini, juga saat belum terkirim.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [for (final t in trx) KartuTransaksi(state: state, t: t)],
    );
  }
}

class KartuTransaksi extends StatelessWidget {
  const KartuTransaksi({super.key, required this.state, required this.t});
  final AppState state;
  final TransaksiV t;

  @override
  Widget build(BuildContext context) {
    final k = state.data.koreksi.where((k) => k.transaksiId == t.id).lastOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          key: Key('trx_${t.kodeStruk}'),
          title: Text('${t.petaniNama} · ${formatRupiah(t.total)}', style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${t.komoditas.label} ${t.kelas.kode} · ${formatKg(t.beratGram)} · ${formatWaktu(t.waktu)}'),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  LabelKirim(t.status),
                  if (t.dikoreksi) const Pil('Dikoreksi', ikon: Icons.edit_note),
                  if (t.diterimaGudang) const Pil('Diterima gudang', ikon: Icons.warehouse_outlined),
                  if (k?.status == 'menunggu' || k?.status == 'menunggu_keuangan')
                    const Pil('Koreksi menunggu', latar: Warna.kuning, warna: Warna.kuningTua, ikon: Icons.hourglass_empty),
                  if (state.data.statusBayar[t.id] case final b?)
                    Pil(
                      b.label,
                      key: Key('bayar_${t.kodeStruk}'),
                      ikon: b.status == 'dibayar' ? Icons.check_circle_outline : Icons.payments_outlined,
                      latar: b.status == 'dibayar' ? Warna.tealMuda : Warna.kuning,
                      warna: b.status == 'dibayar' ? Warna.teal : Warna.kuningTua,
                    ),
                ],
              ),
            ],
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DetailTransaksi(state: state, transaksiId: t.id),
            ),
          ),
        ),
      ),
    );
  }
}

class DetailTransaksi extends StatelessWidget {
  const DetailTransaksi({super.key, required this.state, required this.transaksiId});
  final AppState state;
  final String transaksiId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final d = state.data;
      final t = d.cariTransaksi(transaksiId);
      if (t == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Transaksi tidak ditemukan')),
        );
      }
      final daftarK = d.koreksi.where((k) => k.transaksiId == t.id).toList();
      final menunggu = d.koreksiMenunggu(t.id);
      return Scaffold(
        appBar: AppBar(title: Text('Struk ${t.kodeStruk}')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LabelKirim(t.status),
                    if (t.galat != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(pesanTolakTeks(t.galat), style: const TextStyle(color: Warna.merah)),
                      ),
                    BarisInfo('Petani', t.petaniNama),
                    BarisInfo('Komoditas', '${t.komoditas.label} · kelas ${t.kelas.kode}'),
                    if (t.alasan.isNotEmpty) BarisInfo('Alasan mutu', t.alasan.map((a) => a.label).join(', ')),
                    BarisInfo('Berat', formatKg(t.beratGram)),
                    if (t.hargaPerKg > 0) BarisInfo('Harga/kg', formatRupiah(t.hargaPerKg)),
                    BarisInfo('Total', formatRupiah(t.total), tebal: true),
                    BarisInfo('Waktu', formatWaktu(t.waktu)),
                    BarisInfo('Dicetak', '${d.jumlahCetak(t.id)} kali'),
                    BarisInfo('Slip WhatsApp', d.slipTransaksi(t.id) == 0 ? 'Belum dikirim' : '${d.slipTransaksi(t.id)} kali'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (final k in d.koreksi.where((k) => k.transaksiId == t.id && k.status == 'disetujui'))
              if (!d.slipKoreksiTerkirim(k.id))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: FilledButton.icon(
                    key: const Key('kirimSlipKoreksi'),
                    onPressed: () async {
                      if (await kirimWhatsApp(context, d.cariPetani(t.petaniId)?.noHp, teksSlipKoreksi(t, latihan: state.latihan))) {
                        await d.catatSlip(koreksiId: k.id);
                      }
                    },
                    icon: const Icon(Icons.chat_outlined),
                    label: const Text('Kirim slip koreksi ke petani'),
                  ),
                ),
            FilledButton.icon(
              key: const Key('lihatStruk'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => LayarStruk(state: state, transaksiId: t.id),
                ),
              ),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('Struk & kirim slip (SALINAN)'),
            ),
            const SizedBox(height: 8),
            if (state.punya(Izin.koreksiAjukan) && t.status == StatusKirim.terkirim && menunggu == null)
              OutlinedButton.icon(
                key: const Key('ajukanKoreksi'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FormKoreksi(state: state, t: t),
                  ),
                ),
                icon: const Icon(Icons.edit_note),
                label: const Text('Ajukan koreksi'),
              ),
            if (t.status == StatusKirim.tertunda)
              const Text('Koreksi bisa diajukan setelah transaksi terkirim ke server.', style: TextStyle(color: Warna.abu, fontSize: 13)),
            if (daftarK.isNotEmpty) const JudulBagian('Koreksi'),
            for (final k in daftarK)
              Card(
                child: ListTile(
                  title: Text('${k.jenis.label}: ${_ringkasNilai(k)}'),
                  subtitle: Text(
                    [
                      switch (k.status) {
                        'menunggu' => 'Menunggu persetujuan admin',
                        'menunggu_keuangan' => 'Disetujui admin, menunggu keuangan (sudah dibayar)',
                        'disetujui' => 'Disetujui',
                        'ditolak' => 'Ditolak',
                        _ => 'Ditarik',
                      },
                      if (k.alasanKeputusan != null) k.alasanKeputusan!,
                      if (k.kirim != StatusKirim.terkirim) (k.kirim == StatusKirim.ditolak ? pesanTolakTeks(k.galat) : 'Belum terkirim'),
                    ].join(' · '),
                  ),
                  trailing: k.status == 'menunggu' && k.kirim == StatusKirim.terkirim
                      ? TextButton(
                          key: const Key('tarikKoreksi'),
                          onPressed: () async {
                            if (await konfirmasi(context, judul: 'Tarik pengajuan?', isi: 'Pengajuan koreksi ini dibatalkan.', ya: 'Tarik')) {
                              await state.data.tarikKoreksi(k.id);
                              state.sinkron();
                            }
                          },
                          child: const Text('Tarik'),
                        )
                      : null,
                ),
              ),
          ],
        ),
      );
    },
  );

  String _ringkasNilai(KoreksiV k) => switch (k.jenis) {
    JenisKoreksi.berat => formatKg((k.nilaiBaru['berat_gram'] as num).toInt()),
    JenisKoreksi.kelas => 'kelas ${k.nilaiBaru['kelas']}',
    JenisKoreksi.petani => state.data.cariPetani('${k.nilaiBaru['petani_id']}')?.nama ?? 'petani lain',
    JenisKoreksi.lainnya => 'lihat keterangan',
  };
}

String pesanTolakTeks(String? kode) => kode == null ? '' : pesanTolak(kode);

class FormKoreksi extends StatefulWidget {
  const FormKoreksi({super.key, required this.state, required this.t});
  final AppState state;
  final TransaksiV t;

  @override
  State<FormKoreksi> createState() => _FormKoreksiState();
}

class _FormKoreksiState extends State<FormKoreksi> {
  JenisKoreksi _jenis = JenisKoreksi.berat;
  final _berat = TextEditingController();
  Kelas? _kelas;
  PetaniV? _petani;
  final _ket = TextEditingController();
  String? _foto;
  String? _galat;

  Future<void> _ambilFoto() async {
    final picker = ImagePicker();
    XFile? f;
    try {
      f = await picker.pickImage(source: ImageSource.camera, maxWidth: 1024, imageQuality: 55);
    } catch (_) {
      f = await picker.pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 55);
    }
    if (f == null) return;
    final b = await f.readAsBytes();
    if (b.length > 380000) return setState(() => _galat = 'Foto terlalu besar. Ambil ulang dari jarak lebih dekat.');
    setState(() {
      _foto = base64Encode(b);
      _galat = null;
    });
  }

  Future<void> _kirim() async {
    final Map<String, dynamic> nilai;
    switch (_jenis) {
      case JenisKoreksi.berat:
        final g = bacaKg(_berat.text);
        if (g == null || g <= 0) return setState(() => _galat = 'Isi berat yang benar.');
        if (_foto == null) return setState(() => _galat = 'Foto bukti timbangan wajib untuk koreksi berat.');
        nilai = {'berat_gram': g};
      case JenisKoreksi.kelas:
        if (_kelas == null || _kelas == widget.t.kelas) return setState(() => _galat = 'Pilih kelas yang benar.');
        nilai = {'kelas': _kelas!.kode};
      case JenisKoreksi.petani:
        if (_petani == null || _petani!.id == widget.t.petaniId) return setState(() => _galat = 'Pilih petani yang benar.');
        nilai = {'petani_id': _petani!.id};
      case JenisKoreksi.lainnya:
        nilai = {};
    }
    if (_ket.text.trim().length < 5) return setState(() => _galat = 'Tulis keterangan singkat (min. 5 huruf).');
    await widget.state.data.ajukanKoreksi(transaksiId: widget.t.id, jenis: _jenis, nilaiBaru: nilai, keterangan: _ket.text, fotoBase64: _foto);
    widget.state.sinkron();
    if (!mounted) return;
    pesanSingkat(context, 'Koreksi diajukan. Admin akan meninjau.');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ajukan koreksi')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Transaksi tidak diubah atau dihapus. Koreksi yang disetujui admin dicatat sebagai entri baru.', style: Theme.of(context).textTheme.bodySmall),
        const JudulBagian('Yang salah'),
        PilihChip<JenisKoreksi>(
          pilihan: JenisKoreksi.values,
          label: (j) => j.label,
          terpilih: _jenis,
          awalanKunci: 'jenis_',
          onPilih: (j) => setState(() => _jenis = j),
        ),
        const SizedBox(height: 12),
        if (_jenis == JenisKoreksi.berat) ...[
          TextField(
            key: const Key('beratBaru'),
            controller: _berat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: 'Berat yang benar', suffixText: 'kg', helperText: 'Tercatat ${formatKg(widget.t.beratGram)}'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('ambilFoto'),
            onPressed: _ambilFoto,
            icon: Icon(_foto == null ? Icons.photo_camera_outlined : Icons.check_circle, color: _foto == null ? null : Warna.teal),
            label: Text(_foto == null ? 'Foto bukti timbangan (wajib)' : 'Foto tersimpan · ambil ulang'),
          ),
        ],
        if (_jenis == JenisKoreksi.kelas)
          PilihChip<Kelas>(pilihan: Kelas.values, label: labelKelas, terpilih: _kelas, onPilih: (k) => setState(() => _kelas = k)),
        if (_jenis == JenisKoreksi.petani)
          Card(
            child: ListTile(
              title: Text(_petani?.nama ?? 'Pilih petani yang benar'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final p = await showModalBottomSheet<PetaniV>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => _PemilihPetani(daftar: widget.state.data.petani.where((p) => p.status == StatusKirim.terkirim).toList(), bolehDaftar: false),
                );
                if (p != null) setState(() => _petani = p);
              },
            ),
          ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('keteranganKoreksi'),
          controller: _ket,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Keterangan'),
        ),
        if (_galat != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _galat!,
              key: const Key('galatKoreksi'),
              style: const TextStyle(color: Warna.merah),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(key: const Key('kirimKoreksi'), onPressed: _kirim, child: const Text('Ajukan')),
      ],
    ),
  );
}
