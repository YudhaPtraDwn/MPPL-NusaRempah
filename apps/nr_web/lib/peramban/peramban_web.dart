import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Membuka pemilih berkas gambar (JPEG/PNG). null bila dibatalkan.
Future<Uint8List?> pilihGambar() {
  final hasil = Completer<Uint8List?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png';
  input.onchange = (web.Event _) {
    final f = input.files?.item(0);
    if (f == null) return hasil.complete(null);
    f.arrayBuffer().toDart.then((b) => hasil.complete(b.toDart.asUint8List()), onError: (_) => hasil.complete(null));
  }.toJS;
  input.oncancel = (web.Event _) {
    if (!hasil.isCompleted) hasil.complete(null);
  }.toJS;
  input.click();
  return hasil.future;
}

void cetakHalaman() => web.window.print();

/// Membuka pemilih berkas teks (CSV). null bila dibatalkan.
Future<String?> pilihBerkasTeks() {
  final hasil = Completer<String?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.csv,.txt,text/csv,text/plain';
  input.onchange = (web.Event _) {
    final f = input.files?.item(0);
    if (f == null) return hasil.complete(null);
    f.text().toDart.then((t) => hasil.complete(t.toDart), onError: (_) => hasil.complete(null));
  }.toJS;
  input.oncancel = (web.Event _) {
    if (!hasil.isCompleted) hasil.complete(null);
  }.toJS;
  input.click();
  return hasil.future;
}

/// Mengunduh teks sebagai berkas (mis. CSV) di peramban.
void unduhTeks(String nama, String isi) {
  final blob = web.Blob([isi.toJS].toJS, web.BlobPropertyBag(type: 'text/csv;charset=utf-8'));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = nama;
  a.click();
  web.URL.revokeObjectURL(url);
}
