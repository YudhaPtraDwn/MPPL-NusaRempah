import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/backend_demo.dart';
import '../state/app_state.dart';
import 'pindai_qr.dart';
import 'tema.dart';

/// Aktivasi pertama, ganti HP, atau membuka aplikasi yang terkunci karena salah PIN.
class LayarAktivasi extends StatefulWidget {
  const LayarAktivasi({super.key, required this.state, this.terkunci = false, this.modeDemo = false});

  final AppState state;
  final bool terkunci;
  final bool modeDemo;

  @override
  State<LayarAktivasi> createState() => _LayarAktivasiState();
}

class _LayarAktivasiState extends State<LayarAktivasi> {
  final _kode = TextEditingController();
  final _hp = TextEditingController();

  @override
  void dispose() {
    _kode.dispose();
    _hp.dispose();
    super.dispose();
  }

  /// Kode jarak jauh (dari WhatsApp admin) wajib disertai nomor HP terdaftar.
  Future<void> _kirim() async {
    FocusScope.of(context).unfocus();
    await widget.state.aktivasi(_kode.text, noHp: _hp.text);
  }

  /// Aktivasi tatap muka: QR di layar admin, berlaku 15 menit, tanpa nomor HP.
  Future<void> _pindai() async {
    final isi = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const LayarPindaiQr()));
    if (isi != null) await widget.state.aktivasi(isi);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Icon(widget.terkunci ? Icons.lock_outline : Icons.spa_outlined, size: 56, color: widget.terkunci ? Warna.merah : Warna.teal),
            const SizedBox(height: 16),
            Text(
              widget.terkunci ? 'Aplikasi terkunci' : 'Aktifkan HP ini',
              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              widget.terkunci
                  ? 'PIN salah terlalu sering. Data di HP ini tetap aman. Minta kode aktivasi baru ke admin koperasi, lalu buat PIN baru.'
                  : 'Datangi admin koperasi dan pindai QR di layarnya. Cukup sekali, dan butuh internet.',
              style: t.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              key: const Key('pindaiQr'),
              onPressed: s.sibuk ? null : _pindai,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Pindai QR dari admin'),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                const Expanded(child: Divider()),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text('atau kode dari WhatsApp admin', style: t.bodySmall, textAlign: TextAlign.center),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('kode'),
              controller: _kode,
              enabled: !s.sibuk,
              textCapitalization: TextCapitalization.characters,
              // Kode acak: jangan biarkan keyboard "membetulkan" huruf.
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, letterSpacing: 4, fontWeight: FontWeight.w600),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9-]')), LengthLimitingTextInputFormatter(9)],
              decoration: const InputDecoration(hintText: 'XXXX-XXXX', labelText: 'Kode aktivasi'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('noHp'),
              controller: _hp,
              enabled: !s.sibuk,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'Nomor HP Anda yang terdaftar',
                hintText: '0812 3456 7890',
                helperText: 'Kode hanya berlaku untuk nomor yang didaftarkan admin.',
              ),
              onSubmitted: (_) => _kirim(),
            ),
            if (s.galat != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Warna.merahMuda, borderRadius: BorderRadius.circular(10)),
                child: Text(
                  s.galat!,
                  key: const Key('galat'),
                  style: const TextStyle(color: Warna.merah, fontSize: 14),
                ),
              ),
            ],
            const SizedBox(height: 20),
            OutlinedButton(
              key: const Key('aktifkan'),
              onPressed: s.sibuk ? null : _kirim,
              child: s.sibuk ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Aktifkan dengan kode'),
            ),
            if (widget.modeDemo) ...[const SizedBox(height: 28), _KotakDemo()],
          ],
        ),
      ),
    );
  }
}

class _KotakDemo extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Warna.kuning, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'MODE DEMO · belum terhubung ke server',
            style: TextStyle(fontWeight: FontWeight.w700, color: Warna.kuningTua, fontSize: 14),
          ),
          const SizedBox(height: 6),
          for (final e in BackendDemo.kodeDemo.entries)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${e.key}  →  ${e.value.$1} (${e.value.$2})${e.key.startsWith('WA') ? ' · HP ${e.value.$4}' : ''}',
                style: const TextStyle(fontSize: 14, color: Warna.kuningTua),
              ),
            ),
        ],
      ),
    );
  }
}
