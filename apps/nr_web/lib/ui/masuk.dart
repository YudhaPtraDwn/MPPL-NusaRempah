import 'package:flutter/material.dart';

import '../sesi_web.dart';
import 'katalog_pembeli.dart';
import 'portal_eksportir.dart';
import 'portal_petani.dart';
import 'umum_web.dart';

/// Masuk (nomor HP + kata sandi) atau aktivasi akun web pertama kali / lupa
/// kata sandi (kode dari admin + nomor HP terdaftar + kata sandi baru).
class LayarMasuk extends StatefulWidget {
  const LayarMasuk({super.key, required this.sesi, this.modeDemo = false});
  final SesiWeb sesi;
  final bool modeDemo;

  @override
  State<LayarMasuk> createState() => _LayarMasukState();
}

class _LayarMasukState extends State<LayarMasuk> {
  bool _aktivasi = false;
  final _hp = TextEditingController();
  final _sandi = TextEditingController();
  final _sandi2 = TextEditingController();
  final _kode = TextEditingController();
  String? _galatLokal;

  Future<void> _kirim() async {
    setState(() => _galatLokal = null);
    if (_hp.text.trim().length < 9) return setState(() => _galatLokal = 'Isi nomor HP terdaftar.');
    if (_aktivasi) {
      if (_sandi.text.length < 10) return setState(() => _galatLokal = 'Kata sandi minimal 10 karakter.');
      if (_sandi.text != _sandi2.text) return setState(() => _galatLokal = 'Kata sandi tidak sama.');
      await widget.sesi.aktivasi(_kode.text, _hp.text, _sandi.text);
    } else {
      await widget.sesi.masuk(_hp.text, _sandi.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sesi;
    final galat = _galatLokal ?? s.galat;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.spa_outlined, size: 44, color: Warna.teal),
                      const SizedBox(height: 8),
                      Text(
                        'Web Koperasi NusaRempah',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _aktivasi ? 'Aktivasi akun / buat kata sandi baru' : 'Masuk untuk admin, keuangan, pendamping, dan pengurus',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Warna.abu),
                      ),
                      if (widget.modeDemo)
                        Container(
                          margin: const EdgeInsets.only(top: 12),
                          padding: const EdgeInsets.all(10),
                          color: Warna.kuning,
                          child: const Text(
                            'MODE DEMO · data contoh, tidak terhubung ke server.\nAdmin 081200000001 · Keuangan 081200000002 · Pengurus 081200000003\nKata sandi: rahasia-demo-1',
                            style: TextStyle(color: Warna.kuningTua),
                          ),
                        ),
                      if (s.info != null)
                        Container(
                          key: const Key('infoMasuk'),
                          margin: const EdgeInsets.only(top: 12),
                          padding: const EdgeInsets.all(10),
                          color: Warna.kuning,
                          child: Text(s.info!, style: const TextStyle(color: Warna.kuningTua)),
                        ),
                      const SizedBox(height: 20),
                      if (_aktivasi) ...[
                        TextField(
                          key: const Key('kodeWeb'),
                          controller: _kode,
                          decoration: const InputDecoration(labelText: 'Kode dari admin (XXXX-XXXX)'),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextField(
                        key: const Key('hpWeb'),
                        controller: _hp,
                        keyboardType: TextInputType.phone,
                        autofillHints: const [AutofillHints.telephoneNumber, AutofillHints.username],
                        decoration: const InputDecoration(labelText: 'Nomor HP terdaftar'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('sandiWeb'),
                        controller: _sandi,
                        obscureText: true,
                        autofillHints: [_aktivasi ? AutofillHints.newPassword : AutofillHints.password],
                        decoration: InputDecoration(labelText: _aktivasi ? 'Kata sandi baru (min. 10 karakter)' : 'Kata sandi'),
                        onSubmitted: (_) => _aktivasi ? null : _kirim(),
                      ),
                      if (_aktivasi) ...[
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('sandiWeb2'),
                          controller: _sandi2,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: 'Ulangi kata sandi'),
                        ),
                      ],
                      if (galat != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            galat,
                            key: const Key('galatMasuk'),
                            style: const TextStyle(color: Warna.merah),
                          ),
                        ),
                      const SizedBox(height: 20),
                      FilledButton(
                        key: const Key('tombolMasuk'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: s.sibuk ? null : _kirim,
                        child: s.sibuk
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : Text(_aktivasi ? 'Aktifkan & masuk' : 'Masuk'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('gantiModeMasuk'),
                        onPressed: () => setState(() {
                          _aktivasi = !_aktivasi;
                          _galatLokal = null;
                        }),
                        child: Text(_aktivasi ? 'Sudah punya kata sandi? Masuk' : 'Pertama kali / lupa kata sandi? Pakai kode dari admin'),
                      ),
                      const Divider(height: 32),
                      OutlinedButton.icon(
                        key: const Key('bukaPortalPetani'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayarPortalPetani(api: s.api))),
                        icon: const Icon(Icons.agriculture_outlined),
                        label: const Text('Petani: cek struk, riwayat & pengaduan'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('bukaPortalEksportir'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayarPortalEksportir(api: s.api))),
                        icon: const Icon(Icons.local_shipping_outlined),
                        label: const Text('Pembeli/eksportir: telusur batch'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('bukaKatalog'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LayarKatalog(api: s.api))),
                        icon: const Icon(Icons.storefront_outlined),
                        label: const Text('Calon pembeli: katalog & keunggulan'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
