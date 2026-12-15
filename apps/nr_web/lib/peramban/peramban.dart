/// Fitur khusus peramban (pilih berkas, cetak). Di uji VM dipakai versi tiruan.
library;

export 'peramban_tiruan.dart' if (dart.library.js_interop) 'peramban_web.dart';
