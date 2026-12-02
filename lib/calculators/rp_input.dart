// rp_input.dart — Input nominal rupiah dengan titik ribuan otomatis.
//
// Dipakai semua kalkulator brand (Shopee, Lazada, TikTok Shop, Blibli, Akulaku):
//   • RpController → controller yang SELALU menyimpan teks berformat "150.000",
//                    juga saat diisi lewat kode (mis. harga jual otomatis).
//   • RpFormatter  → memformat saat pengguna mengetik, kursor tetap di tempat.
//   • rpDigits     → ambil angkanya saja ("150.000" → "150000") untuk disimpan.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// "150000" → "150.000" (karakter non-angka dibuang, nol di depan dihapus).
String rpGroup(String s) {
  var d = s.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.isEmpty) return '';
  d = d.replaceFirst(RegExp(r'^0+(?=[0-9])'), '');
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) b.write('.');
    b.write(d[i]);
  }
  return b.toString();
}

/// "150.000" → "150000".
String rpDigits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

class RpFormatter extends TextInputFormatter {
  const RpFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final raw = newValue.text;
    final f = rpGroup(raw);
    if (f.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }
    final off = newValue.selection.extentOffset.clamp(0, raw.length);
    final left = rpDigits(raw.substring(0, off)).length;
    var pos = 0, seen = 0;
    while (pos < f.length && seen < left) {
      if (f[pos] != '.') seen++;
      pos++;
    }
    return TextEditingValue(
      text: f,
      selection: TextSelection.collapsed(offset: pos),
    );
  }
}

/// Controller nominal rupiah: setiap `text = ...` otomatis diberi titik ribuan.
class RpController extends TextEditingController {
  RpController({String? text}) : super(text: text == null ? null : rpGroup(text));

  @override
  set text(String newText) {
    super.text = rpGroup(newText);
  }
}
