import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nr_core/nr_core.dart';
import 'package:uuid/uuid.dart';

import '../data/backend.dart';
import '../data/db.dart';

/// Status data di HP terhadap server.
enum StatusKirim { tertunda, terkirim, ditolak }

class LahanV {
  const LahanV({required this.id, required this.komoditas, required this.luasHa});
  final String id;
  final Komoditas komoditas;
  final double luasHa;
}

class PetaniV {
  const PetaniV({
    required this.id,
    this.kode,
    required this.nama,
    required this.desa,
    this.noHp,
    this.lahan = const [],
    this.status = StatusKirim.terkirim,
    this.galat,
  });
  final String id;
  final String? kode;
  final String nama;
  final String desa;
  final String? noHp;
  final List<LahanV> lahan;
  final StatusKirim status;
  final String? galat;
}

/// Status bayar petani per transaksi (F5), dari server.
class StatusBayarV {
  const StatusBayarV({required this.status, required this.terbayar, this.cara, this.dibayarPada});
  final String status; // belum · dijadwalkan · sebagian · dibayar · lebih_bayar
  final int terbayar;
  final String? cara;
  final DateTime? dibayarPada;

  String get label => switch (status) {
    'dijadwalkan' => cara == 'tunai' ? 'Dijadwalkan (tunai)' : 'Dijadwalkan',
    'sebagian' => 'Kurang bayar',
    'dibayar' => 'Lunas',
    'lebih_bayar' => 'Lebih bayar',
    _ => 'Belum dibayar',
  };
}

/// Uang tunai dari koperasi yang harus diserahkan pengumpul ke petani.
class BayarTunaiV {
  const BayarTunaiV({
    required this.id,
    required this.kode,
    required this.petani,
    required this.jumlah,
    required this.struk,
    required this.status,
    required this.tanggalJadwal,
    this.dibayarPada,
    this.kirim,
  });
  final String id, kode, petani;
  final int jumlah;
  final List<String> struk;
  final String status; // dijadwalkan · dibayar
  final DateTime tanggalJadwal;
  final DateTime? dibayarPada;

  /// Status kirim konfirmasi serah terima dari HP ini (null = belum dikonfirmasi di HP).
  final StatusKirim? kirim;
  bool get sudahDiserahkan => status == 'dibayar' || kirim != null;
}

/// Pendapatan (fee) pengumpul, P2.
class FeeV {
  const FeeV({
    this.basisPoin = 50,
    this.siap = 0,
    this.ditahan = 0,
    this.menyusul = 0,
    this.nSiap = 0,
    this.nDitahan = 0,
    this.nMenyusul = 0,
    this.dibayar = const [],
  });
  final int basisPoin, siap, ditahan, menyusul, nSiap, nDitahan, nMenyusul;
  final List<(DateTime, int, int, String?)> dibayar; // waktu, jumlah, jumlah transaksi, rujukan
}

/// Ringkasan bulanan satu petani binaan (P12), dikirim lewat WhatsApp tiap awal bulan.
class RingkasanBulananV {
  const RingkasanBulananV({
    required this.petaniId,
    required this.petani,
    this.noHp,
    required this.bulan,
    required this.transaksi,
    required this.beratGram,
    required this.total,
    required this.terbayar,
    required this.terkirim,
  });
  final String petaniId, petani;
  final String? noHp;
  final DateTime bulan;
  final int transaksi, beratGram, total, terbayar;
  final bool terkirim;
  int get sisa => total - terbayar;
}

/// Panduan foto kelas mutu (F7), tersimpan di HP supaya bisa dibuka tanpa sinyal.
class PanduanMutuV {
  const PanduanMutuV({required this.komoditas, required this.kelas, required this.ciri, this.foto});
  final Komoditas komoditas;
  final Kelas kelas;
  final String ciri;
  final Uint8List? foto;
}

class HargaV {
  const HargaV({
    required this.id,
    required this.komoditas,
    required this.versi,
    this.wilayahId,
    required this.a,
    required this.b,
    required this.c,
    required this.dari,
    required this.sampai,
  });
  final int id;
  final Komoditas komoditas;
  final int versi;
  final int? wilayahId;
  final int a, b, c;
  final DateTime dari, sampai;

  int perKg(Kelas k) => switch (k) {
    Kelas.a => a,
    Kelas.b => b,
    Kelas.c => c,
  };

  factory HargaV.dariJson(Map<String, dynamic> j) => HargaV(
    id: (j['id'] as num).toInt(),
    komoditas: Komoditas.dariKode(j['komoditas'] as String),
    versi: (j['versi'] as num).toInt(),
    wilayahId: (j['wilayah_id'] as num?)?.toInt(),
    a: (j['harga_a'] as num).toInt(),
    b: (j['harga_b'] as num).toInt(),
    c: (j['harga_c'] as num).toInt(),
    dari: DateTime.parse(j['berlaku_dari'] as String),
    sampai: DateTime.parse(j['berlaku_sampai'] as String),
  );
}

class TransaksiV {
  const TransaksiV({
    required this.id,
    required this.kodeStruk,
    required this.petaniId,
    required this.petaniNama,
    required this.komoditas,
    required this.kelas,
    this.alasan = const [],
    required this.beratGram,
    required this.hargaPerKg,
    this.hargaVersi,
    required this.total,
    required this.waktu,
    this.dikoreksi = false,
    this.diterimaGudang = false,
    this.status = StatusKirim.terkirim,
    this.galat,
  });
  final String id;
  final String kodeStruk;
  final String petaniId;
  final String petaniNama;
  final Komoditas komoditas;
  final Kelas kelas;
  final List<AlasanMutu> alasan;
  final int beratGram;
  final int hargaPerKg;
  final int? hargaVersi;
  final int total;
  final DateTime waktu;
  final bool dikoreksi;
  final bool diterimaGudang;
  final StatusKirim status;
  final String? galat;
}

class KoreksiV {
  const KoreksiV({
    required this.id,
    required this.transaksiId,
    required this.jenis,
    required this.nilaiBaru,
    required this.status,
    this.alasanKeputusan,
    this.kirim = StatusKirim.terkirim,
    this.galat,
  });
  final String id;
  final String transaksiId;
  final JenisKoreksi jenis;
  final Map<String, dynamic> nilaiBaru;

  /// menunggu | disetujui | ditolak | ditarik
  final String status;
  final String? alasanKeputusan;
  final StatusKirim kirim;
  final String? galat;
}

/// Transaksi wilayah yang belum diterima gudang (tampilan petugas gudang).
class TrxGudangV {
  const TrxGudangV({
    required this.id,
    required this.kodeStruk,
    required this.pengumpulId,
    required this.pengumpul,
    required this.petani,
    required this.komoditas,
    required this.kelas,
    required this.beratGram,
    required this.waktu,
  });
  final String id;
  final String kodeStruk;
  final String pengumpulId;
  final String pengumpul;
  final String petani;
  final Komoditas komoditas;
  final Kelas kelas;
  final int beratGram;
  final DateTime waktu;
}

class StokV {
  const StokV(this.komoditas, this.kelas, this.gram);
  final Komoditas komoditas;
  final Kelas kelas;
  final int gram;
}

/// Satu baris kartu stok: saldo_awal | masuk | keluar | penyesuaian. Berat keluar bernilai negatif.
class MutasiV {
  const MutasiV({
    required this.jenis,
    required this.komoditas,
    required this.kelas,
    required this.gram,
    required this.keterangan,
    required this.waktu,
    this.status = StatusKirim.terkirim,
  });
  final String jenis;
  final Komoditas komoditas;
  final Kelas kelas;
  final int gram;
  final String keterangan;
  final DateTime waktu;
  final StatusKirim status;

  String get label => switch (jenis) {
    'saldo_awal' => 'Saldo awal',
    'masuk' => 'Masuk',
    'keluar' => 'Keluar',
    _ => 'Penyesuaian opname',
  };
}

class PenerimaanV {
  const PenerimaanV({
    required this.id,
    required this.pengumpul,
    required this.komoditas,
    required this.kelas,
    required this.tercatatGram,
    required this.timbangGram,
    required this.selisihPersen,
    required this.perluPeriksa,
    required this.waktu,
    this.status = StatusKirim.terkirim,
    this.galat,
  });
  final String id;
  final String pengumpul;
  final Komoditas komoditas;
  final Kelas kelas;
  final int tercatatGram;
  final int timbangGram;
  final double selisihPersen;
  final bool perluPeriksa;
  final DateTime waktu;
  final StatusKirim status;
  final String? galat;
}

class OpnameV {
  const OpnameV({required this.id, required this.periode, required this.mode, required this.status, this.kirim = StatusKirim.terkirim, this.galat});
  final String id;
  final DateTime periode;
  final String mode;

  /// menunggu_ttd | terkunci
  final String status;
  final StatusKirim kirim;
  final String? galat;
}

/// Item antrean yang ditolak server: ditampilkan supaya pengguna tahu & bisa membuangnya.
/// Nota kertas yang diinput gudang (P11), dari server atau antrean HP.
/// Transaksi di dalam batch (atau siap dimasukkan batch): sudah diterima gudang.
class BatchTrxV {
  const BatchTrxV({required this.id, required this.kodeStruk, required this.pengumpul, required this.beratGram, this.komoditas, this.kelas});
  final String id, kodeStruk, pengumpul;
  final int beratGram;
  final Komoditas? komoditas;
  final Kelas? kelas;
}

