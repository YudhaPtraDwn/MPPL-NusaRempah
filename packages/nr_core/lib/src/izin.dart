import 'peran.dart';

/// Izin granular. Matriks di bawah adalah satu-satunya sumber kebenaran:
/// SQL `inti.izin_peran` dibuat ulang darinya dengan `tool/gen_izin_sql.dart`
/// dan diuji agar tidak menyimpang (dokumen v3.1 Bagian 6.2).
enum Izin {
  // Petani & lahan
  petaniDaftar('petani.daftar'),
  petaniBacaBinaan('petani.baca_binaan'),
  petaniUbahKontak('petani.ubah_kontak'),
  petaniAjukanUbahSensitif('petani.ajukan_ubah_sensitif'),
  petaniBacaNama('petani.baca_nama'),
  petaniBacaRekening('petani.baca_rekening'),
  petaniBacaSemua('petani.baca_semua'),
  petaniKelola('petani.kelola'),
  petaniSetujuiUbahSensitif('petani.setujui_ubah_sensitif'),
  petaniTarikPersetujuan('petani.tarik_persetujuan'),

  // Pengguna, perangkat, parameter, audit
  penggunaKelola('pengguna.kelola'),
  perangkatKelola('perangkat.kelola'),
  perangkatAktivasiSendiri('perangkat.aktivasi_sendiri'),
  parameterBaca('parameter.baca'),
  parameterUbah('parameter.ubah'),
  auditBaca('audit.baca'),

  // Harga acuan
  hargaBaca('harga.baca'),
  hargaKelola('harga.kelola'),

  // Transaksi, nota kertas, koreksi
  transaksiCatat('transaksi.catat'),
  transaksiBacaSendiri('transaksi.baca_sendiri'),
  transaksiBacaSemua('transaksi.baca_semua'),
  notaKertasInput('nota_kertas.input'),
  koreksiAjukan('koreksi.ajukan'),
  koreksiSetujui('koreksi.setujui'),
  koreksiSetujuiDibayar('koreksi.setujui_dibayar'),

  // Gudang, batch, mutu
  stokKelola('stok.kelola'),
  stokBaca('stok.baca'),
  opnameKelola('opname.kelola'),
  opnameTtdKeuangan('opname.ttd_keuangan'),
  batchKelola('batch.kelola'),
  batchBaca('batch.baca'),
  penerimaanCatat('penerimaan.catat'),
  gradingCek('grading.cek'),
  telusurUji('telusur.uji'),

  // Pembayaran & fee
  bayarKelola('bayar.kelola'),
  bayarBacaBinaan('bayar.baca_binaan'),
  bayarSerahTunai('bayar.serah_tunai'),
  feeBacaSendiri('fee.baca_sendiri'),
  feeKelola('fee.kelola'),

  // Pengaduan
  aduanCatat('aduan.catat'),
  aduanKelola('aduan.kelola'),
  aduanBacaBayar('aduan.baca_bayar'),

  // Dasbor & data bulanan
  dasborBaca('dasbor.baca'),
  dataBulananIsi('data_bulanan.isi'),
  dataBulananKunci('data_bulanan.kunci'),
  dataBulananBaca('data_bulanan.baca'),
  surveiIsi('survei.isi'),

  // Cadangan basis data: catat & baca hasil uji pemulihan
  cadanganKelola('cadangan.kelola'),
  cadanganBaca('cadangan.baca'),

  // Pembeli: tindak lanjut permintaan penawaran dari katalog publik
  pembeliKelola('pembeli.kelola');

  const Izin(this.kode);
  final String kode;

  static Izin dariKode(String kode) => Izin.values.firstWhere(
        (i) => i.kode == kode,
        orElse: () => throw ArgumentError.value(kode, 'kode', 'izin tidak dikenal'),
      );
}

/// Matriks izin per peran. Prinsip: setiap izin diberikan sesempit mungkin,
/// dan tidak ada izin "hapus" untuk data yang bernilai audit.
const Map<Peran, Set<Izin>> matriksIzin = {
  Peran.pengumpul: {
    Izin.petaniDaftar,
    Izin.petaniBacaBinaan,
    Izin.petaniUbahKontak,
    Izin.petaniAjukanUbahSensitif,
    Izin.perangkatAktivasiSendiri,
    Izin.parameterBaca,
    Izin.hargaBaca,
    Izin.transaksiCatat,
    Izin.transaksiBacaSendiri,
    Izin.koreksiAjukan,
    Izin.bayarBacaBinaan,
    Izin.bayarSerahTunai,
    Izin.feeBacaSendiri,
  },
  Peran.gudang: {
    Izin.petaniBacaNama,
    Izin.perangkatAktivasiSendiri,
    Izin.parameterBaca,
    Izin.hargaBaca,
    Izin.transaksiBacaSemua,
    Izin.notaKertasInput,
    Izin.stokKelola,
    Izin.opnameKelola,
    Izin.batchKelola,
  },
  Peran.mutu: {
    Izin.perangkatAktivasiSendiri,
    Izin.parameterBaca,
    Izin.hargaBaca,
    Izin.batchBaca,
    Izin.penerimaanCatat,
    Izin.gradingCek,
    Izin.telusurUji,
  },
  Peran.keuangan: {
    Izin.petaniBacaRekening,
    Izin.parameterBaca,
    Izin.auditBaca,
    Izin.hargaBaca,
    Izin.transaksiBacaSemua,
    Izin.koreksiSetujuiDibayar,
    Izin.stokBaca,
    Izin.opnameTtdKeuangan,
    Izin.batchBaca,
    Izin.bayarKelola,
    Izin.feeKelola,
    Izin.aduanBacaBayar,
    Izin.dasborBaca,
    Izin.dataBulananIsi,
  },
  Peran.admin: {
    Izin.petaniBacaSemua,
    Izin.petaniKelola,
    Izin.petaniSetujuiUbahSensitif,
    Izin.petaniTarikPersetujuan,
    Izin.penggunaKelola,
    Izin.perangkatKelola,
    Izin.parameterBaca,
    Izin.parameterUbah,
    Izin.auditBaca,
    Izin.hargaBaca,
    Izin.hargaKelola,
    Izin.transaksiBacaSemua,
    Izin.koreksiSetujui,
    Izin.stokBaca,
    Izin.batchBaca,
    Izin.aduanCatat,
    Izin.aduanKelola,
    Izin.dasborBaca,
    Izin.dataBulananIsi,
    Izin.dataBulananKunci,
    Izin.surveiIsi,
    Izin.cadanganKelola,
    Izin.pembeliKelola,
  },
  Peran.pendamping: {
    Izin.petaniTarikPersetujuan,
    Izin.parameterBaca,
    Izin.auditBaca,
    Izin.aduanCatat,
    Izin.aduanKelola,
    Izin.surveiIsi,
  },
  Peran.pengurus: {
    Izin.parameterBaca,
    Izin.auditBaca,
    Izin.dasborBaca,
    Izin.dataBulananBaca,
    Izin.cadanganBaca,
  },
};

bool punyaIzin(Peran peran, Izin izin) => matriksIzin[peran]!.contains(izin);
