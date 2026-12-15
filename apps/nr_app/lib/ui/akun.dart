import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import 'tema.dart';
import 'umum.dart';

/// Halaman Akun (keputusan Rilis 1): profil & peran, kunci, ganti PIN,
/// mode latihan, dan "Keluar dari HP ini".
class LayarAkun extends StatelessWidget {
  const LayarAkun({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final s = state.sesi!;
    final t = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.nama, style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                if (s.wilayah != null) Text(s.wilayah!, style: t.bodySmall),
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final p in state.peranSemua) Pil(p.label, ikon: Icons.badge_outlined)]),
                const SizedBox(height: 10),
                BarisInfo('Terakhir sinkron', s.terakhirSinkron == null ? 'Belum pernah' : formatWaktu(s.terakhirSinkron!)),
                BarisInfo('HP aktif sejak', formatWaktu(s.diaktifkanPada)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                key: const Key('akunKunci'),
                leading: const Icon(Icons.lock_outline),
                title: const Text('Kunci sekarang'),
                subtitle: const Text('Buka lagi dengan PIN'),
                onTap: state.kunciSekarang,
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('gantiPin'),
                leading: const Icon(Icons.pin_outlined),
                title: const Text('Ganti PIN'),
                subtitle: const Text('Butuh PIN lama'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => LayarGantiPin(state: state))),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const Key('modeLatihan'),
                secondary: const Icon(Icons.school_outlined),
                title: const Text('Mode latihan'),
                subtitle: const Text('Data contoh, tidak pernah dikirim. Struk bertanda LATIHAN.'),
                value: state.latihan,
                onChanged: (v) => v ? state.masukLatihan() : state.keluarLatihan(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            key: const Key('keluarHp'),
            leading: const Icon(Icons.logout, color: Warna.merah),
            title: const Text(
              'Keluar dari HP ini',
              style: TextStyle(color: Warna.merah, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text('Untuk serah HP ke orang lain. Semua data di HP ini dihapus; masuk lagi butuh kode baru dari admin.'),
            onTap: () => _keluar(context),
          ),
        ),
      ],
    );
  }

  Future<void> _keluar(BuildContext context) async {
    // Saat latihan, yang dihitung tetap antrean data sungguhan.
    await state.keluarLatihan();
    final n = state.data.tertunda;
    if (!context.mounted) return;
    if (n > 0) {
      pesanSingkat(context, 'Masih ada $n data belum terkirim. Sinkronkan dulu.');
      return;
    }
    if (!await konfirmasi(
      context,
      judul: 'Keluar dari HP ini?',
      isi: 'Semua data di HP ini akan dihapus dan HP ini dicabut dari akun Anda. Butuh internet.',
      ya: 'Keluar',
    )) {
      return;
    }
    final pesan = await state.keluarDariHp();
    if (pesan != null && context.mounted) pesanSingkat(context, pesan);
  }
}

class LayarGantiPin extends StatefulWidget {
  const LayarGantiPin({super.key, required this.state});
  final AppState state;

  @override
  State<LayarGantiPin> createState() => _LayarGantiPinState();
}

class _LayarGantiPinState extends State<LayarGantiPin> {
  final _lama = TextEditingController();
  final _baru = TextEditingController();
  final _ulang = TextEditingController();
  String? _galat;
  bool _sibuk = false;

  InputDecoration _hias(String label) => InputDecoration(labelText: label, counterText: '');

  @override
  Widget build(BuildContext context) {
    TextField pin(String k, TextEditingController c, String label) => TextField(
      key: Key(k),
      controller: c,
      obscureText: true,
      maxLength: 6,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: _hias(label),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Ganti PIN')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          pin('pinLama', _lama, 'PIN lama'),
          const SizedBox(height: 12),
          pin('pinBaru', _baru, 'PIN baru (6 angka)'),
          const SizedBox(height: 12),
          pin('pinUlang', _ulang, 'Ulangi PIN baru'),
          if (_galat != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _galat!,
                key: const Key('galatPin'),
                style: const TextStyle(color: Warna.merah),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('simpanPinBaru'),
            onPressed: _sibuk
                ? null
                : () async {
                    if (_baru.text != _ulang.text) return setState(() => _galat = 'PIN baru tidak sama.');
                    setState(() => _sibuk = true);
                    final g = await widget.state.gantiPin(_lama.text, _baru.text);
                    if (!context.mounted) return;
                    setState(() {
                      _sibuk = false;
                      _galat = g;
                    });
                    if (g == null) {
                      pesanSingkat(context, 'PIN diganti.');
                      Navigator.pop(context);
                    }
                  },
            child: const Text('Simpan PIN baru'),
          ),
        ],
      ),
    );
  }
}