/// Hasil penerimaan pembeli untuk satu batch terkirim (F8). Koreksi = entri baru yang menggantikan.
class PenerimaanPembeliV {
  const PenerimaanPembeliV({
    required this.id,
    required this.batchId,
    required this.diterimaGram,
    required this.turunKelasGram,
    required this.ditolakGram,
    required this.alasan,
    required this.waktu,
    this.catatan,
    this.dikoreksi = false,
    this.kirim = StatusKirim.terkirim,
    this.galat,
  });
  final String id, batchId;
  final int diterimaGram, turunKelasGram, ditolakGram;

  /// Rincian gram per kategori alasan mutu (menjumlah ke turun kelas + ditolak).
  final Map<AlasanMutu, int> alasan;
  final DateTime waktu;
  final String? catatan;
  final bool dikoreksi;
  final StatusKirim kirim;
  final String? galat;

  /// Penolakan mutu = (turun kelas + ditolak) / berat kirim.
  double persen(int beratKirimGram) => beratKirimGram <= 0 ? 0 : (turunKelasGram + ditolakGram) * 100 / beratKirimGram;
}

/// Satu mata rantai uji telusur: struk → pengumpul → petani (tersamar) → desa & lahan.
class TelusurTrxV {
  const TelusurTrxV({
    required this.kodeStruk,
    required this.beratGram,
    required this.pengumpul,
    required this.petani,
    this.petaniKode,
    this.desa,
    this.lahanHa,
  });
  final String kodeStruk, pengumpul, petani;
  final int beratGram;
  final String? petaniKode, desa;
  final double? lahanHa;
  bool get lengkap => petaniKode != null && desa != null && lahanHa != null;
}

/// Batch sampel uji telusur bulanan (P15), diperiksa petugas mutu.
class UjiTelusurV {
  const UjiTelusurV({
    required this.periode,
    required this.batchId,
    required this.kode,
    required this.komoditas,
    required this.kelas,
    required this.transaksi,
    this.tanggalKirim,
    this.tujuan,
    this.tertelusur,
    this.catatan,
    this.terkunci = false,
    this.kirim = StatusKirim.terkirim,
    this.galat,
  });
  final String periode, batchId, kode;
  final Komoditas komoditas;
  final Kelas kelas;
  final List<TelusurTrxV> transaksi;
  final DateTime? tanggalKirim;
  final String? tujuan;
  final bool? tertelusur;
  final String? catatan;
  final bool terkunci;
  final StatusKirim kirim;
  final String? galat;

  String get isiQr => 'NRB1:$kode';
  bool get terlacakSistem => transaksi.isNotEmpty && transaksi.every((t) => t.lengkap);
}

/// Batch (F11, F12): satu komoditas & kelas; draf bisa diubah/batal, dikirim = terkunci.
class BatchV {
  const BatchV({
    required this.id,
    required this.kode,
    required this.komoditas,
    required this.kelas,
    required this.status,
    required this.transaksi,
    required this.waktu,
    this.catatan,
    this.tujuan,
    this.angkutan,
    this.tanggalKirim,
    this.beratKirimGram,
    this.selisihPersen,
    this.kirim = StatusKirim.terkirim,
    this.galat,
  });
  final String id, kode, status;
  final Komoditas komoditas;
  final Kelas kelas;
  final List<BatchTrxV> transaksi;
  final DateTime waktu;
  final String? catatan, tujuan, angkutan;
  final DateTime? tanggalKirim;
  final int? beratKirimGram;
  final double? selisihPersen;
  final StatusKirim kirim;
  final String? galat;

  bool get draf => status == 'draf';
  int get beratTercatatGram => transaksi.fold(0, (s, t) => s + t.beratGram);

  /// Isi QR label: awalan versi + kode (tanpa nama, berat, atau harga).
  String get isiQr => 'NRB1:$kode';

  BatchV salin({String? status, String? tujuan, String? angkutan, DateTime? tanggalKirim, int? beratKirimGram, StatusKirim? kirim, String? galat}) => BatchV(
    id: id,
    kode: kode,
    komoditas: komoditas,
    kelas: kelas,
    status: status ?? this.status,
    transaksi: transaksi,
    waktu: waktu,
    catatan: catatan,
    tujuan: tujuan ?? this.tujuan,
    angkutan: angkutan ?? this.angkutan,
    tanggalKirim: tanggalKirim ?? this.tanggalKirim,
    beratKirimGram: beratKirimGram ?? this.beratKirimGram,
    selisihPersen: selisihPersen,
    kirim: kirim ?? this.kirim,
    galat: galat ?? this.galat,
  );
}

/// Cek ulang kelas oleh petugas mutu (F7, Gate 3: kesesuaian grading ≥ 90%).
/// Pemeriksaan "buta": HP mutu tidak tahu kelas pengumpul sampai server menerima hasilnya.
class CekGradingV {
  const CekGradingV({
    required this.id,
    required this.kodeStruk,
    required this.kelasCek,
    required this.waktu,
    this.pengumpul,
    this.komoditas,
    this.kelasAwal,
    this.alasan = const [],
    this.status = StatusKirim.terkirim,
    this.galat,
  });
  final String id, kodeStruk;
  final String? pengumpul;
  final Komoditas? komoditas;
  final Kelas? kelasAwal;
  final Kelas kelasCek;
  final List<AlasanMutu> alasan;
  final DateTime waktu;
  final StatusKirim status;
  final String? galat;

  /// Null selama belum diterima server (kelas pengumpul belum diketahui HP).
  bool? get cocok => kelasAwal == null ? null : kelasAwal == kelasCek;
}

class NotaKertasV {
  const NotaKertasV({
    required this.id,
    required this.kodeStruk,
    required this.noNota,
    required this.tanggalNota,
    required this.pengumpulId,
    required this.pengumpul,
    required this.petani,
    required this.komoditas,
    required this.kelas,
    required this.beratGram,
    this.total,
    this.pengecualian,
    this.status = StatusKirim.terkirim,
    this.galat,
  });
  final String id, kodeStruk, noNota, pengumpulId, pengumpul, petani;
  final DateTime tanggalNota;
  final Komoditas komoditas;
  final Kelas kelas;
  final int beratGram;

  /// Null selama belum diterima server (harga dihitung server dari tanggal nota).
  final int? total;
  final String? pengecualian;
  final StatusKirim status;
  final String? galat;
}

/// Transaksi aplikasi bernomor nota yang perlu dicocokkan gudang (uji paralel).
class CocokNotaV {
  const CocokNotaV({
    required this.id,
    required this.kodeStruk,
    required this.noNota,
    required this.pengumpul,
    required this.petani,
    required this.komoditas,
    required this.kelas,
    required this.beratGram,
    required this.waktu,
  });
  final String id, kodeStruk, noNota, pengumpul, petani;
  final Komoditas komoditas;
  final Kelas kelas;
  final int beratGram;
  final DateTime waktu;
}

class ItemDitolak {
  const ItemDitolak({required this.idKlien, required this.jenis, required this.ringkas, required this.pesan, required this.waktu});
  final String idKlien;
  final String jenis;
  final String ringkas;
  final String pesan;
  final DateTime waktu;
}

/// Data lapangan offline-first.
///
/// Sumber tampilan = cermin data server terakhir (`tarik_data`) DITAMBAH item
/// antrean yang belum diterima server. Setiap pencatatan langsung tersimpan
/// di DB lokal terenkripsi sebagai item antrean (dengan ID dari HP), sehingga
/// pencatatan tidak pernah menunggu sinyal. Sinkron mengirim antrean, lalu
/// menarik cermin baru.
class DataLapangan extends ChangeNotifier {
  DataLapangan({
    required this.db,
    required this.backend,
    required this.penggunaId,
    this.wilayahId,
    this.latihan = false,
    DateTime Function()? jam,
    Random? acak,
  }) : _jam = jam ?? DateTime.now,
       _acak = acak ?? Random.secure();

  final DbLokal db;

  /// Null pada mode latihan (tidak pernah tersinkron).
  final Backend? backend;
  final String penggunaId;
  final int? wilayahId;
  final bool latihan;
  final DateTime Function() _jam;
  final Random _acak;
  static const _uuid = Uuid();

  Map<String, dynamic> _server = const {};
  List<AntreanData> _antrean = const [];
  Map<String, int> _cetak = {};
  DateTime? waktuCermin;

  List<PetaniV> petani = const [];
  List<HargaV> harga = const [];
  List<TransaksiV> transaksi = const [];
  List<KoreksiV> koreksi = const [];
  List<TrxGudangV> trxGudang = const [];
  List<StokV> stok = const [];
  List<PenerimaanV> penerimaan = const [];
  List<MutasiV> mutasi = const [];
  List<PanduanMutuV> panduan = const [];
  Map<String, StatusBayarV> statusBayar = const {};
  List<BayarTunaiV> bayarTunai = const [];
  FeeV fee = const FeeV();

  /// Slip yang sudah dikirim (server + antrean HP), dikunci per transaksi, koreksi, atau petani+bulan.
  Map<String, int> slip = const {};
  List<RingkasanBulananV> ringkasanBulanan = const [];
  List<OpnameV> opname = const [];
  List<ItemDitolak> ditolak = const [];

