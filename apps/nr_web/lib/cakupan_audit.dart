/// Cakupan audit per bidang (cermin `inti.audit_terlihat` di server, versi terakhir migrasi 20261218001900).
/// Admin melihat semua; peran lain hanya catatan bidangnya. Server tetap penentu: web hanya
/// memakai ini untuk keterangan dan untuk server demo.
bool auditTerlihat(Iterable<String> peran, String objek, String aksi) => peran.any(
  (p) => switch (p) {
    'admin' => true,
    'keuangan' =>
      const {'transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan', 'pembayaran', 'fee', 'batch'}.contains(objek) ||
          (objek == 'petani' && const {'baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'}.contains(aksi)),
    'pengurus' => const {'pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname'}.contains(objek),
    'pendamping' => (objek == 'petani' && aksi != 'baca_rekening') || objek == 'aduan',
    _ => false,
  },
);

/// Kalimat singkat untuk halaman Audit.
String keteranganCakupanAudit(Iterable<String> peran) {
  if (peran.contains('admin')) return 'Anda melihat semua catatan audit (admin).';
  final bagian = [
    if (peran.contains('keuangan')) 'transaksi & koreksi, penerimaan, stok, opname & batch, harga, pembayaran & fee, akses rekening petani',
    if (peran.contains('pengurus')) 'pengguna & HP, parameter, harga, opname',
    if (peran.contains('pendamping')) 'data petani (tanpa rekening), pengaduan',
  ];
  return 'Hanya catatan bidang Anda: ${bagian.join('; ')}.';
}