  /// Nota kertas (gudang).
  List<({String id, String nama})> pengumpulWilayah = const [];
  List<NotaKertasV> notaKertas = const [];
  List<CocokNotaV> perluCocok = const [];
  DateTime akhirNotaKertas = DateTime(2027, 11, 17);

  /// Batch gudang (server + antrean HP) dan transaksi yang sudah diterima tetapi belum masuk batch.
  List<BatchV> batch = const [];
  List<BatchTrxV> siapBatch = const [];

  /// Cek grading petugas mutu (30 hari) + yang masih di antrean HP.
  List<CekGradingV> cekGrading = const [];

  /// Hasil penerimaan pembeli yang berlaku per batch id (server + antrean HP).
  Map<String, PenerimaanPembeliV> penerimaanPembeli = const {};

  /// Sampel uji telusur bulan ini & bulan lalu (server + hasil yang masih di antrean HP).
  List<UjiTelusurV> ujiTelusur = const [];

  /// Persentase cocok dari cek yang sudah diterima server; null bila belum ada.
  double? get persenGrading {
    final l = [for (final c in cekGrading) ?c.cocok];
    return l.isEmpty ? null : 100 * l.where((c) => c).length / l.length;
  }

  Set<String> _notaDipakai = const {};
  bool saldoAwalAda = false;
  int tertunda = 0;

  /// Memuat cermin & antrean dari DB lokal (tanpa jaringan).
  Future<void> muat() async {
    final c = await db.bacaCermin('tarik');
    _server = c == null ? const {} : Map<String, dynamic>.from(jsonDecode(c) as Map);
    final ct = await db.bacaCermin('cetak');
    _cetak = ct == null ? {} : Map<String, int>.from(jsonDecode(ct) as Map);
    waktuCermin = _server['waktu_server'] == null ? null : DateTime.tryParse(_server['waktu_server'] as String)?.toLocal();
    _antrean = await db.bacaAntrean();
    panduan = [
      for (final j in await _bacaPanduan())
        PanduanMutuV(
          komoditas: Komoditas.dariKode(j['komoditas'] as String),
          kelas: Kelas.dariKode(j['kelas'] as String),
          ciri: j['ciri'] as String,
          foto: j['foto'] == null ? null : base64Decode((j['foto'] as String).replaceAll(RegExp(r'\s'), '')),
        ),
    ]..sort((a, b) => a.komoditas.index != b.komoditas.index ? a.komoditas.index - b.komoditas.index : a.kelas.index - b.kelas.index);
    _bangun();
    notifyListeners();
  }

  Future<List<Map<String, dynamic>>> _bacaPanduan() async {
    final c = await db.bacaCermin('panduan');
    return c == null ? [] : [for (final x in jsonDecode(c) as List) Map<String, dynamic>.from(x as Map)];
  }

  void _bangunBayar() {
    DateTime? w(Object? x) => x == null ? null : DateTime.tryParse('$x')?.toLocal();
    statusBayar = {
      for (final j in _daftar('status_bayar'))
        '${j['transaksi_id']}': StatusBayarV(
          status: '${j['status']}',
          terbayar: (j['terbayar'] as num? ?? 0).toInt(),
          cara: j['cara'] as String?,
          dibayarPada: w(j['dibayar_pada']),
        ),
    };
    final serah = {for (final a in _antrean.where((a) => a.jenis == 'serah_tunai')) '${_isi(a)['bayar_id']}': _status(a)};
    bayarTunai = [
      for (final j in _daftar('bayar_tunai'))
        BayarTunaiV(
          id: '${j['id']}',
          kode: '${j['kode']}',
          petani: '${j['petani']}',
          jumlah: (j['jumlah'] as num).toInt(),
          struk: [for (final x in (j['struk'] as List? ?? const [])) '$x'],
          status: '${j['status']}',
          tanggalJadwal: DateTime.parse('${j['tanggal_jadwal']}'),
          dibayarPada: w(j['dibayar_pada']),
          kirim: j['status'] == 'dibayar' ? null : serah['${j['id']}'],
        ),
    ];
    final f = _server['fee'] is Map ? Map<String, dynamic>.from(_server['fee'] as Map) : const <String, dynamic>{};
    final rinci = [for (final x in (f['rinci'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    int jumlah(String st) => rinci.where((r) => r['status'] == st).fold(0, (a, r) => a + (r['fee'] as num).toInt());
    int n(String st) => rinci.where((r) => r['status'] == st).length;
    fee = FeeV(
      basisPoin: (f['basis_poin'] as num? ?? 50).toInt(),
      siap: jumlah('siap'),
      ditahan: jumlah('ditahan'),
      menyusul: (f['menyusul_perkiraan'] as num? ?? 0).toInt(),
      nSiap: n('siap'),
      nDitahan: n('ditahan'),
      nMenyusul: n('menyusul'),
      dibayar: [
        for (final x in (f['dibayar'] as List? ?? const []))
          (w((x as Map)['dibayar_pada']) ?? DateTime(2000), (x['jumlah'] as num).toInt(), (x['transaksi'] as num? ?? 0).toInt(), x['rujukan'] as String?),
      ],
    );
  }

  static String _bulanKunci(DateTime b) => '${b.year}-${b.month.toString().padLeft(2, '0')}';

  void _bangunSlip() {
    final m = <String, int>{};
    String kunci(Map<String, dynamic> j) => switch (j['jenis']) {
      'transaksi' => 'transaksi:${j['transaksi_id']}',
      'koreksi' => 'koreksi:${j['koreksi_id']}',
      _ => 'ringkasan:${j['petani_id']}:${'${j['bulan']}'.substring(0, 7)}',
    };
    for (final j in _daftar('slip')) {
      m.update(kunci(j), (n) => n + (j['kali'] as num? ?? 1).toInt(), ifAbsent: () => (j['kali'] as num? ?? 1).toInt());
    }
    // Kiriman dari HP yang belum tercatat di cermin server (termasuk yang belum tersinkron).
    final sejak = waktuCermin;
    for (final a in _antrean.where((a) => a.jenis == 'slip' && a.status != 'ditolak')) {
      if (a.status == 'terkirim' && sejak != null && a.terkirim != null && !a.terkirim!.isAfter(sejak)) continue;
      m.update(kunci(_isi(a)), (n) => n + 1, ifAbsent: () => 1);
    }
    slip = m;
    ringkasanBulanan = [
      for (final j in _daftar('ringkasan_bulanan'))
        RingkasanBulananV(
          petaniId: '${j['petani_id']}',
          petani: '${j['petani']}',
          noHp: j['no_hp'] as String?,
          bulan: DateTime.parse('${j['bulan']}'),
          transaksi: (j['transaksi'] as num).toInt(),
          beratGram: (j['berat_gram'] as num).toInt(),
          total: (j['total'] as num).toInt(),
          terbayar: (j['terbayar'] as num).toInt(),
          terkirim: m.containsKey('ringkasan:${j['petani_id']}:${'${j['bulan']}'.substring(0, 7)}'),
        ),
    ];
  }

  static String _kunciNota(String pengumpulId, String no) => '$pengumpulId|${no.trim().toUpperCase()}';

  void _bangunNota() {
    final akhir = DateTime.tryParse('${_server['akhir_nota_kertas'] ?? ''}');
    if (akhir != null) akhirNotaKertas = akhir;
    pengumpulWilayah = [for (final j in _daftar('pengumpul_wilayah')) (id: '${j['id']}', nama: '${j['nama']}')];
    final dipakai = <String>{for (final x in (_server['nota_dipakai'] as List? ?? const [])) _kunciNota('${(x as List)[0]}', '${x[1]}')};
    final nota = <String, NotaKertasV>{};
    for (final j in _daftar('nota_kertas')) {
      nota['${j['id']}'] = NotaKertasV(
        id: '${j['id']}',
        kodeStruk: '${j['kode_struk']}',
        noNota: '${j['no_nota']}',
        tanggalNota: DateTime.parse('${j['tanggal_nota']}'),
        pengumpulId: '${j['pengumpul_id']}',
        pengumpul: '${j['pengumpul'] ?? '-'}',
        petani: '${j['petani'] ?? '-'}',
        komoditas: Komoditas.dariKode('${j['komoditas']}'),
        kelas: Kelas.dariKode('${j['kelas']}'),
        beratGram: (j['berat_gram'] as num).toInt(),
        total: (j['total'] as num?)?.toInt(),
        pengecualian: j['pengecualian'] as String?,
      );
    }
    for (final a in _antrean.where((a) => a.jenis == 'nota_kertas')) {
      final j = _isi(a);
      if (nota.containsKey(j['id']) || a.status == 'terkirim') continue;
      if (a.status != 'ditolak') dipakai.add(_kunciNota('${j['pengumpul_id']}', '${j['no_nota']}'));
      nota['${j['id']}'] = NotaKertasV(
        id: '${j['id']}',
        kodeStruk: '${j['kode_struk']}',
        noNota: '${j['no_nota']}',
        tanggalNota: DateTime.parse('${j['tanggal_nota']}'),
        pengumpulId: '${j['pengumpul_id']}',
        pengumpul: '${j['pengumpul'] ?? '-'}',
        petani: '${j['petani'] ?? '-'}',
        komoditas: Komoditas.dariKode('${j['komoditas']}'),
        kelas: Kelas.dariKode('${j['kelas']}'),
        beratGram: (j['berat_gram'] as num).toInt(),
        pengecualian: j['pengecualian'] as String?,
        status: _status(a),
        galat: a.galat,
      );
    }
    notaKertas = nota.values.toList()
      ..sort((a, b) {
        int urut(StatusKirim k) => switch (k) {
          StatusKirim.ditolak => 0,
          StatusKirim.tertunda => 1,
          StatusKirim.terkirim => 2,
        };
        final u = urut(a.status).compareTo(urut(b.status));
        return u != 0 ? u : b.tanggalNota.compareTo(a.tanggalNota);
      });
    _notaDipakai = dipakai;
    final sudah = {for (final a in _antrean.where((a) => a.jenis == 'cocok_nota' && a.status != 'ditolak')) '${_isi(a)['transaksi_id']}'};
    perluCocok = [
      for (final j in _daftar('perlu_cocok'))
        if (!sudah.contains(j['id']))
          CocokNotaV(
            id: '${j['id']}',
            kodeStruk: '${j['kode_struk']}',
            noNota: '${j['no_nota']}',
            pengumpul: '${j['pengumpul'] ?? '-'}',
            petani: '${j['petani'] ?? '-'}',
            komoditas: Komoditas.dariKode('${j['komoditas']}'),
            kelas: Kelas.dariKode('${j['kelas']}'),
            beratGram: (j['berat_gram'] as num).toInt(),
            waktu: DateTime.parse('${j['waktu_perangkat']}').toLocal(),
          ),
    ];
  }

  void _bangunGrading() {
    final l = <CekGradingV>[
      for (final j in _daftar('cek_grading'))
        CekGradingV(
          id: '${j['id']}',
          kodeStruk: '${j['kode_struk']}',
          pengumpul: j['pengumpul'] as String?,
          komoditas: Komoditas.dariKode('${j['komoditas']}'),
          kelasAwal: Kelas.dariKode('${j['kelas_awal']}'),
          kelasCek: Kelas.dariKode('${j['kelas_cek']}'),
          alasan: [for (final a in (j['alasan'] as List? ?? const [])) AlasanMutu.dariKode('$a')],
          waktu: DateTime.parse('${j['waktu_perangkat']}').toLocal(),
        ),
    ];
    final ada = {for (final c in l) c.id};
    for (final a in _antrean.where((a) => a.jenis == 'cek_grading' && a.status != 'terkirim')) {
      final j = _isi(a);
      if (ada.contains(j['id'])) continue;
      l.add(
        CekGradingV(
          id: '${j['id']}',
          kodeStruk: '${j['kode_struk']}',
          kelasCek: Kelas.dariKode('${j['kelas']}'),
          alasan: [for (final x in (j['alasan'] as List? ?? const [])) AlasanMutu.dariKode('$x')],
          waktu: a.dibuat.toLocal(),
          status: _status(a),
          galat: a.galat,
        ),
      );
    }
    l.sort((a, b) => b.waktu.compareTo(a.waktu));
    cekGrading = l;
  }

  void _bangunBatch() {
    BatchTrxV trx(Map<String, dynamic> j) => BatchTrxV(
      id: '${j['id']}',
      kodeStruk: '${j['kode_struk']}',
      pengumpul: '${j['pengumpul'] ?? '-'}',
      beratGram: (j['berat_gram'] as num).toInt(),
      komoditas: j['komoditas'] == null ? null : Komoditas.dariKode('${j['komoditas']}'),
      kelas: j['kelas'] == null ? null : Kelas.dariKode('${j['kelas']}'),
    );
    // Siap batch: dari server + transaksi yang diterima di HP ini tetapi belum terkirim.
    final siap = <String, BatchTrxV>{for (final j in _daftar('siap_batch')) '${j['id']}': trx(j)};
    final trxServer = {for (final j in _daftar('transaksi').where((j) => j.containsKey('pengumpul_id'))) '${j['id']}': j};
    for (final a in _antrean.where((a) => a.jenis == 'penerimaan' && a.status == 'tertunda')) {
      for (final x in (_isi(a)['transaksi_ids'] as List)) {
        final j = trxServer['$x'];
        if (j != null) siap['$x'] = trx(j);
      }
    }
    final semua = <String, BatchTrxV>{...siap};
    final b = <String, BatchV>{};
    for (final j in _daftar('batch')) {
      final l = [for (final t in (j['transaksi'] as List? ?? const [])) trx(Map<String, dynamic>.from(t as Map))];
      for (final t in l) {
        semua[t.id] = BatchTrxV(
          id: t.id,
          kodeStruk: t.kodeStruk,
          pengumpul: t.pengumpul,
          beratGram: t.beratGram,
          komoditas: Komoditas.dariKode('${j['komoditas']}'),
          kelas: Kelas.dariKode('${j['kelas']}'),
        );
      }
      b['${j['id']}'] = BatchV(
        id: '${j['id']}',
        kode: '${j['kode']}',
        komoditas: Komoditas.dariKode('${j['komoditas']}'),
        kelas: Kelas.dariKode('${j['kelas']}'),
        status: '${j['status']}',
        transaksi: l,
        waktu: DateTime.parse('${j['waktu_perangkat']}').toLocal(),
        catatan: j['catatan'] as String?,
        tujuan: j['tujuan'] as String?,
        angkutan: j['angkutan'] as String?,
        tanggalKirim: j['tanggal_kirim'] == null ? null : DateTime.parse('${j['tanggal_kirim']}'),
        beratKirimGram: (j['berat_kirim_gram'] as num?)?.toInt(),
        selisihPersen: (j['selisih_persen'] as num?)?.toDouble(),
      );
    }
    final antre = _antrean.where((a) => a.jenis.startsWith('batch_') && a.status != 'terkirim').toList()..sort((x, y) => x.dibuat.compareTo(y.dibuat));
    for (final a in antre) {
      final j = _isi(a);
      final st = _status(a);
      switch (a.jenis) {
        case 'batch_simpan':
          b['${j['id']}'] = BatchV(
            id: '${j['id']}',
            kode: '${j['kode']}',
            komoditas: Komoditas.dariKode('${j['komoditas']}'),
            kelas: Kelas.dariKode('${j['kelas']}'),
            status: 'draf',
            transaksi: [for (final x in (j['transaksi_ids'] as List)) ?semua['$x']],
            waktu: b['${j['id']}']?.waktu ?? a.dibuat.toLocal(),
            catatan: j['catatan'] as String?,
            kirim: st,
            galat: a.galat,
          );
        case 'batch_kirim':
          final x = b['${j['batch_id']}'];
          if (x != null) {
            b[x.id] = st == StatusKirim.ditolak
                ? x.salin(kirim: st, galat: a.galat)
                : x.salin(
                    status: 'dikirim',
                    tujuan: '${j['tujuan']}',
                    angkutan: '${j['angkutan']}',
                    tanggalKirim: DateTime.parse('${j['tanggal_kirim']}'),
                    beratKirimGram: (j['berat_kirim_gram'] as num).toInt(),
                    kirim: st,
                  );
          }
        case 'batch_batal':
          if (st != StatusKirim.ditolak) b.remove('${j['batch_id']}');
      }
    }
    // Batch baru yang ditolak server tetap tampil (dengan pesan) supaya bisa diperbaiki; isinya tidak mengunci transaksi.
    final terpakai = {
      for (final x in b.values)
        if (!(x.kirim == StatusKirim.ditolak && x.draf))
          for (final t in x.transaksi) t.id,
    };
    siapBatch = [
      for (final t in siap.values)
        if (!terpakai.contains(t.id)) t,
    ];
    batch = b.values.toList()
      ..sort((x, y) {
        if (x.draf != y.draf) return x.draf ? -1 : 1;
        return y.waktu.compareTo(x.waktu);
      });
  }

  /// Menyimpan batch draf (baru bila [id] null). Kode dibuat HP supaya label QR bisa langsung dipakai tanpa sinyal.
  Future<BatchV> simpanBatch({
    String? id,
    String? kode,
    required Komoditas komoditas,
    required Kelas kelas,
    required List<String> transaksiIds,
    String? catatan,
  }) async {
    final bid = id ?? _uuid.v4();
    await _antrekan('batch_simpan', {
      'id': bid,
      'kode': kode ?? _kodeStruk(),
      'komoditas': komoditas.kode,
      'kelas': kelas.kode,
      'transaksi_ids': transaksiIds,
      if (catatan != null && catatan.trim().isNotEmpty) 'catatan': catatan.trim(),
    });
    return batch.firstWhere((x) => x.id == bid);
  }

  /// Mengirim batch: terkunci, stok keluar otomatis. [tanggal] = tanggal kirim (lokal).
  Future<void> kirimBatch(BatchV b, {required String tujuan, required String angkutan, required DateTime tanggal, required int beratGram}) =>
      _antrekan('batch_kirim', {
        'batch_id': b.id,
        // komoditas & kelas untuk menghitung stok di HP sebelum sinkron (server memakai data batch).
        'komoditas': b.komoditas.kode,
        'kelas': b.kelas.kode,
        'tujuan': tujuan.trim(),
        'angkutan': angkutan.trim(),
        'tanggal_kirim': '${tanggal.year}-${tanggal.month.toString().padLeft(2, '0')}-${tanggal.day.toString().padLeft(2, '0')}',
        'berat_kirim_gram': beratGram,
      });

  Future<void> batalBatch(BatchV b, String alasan) => _antrekan('batch_batal', {'batch_id': b.id, 'alasan': alasan.trim()});

  void _bangunPenerimaanPembeli() {
    Map<AlasanMutu, int> alasan(Object? m) => {for (final e in (m as Map? ?? const {}).entries) AlasanMutu.dariKode('${e.key}'): (e.value as num).toInt()};
    final l = <String, PenerimaanPembeliV>{
      for (final j in _daftar('penerimaan_pembeli'))
        '${j['batch_id']}': PenerimaanPembeliV(
          id: '${j['id']}',
          batchId: '${j['batch_id']}',
          diterimaGram: (j['diterima_gram'] as num).toInt(),
          turunKelasGram: (j['turun_kelas_gram'] as num).toInt(),
          ditolakGram: (j['ditolak_gram'] as num).toInt(),
          alasan: alasan(j['alasan']),
          catatan: j['catatan'] as String?,
          dikoreksi: j['dikoreksi'] == true,
          waktu: DateTime.parse('${j['waktu_perangkat']}').toLocal(),
        ),
    };
    final antre = _antrean.where((a) => a.jenis == 'penerimaan_pembeli' && a.status != 'terkirim').toList()..sort((x, y) => x.dibuat.compareTo(y.dibuat));
    for (final a in antre) {
      final j = _isi(a);
      final lama = l['${j['batch_id']}'];
      // Entri yang ditolak tidak menggantikan yang berlaku, tetapi tetap tampil bila belum ada apa-apa.
      if (a.galat != null && lama != null && lama.kirim != StatusKirim.ditolak) continue;
      l['${j['batch_id']}'] = PenerimaanPembeliV(
        id: '${j['id']}',
        batchId: '${j['batch_id']}',
        diterimaGram: (j['diterima_gram'] as num).toInt(),
        turunKelasGram: (j['turun_kelas_gram'] as num? ?? 0).toInt(),
        ditolakGram: (j['ditolak_gram'] as num? ?? 0).toInt(),
        alasan: alasan(j['alasan']),
        catatan: j['catatan'] as String?,
        dikoreksi: j['menggantikan'] != null,
        waktu: a.dibuat.toLocal(),
        kirim: _status(a),
        galat: a.galat,
      );
    }
    penerimaanPembeli = l;
  }

  /// Petugas mutu mencatat hasil penerimaan pembeli (bisa tanpa sinyal). Bila sudah ada entri berlaku,
  /// ini koreksi: entri baru menggantikannya dan [alasanKoreksi] wajib.
  Future<void> catatPenerimaanPembeli(
    BatchV b, {
    required int diterimaGram,
    required int turunKelasGram,
    required int ditolakGram,
    required Map<AlasanMutu, int> alasan,
    String? catatan,
    String? alasanKoreksi,
  }) {
    final lama = penerimaanPembeli[b.id];
    final ganti = lama != null && lama.kirim == StatusKirim.terkirim ? lama.id : null;
    return _antrekan('penerimaan_pembeli', {
      'id': _uuid.v4(),
      'batch_id': b.id,
      'diterima_gram': diterimaGram,
      'turun_kelas_gram': turunKelasGram,
      'ditolak_gram': ditolakGram,
      'alasan': {
        for (final e in alasan.entries)
          if (e.value > 0) e.key.kode: e.value,
      },
      if (catatan != null && catatan.trim().isNotEmpty) 'catatan': catatan.trim(),
      'menggantikan': ?ganti,
      if (ganti != null) 'alasan_koreksi': alasanKoreksi?.trim(),
    });
  }

  void _bangunUjiTelusur() {
    final hasil = <String, ({bool ya, String? catatan, StatusKirim st, String? galat})>{};
    final antre = _antrean.where((a) => a.jenis == 'uji_telusur' && a.status != 'terkirim').toList()..sort((x, y) => x.dibuat.compareTo(y.dibuat));
    for (final a in antre) {
      final j = _isi(a);
      hasil['${j['periode']}:${j['batch_id']}'] = (ya: j['tertelusur'] == true, catatan: j['catatan'] as String?, st: _status(a), galat: a.galat);
    }
    ujiTelusur = [
      for (final j in _daftar('uji_telusur'))
        () {
          final h = hasil['${j['periode']}:${j['batch_id']}'];
          final pakai = h != null && h.st != StatusKirim.ditolak;
          return UjiTelusurV(
            periode: '${j['periode']}',
            batchId: '${j['batch_id']}',
            kode: '${j['kode']}',
            komoditas: Komoditas.dariKode('${j['komoditas']}'),
            kelas: Kelas.dariKode('${j['kelas']}'),
            tanggalKirim: j['tanggal_kirim'] == null ? null : DateTime.parse('${j['tanggal_kirim']}'),
            tujuan: j['tujuan'] as String?,
            terkunci: j['terkunci'] == true,
            tertelusur: pakai ? h.ya : j['tertelusur'] as bool?,
            catatan: pakai ? h.catatan : j['catatan'] as String?,
            kirim: h?.st ?? StatusKirim.terkirim,
            galat: h?.galat,
            transaksi: [
              for (final t in (j['transaksi'] as List? ?? const []))
                TelusurTrxV(
                  kodeStruk: '${t['kode_struk']}',
                  beratGram: (t['berat_gram'] as num).toInt(),
                  pengumpul: '${t['pengumpul'] ?? '-'}',
                  petani: '${t['petani'] ?? '-'}',
                  petaniKode: t['petani_kode'] as String?,
                  desa: t['desa'] as String?,
                  lahanHa: (t['lahan_ha'] as num?)?.toDouble(),
                ),
            ],
          );
        }(),
    ];
  }

  /// Petugas mutu mencatat hasil uji telusur satu batch (bisa tanpa sinyal; boleh diulang sampai periode dikunci).
  Future<void> catatUjiTelusur(UjiTelusurV u, {required bool tertelusur, String? catatan}) => _antrekan('uji_telusur', {
    'periode': u.periode,
    'batch_id': u.batchId,
    'tertelusur': tertelusur,
    if (catatan != null && catatan.trim().isNotEmpty) 'catatan': catatan.trim(),
  });

  /// Kode struk sudah dicek (server atau antrean HP yang tidak ditolak).
  bool sudahDicekGrading(String kodeStruk) {
    final k = bersihkanKodeStruk(kodeStruk);
    return cekGrading.any((c) => c.kodeStruk == k && c.status != StatusKirim.ditolak);
  }

  /// Petugas mutu mencatat kelas hasil cek ulang sampel karung (bisa tanpa sinyal).
  Future<void> catatCekGrading({required String kodeStruk, required Kelas kelas, required List<AlasanMutu> alasan}) => _antrekan('cek_grading', {
    'id': _uuid.v4(),
    'kode_struk': bersihkanKodeStruk(kodeStruk),
    'kelas': kelas.kode,
    'alasan': [for (final a in alasan) a.kode],
  });

  /// Nomor nota sudah tercatat untuk pengumpul ini (server atau antrean HP ini).
  bool notaSudahDipakai(String pengumpulId, String noNota) => _notaDipakai.contains(_kunciNota(pengumpulId, noNota));

  /// Lewat tanggal akhir nota kertas → input wajib nomor pengecualian tertulis manajer.
  bool get notaKertasDitutup {
    final h = _jam();
    return DateTime(h.year, h.month, h.day).isAfter(akhirNotaKertas);
  }

  /// Gudang memasukkan nota kertas (bisa tanpa sinyal). Harga dihitung server dari tanggal di nota.
  /// Mengembalikan kode struk yang ditulis di nota agar petani bisa memverifikasi.
  Future<String> inputNotaKertas({
    required ({String id, String nama}) pengumpul,
    required PetaniV petani,
    required Komoditas komoditas,
    required Kelas kelas,
    required int beratGram,
    required String noNota,
    required DateTime tanggalNota,
    required String fotoBase64,
    String? pengecualian,
  }) async {
    final kode = _kodeStruk();
    final t = tanggalNota;
    await _antrekan('nota_kertas', {
      'id': _uuid.v4(),
      'kode_struk': kode,
      'pengumpul_id': pengumpul.id,
      'pengumpul': pengumpul.nama,
      'petani_id': petani.id,
      'petani': petani.nama,
      'komoditas': komoditas.kode,
      'kelas': kelas.kode,
      'berat_gram': beratGram,
      'no_nota': noNota.trim().toUpperCase(),
      'tanggal_nota': '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}',
      'foto_base64': fotoBase64,
      if (pengecualian != null && pengecualian.trim().isNotEmpty) 'pengecualian': pengecualian.trim(),
    });
    return kode;
  }

  /// Hasil pencocokan harian transaksi aplikasi dengan nota kertasnya.
  Future<void> cocokkanNota(String transaksiId, {required bool cocok, String? catatan}) =>
      _antrekan('cocok_nota', {'transaksi_id': transaksiId, 'cocok': cocok, if (catatan != null && catatan.trim().isNotEmpty) 'catatan': catatan.trim()});

  int slipTransaksi(String transaksiId) => slip['transaksi:$transaksiId'] ?? 0;
  bool slipKoreksiTerkirim(String koreksiId) => slip.containsKey('koreksi:$koreksiId');

  /// Transaksi 30 hari terakhir yang slipnya belum pernah dikirim (target Gate 3: ≥ 95% terkirim).
  List<TransaksiV> get slipBelumDikirim => [
    for (final t in transaksi)
      if (slipTransaksi(t.id) == 0 && _jam().difference(t.waktu).inDays <= 30) t,
  ];

  /// Koreksi disetujui yang slip koreksinya belum dikirim ke petani.
  List<KoreksiV> get slipKoreksiBelum => [
    for (final k in koreksi)
      if (k.status == 'disetujui' && !slipKoreksiTerkirim(k.id) && cariTransaksi(k.transaksiId) != null) k,
  ];

  /// Mencatat bahwa slip sudah dikirim lewat WhatsApp (dikirim ke server saat sinkron).
  Future<void> catatSlip({String? transaksiId, String? koreksiId, String? petaniId, DateTime? bulan}) => _antrekan('slip', {
    if (transaksiId != null) ...{'jenis': 'transaksi', 'transaksi_id': transaksiId},
    if (koreksiId != null) ...{'jenis': 'koreksi', 'koreksi_id': koreksiId},
    if (bulan != null) ...{'jenis': 'ringkasan', 'petani_id': petaniId, 'bulan': '${_bulanKunci(bulan)}-01'},
    'saluran': 'whatsapp',
  });

  /// Pengumpul menyatakan uang tunai dari koperasi sudah diserahkan ke petani (bisa tanpa sinyal).
  Future<void> serahkanTunai(String bayarId) => _antrekan('serah_tunai', {'bayar_id': bayarId});

  PanduanMutuV? panduanUntuk(Komoditas k, Kelas c) => panduan.where((p) => p.komoditas == k && p.kelas == c).firstOrNull;

  /// Mengunduh panduan yang berubah saja (foto bisa ratusan KB; sinyal desa mahal).
  Future<void> _tarikPanduan(Backend b) async {
    final lama = await _bacaPanduan();
    DateTime? sejak;
    for (final p in lama) {
      final w = DateTime.tryParse('${p['diubah_pada']}');
      if (w != null && (sejak == null || w.isAfter(sejak))) sejak = w;
    }
    final List<Map<String, dynamic>> baru;
    try {
      baru = await b.panduanMutu(sejak);
    } on GalatBackend catch (e) {
      if (e.kode.startsWith('izin_ditolak')) return; // peran tanpa harga.baca
      rethrow;
    }
    if (baru.isEmpty) return;
    final semua = {
      for (final p in [...lama, ...baru]) '${p['komoditas']}|${p['kelas']}': p,
    };
    await db.simpanCermin('panduan', jsonEncode(semua.values.toList()), _jam());
  }

  List<Map<String, dynamic>> _daftar(String k) => [for (final x in (_server[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Map<String, dynamic> _isi(AntreanData a) => Map<String, dynamic>.from(jsonDecode(a.isi) as Map);

  StatusKirim _status(AntreanData a) => switch (a.status) {
    'ditolak' => StatusKirim.ditolak,
    'terkirim' => StatusKirim.terkirim,
    _ => StatusKirim.tertunda,
  };

  void _bangun() {
    final belum = _antrean.where((a) => a.status != 'terkirim').toList();
    tertunda = _antrean.where((a) => a.status == 'tertunda').length;

    harga = [for (final h in _daftar('harga')) HargaV.dariJson(h)];
    _bangunBayar();
    _bangunSlip();
    _bangunNota();
    _bangunGrading();
    _bangunBatch();
    _bangunPenerimaanPembeli();
    _bangunUjiTelusur();

    // Petani: server + pendaftaran yang belum diterima; ubah kontak tertunda ditimpakan.
    final pt = <String, PetaniV>{};
    for (final j in _daftar('petani')) {
      if (j['status'] != 'aktif') continue;
      pt[j['id'] as String] = PetaniV(
        id: j['id'] as String,
        kode: j['kode'] as String?,
        nama: j['nama'] as String,
        desa: j['desa'] as String,
        noHp: j['no_hp'] as String?,
        lahan: [
          for (final l in (j['lahan'] as List? ?? const []))
            LahanV(id: l['id'] as String, komoditas: Komoditas.dariKode(l['komoditas'] as String), luasHa: (l['luas_ha'] as num).toDouble()),
        ],
      );
    }
    for (final a in belum.where((a) => a.jenis == 'petani_daftar')) {
      final j = _isi(a);
      pt.putIfAbsent(
        j['id'] as String,
        () => PetaniV(
          id: j['id'] as String,
          nama: j['nama'] as String,
          desa: j['desa'] as String,
          noHp: j['no_hp'] as String?,
          lahan: [
            for (final l in (j['lahan'] as List? ?? const []))
              LahanV(id: l['id'] as String, komoditas: Komoditas.dariKode(l['komoditas'] as String), luasHa: (l['luas_ha'] as num).toDouble()),
          ],
          status: _status(a),
          galat: a.galat,
        ),
      );
    }
    for (final a in belum.where((a) => a.jenis == 'petani_ubah_kontak' && a.status == 'tertunda')) {
      final j = _isi(a);
      final p = pt[j['petani_id']];
      if (p == null) continue;
      pt[p.id] = PetaniV(
        id: p.id,
        kode: p.kode,
        nama: p.nama,
        desa: j['desa'] as String,
        noHp: j['no_hp'] as String?,
        lahan: p.lahan,
        status: p.status,
        galat: p.galat,
      );
    }
    petani = pt.values.toList()..sort((a, b) => a.nama.toLowerCase().compareTo(b.nama.toLowerCase()));

    // Transaksi pengumpul.
    final tr = <String, TransaksiV>{};
    for (final j in _daftar('transaksi').where((j) => j.containsKey('total'))) {
      final id = j['id'] as String;
      tr[id] = TransaksiV(
        id: id,
        kodeStruk: j['kode_struk'] as String,
        petaniId: j['petani_id'] as String,
        petaniNama: j['petani'] as String? ?? pt[j['petani_id']]?.nama ?? 'Petani',
        komoditas: Komoditas.dariKode(j['komoditas'] as String),
        kelas: Kelas.dariKode(j['kelas'] as String),
        alasan: [for (final x in (j['alasan_mutu'] as List? ?? const [])) AlasanMutu.dariKode('$x')],
        beratGram: (j['berat_gram'] as num).toInt(),
        hargaPerKg: (j['harga_per_kg'] as num? ?? 0).toInt(),
        hargaVersi: (j['harga_versi'] as num?)?.toInt(),
        total: (j['total'] as num).toInt(),
        waktu: DateTime.parse(j['waktu_perangkat'] as String).toLocal(),
        dikoreksi: j['dikoreksi'] == true,
        diterimaGudang: j['diterima_gudang'] == true,
      );
    }
    // Detail harga & alasan dari antrean lokal (struk) bila masih ada.
    for (final a in _antrean.where((a) => a.jenis == 'transaksi')) {
      final j = _isi(a);
      final id = j['id'] as String;
      final dariServer = tr[id];
      if (dariServer == null && a.status == 'terkirim') continue;
      tr[id] = TransaksiV(
        id: id,
        kodeStruk: j['kode_struk'] as String,
        petaniId: j['petani_id'] as String,
        petaniNama: pt[j['petani_id']]?.nama ?? 'Petani',
        komoditas: Komoditas.dariKode(j['komoditas'] as String),
        kelas: dariServer?.kelas ?? Kelas.dariKode(j['kelas'] as String),
        alasan: [for (final x in (j['alasan_mutu'] as List)) AlasanMutu.dariKode('$x')],
        beratGram: dariServer?.beratGram ?? (j['berat_gram'] as num).toInt(),
        hargaPerKg: dariServer?.hargaPerKg ?? (j['harga_per_kg'] as num).toInt(),
        hargaVersi: (j['harga_versi'] as num?)?.toInt(),
        total: dariServer?.total ?? (j['total'] as num).toInt(),
        waktu: a.dibuat,
        dikoreksi: dariServer?.dikoreksi ?? false,
        diterimaGudang: dariServer?.diterimaGudang ?? false,
        status: dariServer == null ? _status(a) : StatusKirim.terkirim,
        galat: dariServer == null ? a.galat : null,
      );
    }
    transaksi = tr.values.toList()..sort((a, b) => b.waktu.compareTo(a.waktu));

    // Koreksi.
    final ko = <String, KoreksiV>{};
    for (final j in _daftar('koreksi')) {
      ko[j['id'] as String] = KoreksiV(
        id: j['id'] as String,
        transaksiId: j['transaksi_id'] as String,
        jenis: JenisKoreksi.dariKode(j['jenis'] as String),
        nilaiBaru: Map<String, dynamic>.from(j['nilai_baru'] as Map),
        status: j['status'] as String,
        alasanKeputusan: j['alasan_keputusan'] as String?,
      );
    }
    for (final a in belum.where((a) => a.jenis == 'koreksi_ajukan')) {
      final j = _isi(a);
      ko.putIfAbsent(
        j['id'] as String,
        () => KoreksiV(
          id: j['id'] as String,
          transaksiId: j['transaksi_id'] as String,
          jenis: JenisKoreksi.dariKode(j['jenis'] as String),
          nilaiBaru: Map<String, dynamic>.from(j['nilai_baru'] as Map),
          status: 'menunggu',
          kirim: _status(a),
          galat: a.galat,
        ),
      );
    }
    for (final a in belum.where((a) => a.jenis == 'koreksi_tarik' && a.status == 'tertunda')) {
      final k = ko[_isi(a)['koreksi_id']];
      if (k != null) {
        ko[k.id] = KoreksiV(id: k.id, transaksiId: k.transaksiId, jenis: k.jenis, nilaiBaru: k.nilaiBaru, status: 'ditarik', kirim: StatusKirim.tertunda);
      }
    }
    koreksi = ko.values.toList();

    // Gudang: transaksi belum diterima, dikurangi yang sedang diterima (tertunda).
    final sedangDiterima = <String>{
      for (final a in belum.where((a) => a.jenis == 'penerimaan' && a.status == 'tertunda'))
        for (final x in (_isi(a)['transaksi_ids'] as List)) '$x',
    };
    trxGudang = [
      for (final j in _daftar('transaksi').where((j) => j.containsKey('pengumpul_id')))
        if (!sedangDiterima.contains(j['id']))
          TrxGudangV(
            id: j['id'] as String,
            kodeStruk: j['kode_struk'] as String,
            pengumpulId: j['pengumpul_id'] as String,
            pengumpul: j['pengumpul'] as String? ?? '-',
            petani: j['petani'] as String? ?? '-',
            komoditas: Komoditas.dariKode(j['komoditas'] as String),
            kelas: Kelas.dariKode(j['kelas'] as String),
            beratGram: (j['berat_gram'] as num).toInt(),
            waktu: DateTime.parse(j['waktu_perangkat'] as String).toLocal(),
          ),
    ];

    // Stok = server + mutasi tertunda.
    final st = <(Komoditas, Kelas), int>{};
    for (final j in _daftar('stok')) {
      st[(Komoditas.dariKode(j['komoditas'] as String), Kelas.dariKode(j['kelas'] as String))] = (j['berat_gram'] as num).toInt();
    }
    for (final a in belum.where((a) => a.status == 'tertunda')) {
      final j = _isi(a);
      if (a.jenis == 'penerimaan' || a.jenis == 'mutasi_keluar' || a.jenis == 'batch_kirim') {
        final k = (Komoditas.dariKode(j['komoditas'] as String), Kelas.dariKode(j['kelas'] as String));
        final g = switch (a.jenis) {
          'penerimaan' => j['berat_timbang_gram'] as num,
          'batch_kirim' => -(j['berat_kirim_gram'] as num),
          _ => -(j['berat_gram'] as num),
        };
        st[k] = (st[k] ?? 0) + g.toInt();
      }
    }
    stok = [
      for (final k in Komoditas.values)
        for (final c in Kelas.values) StokV(k, c, st[(k, c)] ?? 0),
    ];

    penerimaan = [
      for (final a in belum.where((a) => a.jenis == 'penerimaan').toList().reversed)
        () {
          final j = _isi(a);
          final tercatat = (j['berat_tercatat_gram'] as num).toInt();
          final timbang = (j['berat_timbang_gram'] as num).toInt();
          final persen = selisihTimbangPersen(tercatatGram: tercatat, timbangUlangGram: timbang);
          return PenerimaanV(
            id: j['id'] as String,
            pengumpul: j['pengumpul'] as String? ?? '-',
            komoditas: Komoditas.dariKode(j['komoditas'] as String),
            kelas: Kelas.dariKode(j['kelas'] as String),
            tercatatGram: tercatat,
            timbangGram: timbang,
            selisihPersen: persen,
            perluPeriksa: persen > (j['ambang'] as num? ?? 3),
            waktu: a.dibuat,
            status: _status(a),
            galat: a.galat,
          );
        }(),
      for (final j in _daftar('penerimaan'))
        PenerimaanV(
          id: j['id'] as String,
          pengumpul: j['pengumpul'] as String? ?? '-',
          komoditas: Komoditas.dariKode(j['komoditas'] as String),
          kelas: Kelas.dariKode(j['kelas'] as String),
          tercatatGram: (j['berat_tercatat_gram'] as num).toInt(),
          timbangGram: (j['berat_timbang_gram'] as num).toInt(),
          selisihPersen: (j['selisih_persen'] as num).toDouble(),
          perluPeriksa: j['perlu_periksa'] == true,
          waktu: DateTime.parse(j['waktu'] as String).toLocal(),
        ),
    ];

    // Kartu stok: yang belum terkirim di atas, lalu cermin server (terbaru dulu).
    mutasi = [
      for (final a in belum.where((a) => a.jenis == 'penerimaan' || a.jenis == 'mutasi_keluar' || a.jenis == 'batch_kirim').toList().reversed)
        () {
          final j = _isi(a);
          final keluar = a.jenis != 'penerimaan';
          return MutasiV(
            jenis: keluar ? 'keluar' : 'masuk',
            komoditas: Komoditas.dariKode(j['komoditas'] as String),
            kelas: Kelas.dariKode(j['kelas'] as String),
            gram: switch (a.jenis) {
              'penerimaan' => (j['berat_timbang_gram'] as num).toInt(),
              'batch_kirim' => -(j['berat_kirim_gram'] as num).toInt(),
              _ => -(j['berat_gram'] as num).toInt(),
            },
            keterangan: keluar ? 'Ke ${j['tujuan']}' : 'Dari ${j['pengumpul'] ?? 'pengumpul'}',
            waktu: a.dibuat,
            status: _status(a),
          );
        }(),
      for (final j in _daftar('mutasi'))
        MutasiV(
          jenis: j['jenis'] as String,
          komoditas: Komoditas.dariKode(j['komoditas'] as String),
          kelas: Kelas.dariKode(j['kelas'] as String),
          gram: (j['berat_gram'] as num).toInt(),
          keterangan: j['keterangan'] as String? ?? '',
          waktu: DateTime.parse(j['waktu'] as String).toLocal(),
        ),
    ];

    opname = [
      for (final a in belum.where((a) => a.jenis == 'opname'))
        OpnameV(
          id: _isi(a)['id'] as String,
          periode: DateTime(a.dibuat.year, a.dibuat.month),
          mode: _isi(a)['mode'] as String,
          status: 'menunggu_ttd',
          kirim: _status(a),
          galat: a.galat,
        ),
      for (final j in _daftar('opname'))
        OpnameV(id: j['id'] as String, periode: DateTime.parse(j['periode'] as String), mode: j['mode'] as String, status: j['status'] as String),
    ];
    saldoAwalAda =
        _server['saldo_awal_ada'] == true ||
        belum.any(
          (a) => a.status == 'tertunda' && (a.jenis == 'penerimaan' || a.jenis == 'mutasi_keluar' || (a.jenis == 'opname' && _isi(a)['mode'] == 'saldo_awal')),
        );

    ditolak = [
      for (final a in _antrean.where((a) => a.status == 'ditolak'))
        ItemDitolak(idKlien: a.idKlien, jenis: a.jenis, ringkas: _ringkas(a), pesan: pesanTolak(a.galat), waktu: a.dibuat),
    ];
  }

  String _ringkas(AntreanData a) {
    final j = _isi(a);
    return switch (a.jenis) {
      'petani_daftar' => 'Daftar petani ${j['nama']}',
      'transaksi' => 'Pembelian ${formatKg((j['berat_gram'] as num).toInt())} · struk ${j['kode_struk']}',
      'koreksi_ajukan' => 'Pengajuan koreksi',
      'penerimaan' => 'Penerimaan ${formatKg((j['berat_timbang_gram'] as num).toInt())}',
      'mutasi_keluar' => 'Barang keluar ${formatKg((j['berat_gram'] as num).toInt())}',
      'opname' => 'Opname ${j['mode'] == 'saldo_awal' ? 'saldo awal' : 'bulanan'}',
      'nota_kertas' => 'Nota kertas ${j['no_nota']} · ${formatKg((j['berat_gram'] as num).toInt())}',
      'cocok_nota' => 'Cocokkan nota',
      'cek_grading' => 'Cek grading struk ${j['kode_struk']} · kelas ${j['kelas']}',
      'uji_telusur' =>
        'Uji telusur batch ${ujiTelusur.where((u) => u.batchId == j['batch_id']).firstOrNull?.kode ?? ''} · ${j['tertelusur'] == true ? 'tertelusur' : 'tidak tertelusur'}',
      'penerimaan_pembeli' =>
        'Penerimaan pembeli batch ${batch.where((b) => b.id == j['batch_id']).firstOrNull?.kode ?? ''}${j['menggantikan'] == null ? '' : ' (koreksi)'}',
      'batch_simpan' => 'Batch ${j['kode']} · ${(j['transaksi_ids'] as List).length} transaksi',
      'batch_kirim' => 'Kirim batch ke ${j['tujuan']} · ${formatKg((j['berat_kirim_gram'] as num).toInt())}',
      'batch_batal' => 'Batalkan batch',
      _ => a.jenis,
    };
  }

  // -------------------------------------------------------------------------
  // Pencarian & aturan
  // -------------------------------------------------------------------------

  /// Harga yang berlaku untuk komoditas pada [waktu] (sama dengan inti.harga_pada;
  /// server sudah hanya mengirim harga untuk wilayah pengguna).
  HargaV? hargaBerlaku(Komoditas k, DateTime waktu) {
    final hari = DateTime(waktu.year, waktu.month, waktu.day);
    final calon = harga.where((h) => h.komoditas == k && !h.dari.isAfter(hari)).toList()
      ..sort((x, y) {
        final w = (x.wilayahId == null ? 1 : 0).compareTo(y.wilayahId == null ? 1 : 0);
        if (w != 0) return w;
        final d = y.dari.compareTo(x.dari);
        return d != 0 ? d : y.versi.compareTo(x.versi);
      });
    return calon.firstOrNull;
  }

  PetaniV? cariPetani(String id) => petani.where((p) => p.id == id).firstOrNull;
  TransaksiV? cariTransaksi(String id) => transaksi.where((t) => t.id == id).firstOrNull;
  KoreksiV? koreksiMenunggu(String transaksiId) =>
      koreksi.where((k) => k.transaksiId == transaksiId && (k.status == 'menunggu' || k.status == 'menunggu_keuangan')).firstOrNull;

  /// Petani dengan nama mirip di desa yang sama (ditandai sebelum menyimpan).
  List<PetaniV> petaniMirip(String nama, String desa, String? noHp) {
    final n = nama.trim().toLowerCase(), d = desa.trim().toLowerCase();
    return petani.where((p) => (p.nama.toLowerCase() == n && p.desa.toLowerCase() == d) || (noHp != null && noHp.isNotEmpty && p.noHp == noHp)).toList();
  }

  int jumlahCetak(String transaksiId) => _cetak[transaksiId] ?? 0;

  // -------------------------------------------------------------------------
  // Pencatatan (selalu offline dulu)
  // -------------------------------------------------------------------------

  Future<void> _antrekan(String jenis, Map<String, dynamic> isi) async {
    await db.tambahAntrean(_uuid.v4(), jenis, jsonEncode(isi), _jam());
    _antrean = await db.bacaAntrean();
    _bangun();
    notifyListeners();
  }

  Future<String> daftarPetani({required String nama, required String desa, String? noHp, required List<(Komoditas, double)> lahan}) async {
    final id = _uuid.v4();
    await _antrekan('petani_daftar', {
      'id': id,
      'nama': nama.trim(),
      'desa': desa.trim(),
      if (noHp != null && noHp.trim().isNotEmpty) 'no_hp': noHp.trim(),
      'persetujuan_pada': _jam().toUtc().toIso8601String(),
      'lahan': [
        for (final (k, ha) in lahan) {'id': _uuid.v4(), 'komoditas': k.kode, 'luas_ha': ha},
      ],
    });
    return id;
  }

  Future<void> ubahKontakPetani(String petaniId, {required String desa, String? noHp}) =>
      _antrekan('petani_ubah_kontak', {'petani_id': petaniId, 'desa': desa.trim(), 'no_hp': noHp?.trim() ?? ''});

  /// Perubahan nama/rekening butuh persetujuan admin (data sensitif).
  Future<void> ajukanUbahPetani(String petaniId, String jenis, Map<String, String> nilai, String keterangan) =>
      _antrekan('petani_ajukan', {'id': _uuid.v4(), 'petani_id': petaniId, 'jenis': jenis, 'nilai_baru': nilai, 'keterangan': keterangan});

  String _kodeStruk() => buatKodeStruk(() => _acak.nextInt(256));

  /// Mencatat pembelian. Harga diambil dari versi yang berlaku (pengumpul tidak
  /// bisa mengetik harga). Mengembalikan transaksi untuk struk.
  Future<TransaksiV> catatTransaksi({
    required PetaniV petani,
    required Komoditas komoditas,
    required Kelas kelas,
    required List<AlasanMutu> alasan,
    required int beratGram,
    required HargaV harga,
    bool beratBesarDikonfirmasi = false,
    String? noNota,
  }) async {
    final id = _uuid.v4();
    final perKg = harga.perKg(kelas);
    final total = hitungTotal(beratGram: beratGram, hargaPerKg: perKg);
    final kode = _kodeStruk();
    await _antrekan('transaksi', {
      'id': id,
      'kode_struk': kode,
      'petani_id': petani.id,
      'komoditas': komoditas.kode,
      'kelas': kelas.kode,
      'alasan_mutu': [for (final a in alasan) a.kode],
      'berat_gram': beratGram,
      'harga_id': harga.id,
      'harga_versi': harga.versi,
      'harga_per_kg': perKg,
      'total': total,
      if (beratBesarDikonfirmasi) 'berat_besar_dikonfirmasi': true,
      if (noNota != null && noNota.trim().isNotEmpty) 'no_nota': noNota.trim().toUpperCase(),
    });
    return cariTransaksi(id)!;
  }

  /// Struk dibagikan/ditampilkan lagi = SALINAN; jumlahnya dicatat ke server.
  Future<int> catatCetak(String transaksiId) async {
    final n = (_cetak[transaksiId] ?? 0) + 1;
    _cetak[transaksiId] = n;
    await db.simpanCermin('cetak', jsonEncode(_cetak), _jam());
    if (n > 1) {
      await _antrekan('cetak_struk', {'id': _uuid.v4(), 'transaksi_id': transaksiId, 'salinan': true});
    }
    notifyListeners();
    return n;
  }

  Future<void> ajukanKoreksi({
    required String transaksiId,
    required JenisKoreksi jenis,
    required Map<String, dynamic> nilaiBaru,
    required String keterangan,
    String? fotoBase64,
  }) => _antrekan('koreksi_ajukan', {
    'id': _uuid.v4(),
    'transaksi_id': transaksiId,
    'jenis': jenis.kode,
    'nilai_baru': nilaiBaru,
    'keterangan': keterangan.trim(),
    'foto_base64': ?fotoBase64,
  });

  Future<void> tarikKoreksi(String koreksiId) => _antrekan('koreksi_tarik', {'koreksi_id': koreksiId});

  Future<PenerimaanV> catatPenerimaan({required List<TrxGudangV> trx, required int beratTimbangGram, required Parameter p}) async {
    final id = _uuid.v4();
    final t0 = trx.first;
    await _antrekan('penerimaan', {
      'id': id,
      'pengumpul_id': t0.pengumpulId,
      'pengumpul': t0.pengumpul,
      'komoditas': t0.komoditas.kode,
      'kelas': t0.kelas.kode,
      'transaksi_ids': [for (final t in trx) t.id],
      'berat_tercatat_gram': trx.fold<int>(0, (s, t) => s + t.beratGram),
      'berat_timbang_gram': beratTimbangGram,
      'ambang': p.ambangSelisihTimbangPersen,
    });
    return penerimaan.firstWhere((x) => x.id == id);
  }

  Future<void> catatKeluar({required Komoditas komoditas, required Kelas kelas, required int beratGram, required String tujuan}) =>
      _antrekan('mutasi_keluar', {'id': _uuid.v4(), 'komoditas': komoditas.kode, 'kelas': kelas.kode, 'berat_gram': beratGram, 'tujuan': tujuan.trim()});

  Future<void> catatOpname({required String mode, required List<(Komoditas, Kelas, int, String?)> baris}) => _antrekan('opname', {
    'id': _uuid.v4(),
    'mode': mode,
    'baris': [
      for (final (k, c, g, alasan) in baris) {'komoditas': k.kode, 'kelas': c.kode, 'fisik_gram': g, 'alasan': ?alasan},
    ],
  });

  int stokGram(Komoditas k, Kelas c) => stok.firstWhere((s) => s.komoditas == k && s.kelas == c).gram;

  Future<void> buangDitolak(String idKlien) async {
    await db.hapusAntrean(idKlien);
    _antrean = await db.bacaAntrean();
    _bangun();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Sinkron
  // -------------------------------------------------------------------------

  /// Mengirim antrean lalu menarik data terbaru. Galat jaringan dilempar ke pemanggil.
  /// [hanyaKirim]: akun nonaktif masih boleh mengirim data lama, tetapi tidak menarik.
  Future<void> sinkron({bool hanyaKirim = false}) async {
    final b = backend;
    if (b == null) return;
    for (var putaran = 0; putaran < 20; putaran++) {
      final batch = await db.antreanTertunda();
      if (batch.isEmpty) break;
      final hasil = await b.kirimAntrean([
        for (final a in batch) {'id_klien': a.idKlien, 'jenis': a.jenis, 'waktu_perangkat': a.dibuat.toUtc().toIso8601String(), 'isi': jsonDecode(a.isi)},
      ]);
      var maju = 0;
      for (final h in hasil) {
        final id = '${h['id_klien']}';
        switch (h['hasil']) {
          case 'diterima':
            await db.tandaiAntrean(id, 'terkirim', waktu: _jam());
            maju++;
          case 'ditolak':
            await db.tandaiAntrean(id, 'ditolak', galat: h['galat'] as String?, waktu: _jam());
            maju++;
        }
      }
      if (maju == 0) break; // galat sementara di server: coba lagi nanti
    }
    if (!hanyaKirim) {
      final d = await b.tarikData();
      await db.simpanCermin('tarik', jsonEncode(d), _jam());
      await db.buangTerkirim();
      await _tarikPanduan(b);
    }
    await muat();
  }
}
