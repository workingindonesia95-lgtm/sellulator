// compare_brand.dart
//
// Letak file: lib/calculators/compare_brand.dart
//
// Kontrak bersama untuk layar "Bandingkan". Tiap brand punya satu kelas turunan
// BrandCompare (ditempel di akhir file kalkulatornya, lihat jembatan_brand.md)
// yang:
//   - menampilkan UI kalkulator brand itu sendiri dalam mode tertanam
//     (status toko, kategori, saran harga jual, program & biaya tambahan),
//     lewat parameter `embed` pada layar kalkulatornya,
//   - menghitung laba memakai rumus kalkulator brand itu (_profitAt).
// Layar kalkulator brand dalam mode tertanam tidak menggambar apa pun sendiri:
// ia mengisi `CmpBagian` (kategori, status toko, saran harga, program, ...)
// dan layar Bandingkan yang menaruh tiap bagian di kolomnya.
// Yang dipakai bersama semua brand hanya: modal, harga jual, biaya lain dan
// affiliasi. Pengaturan tiap brand (status toko, kategori, program, biaya
// tambahan seller / platform) disimpan sendiri oleh layar Bandingkan, terpisah
// dari pengaturan di kalkulator masing-masing brand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';

import '../app/palette.dart' show accent, cLine, cSub, cSurface2, cText;

/// Hasil hitung satu brand untuk harga tertentu.
class BrandHasil {
  const BrandHasil({
    required this.kategori,
    required this.profit,
    required this.potongan,
    required this.rincian,
  });

  /// Nama kategori yang dipilih di brand ini.
  final String kategori;

  /// Laba bersih per pcs (Rp), bisa negatif.
  final double profit;

  /// Total potongan platform per pcs (Rp), di luar modal dan biaya lain.
  final double potongan;

  /// Rincian potongan. Jumlah negatif = potongan biaya (mengurangi biaya).
  final List<({String label, double amount})> rincian;
}

/// Potongan UI satu brand yang dipasang layar Bandingkan di kolomnya masing-
/// masing. Diisi layar kalkulator brand (mode tertanam) setiap kali dibangun.
/// Bagian yang tidak dimiliki brand itu (mis. Akulaku tanpa program) null.
class CmpBagian {
  const CmpBagian({
    this.cari,
    this.status,
    this.daftar,
    this.proses,
    this.aff,
    this.saran,
    this.opsional,
    this.opsionalJudul,
  });

  /// Kolom pencarian kategori.
  final Widget? cari;

  /// Status toko (Reguler / Mall / Star, tipe toko Blibli, dll.).
  final Widget? status;

  /// Hasil pencarian, kategori terpilih, terakhir dipakai dan saran kategori.
  final Widget? daftar;

  /// Kolom ke-3 milik brand (biaya proses / layanan / admin, terkunci).
  final Widget? proses;

  /// Kolom affiliasi lengkap dengan petunjuk khusus brand.
  final Widget? aff;

  /// Saran harga jual + bar target profit.
  final Widget? saran;

  /// Program & biaya tambahan (seller / platform).
  final Widget? opsional;

  /// Judul bagian [opsional]; null = "Program & biaya tambahan".
  final String? opsionalJudul;
}

/// Jembatan antara layar Bandingkan dan layar kalkulator brand (mode tertanam).
class CmpEmbed {
  CmpEmbed({
    required this.id,
    required this.modal,
    required this.sell,
    required this.extra,
    required this.aff,
    required this.onUbah,
  });

  /// Id brand (dipakai sebagai nama file pengaturan Bandingkan).
  final String id;

  /// Input bersama semua brand (dimiliki layar Bandingkan).
  final TextEditingController modal, sell, extra, aff;

  /// Dipanggil layar brand setiap pengaturannya berubah.
  final VoidCallback onUbah;

  late final Listenable harga = Listenable.merge([modal, sell, extra, aff]);

  /// Diisi layar brand saat aktif: hitung laba dengan pengaturan brand itu.
  BrandHasil? Function(double sell, double modal, double extra)? hitungFn;

  /// Diisi layar brand: data biaya + pengaturan tersimpan sudah siap.
  bool siap = false;

  /// Pesan error baca data, null bila tidak ada.
  String? error;

  /// Potongan UI brand untuk layar Bandingkan. Diisi layar brand saat build
  /// (tanpa notifikasi: layar brand memanggil [ubah] lewat setState-nya).
  CmpBagian? bagian;

  void ubah() => onUbah();
}

/// Satu brand yang ikut dibandingkan.
abstract class BrandCompare extends ChangeNotifier {
  String get id;
  String get nama;
  Color get warna;

  CmpEmbed? _embed;

  /// Hubungkan input bersama (dipanggil sekali oleh layar Bandingkan).
  void sambung({
    required TextEditingController modal,
    required TextEditingController sell,
    required TextEditingController extra,
    required TextEditingController aff,
  }) {
    _embed ??= CmpEmbed(
      id: id,
      modal: modal,
      sell: sell,
      extra: extra,
      aff: aff,
      onUbah: notifyListeners,
    );
  }

  CmpEmbed get embed => _embed!;

  /// true bila data biaya dan pengaturan brand sudah terbaca.
  bool get siap => _embed?.siap ?? false;

  /// Pesan error baca data, null bila tidak ada.
  String? get error => _embed?.error;

  /// Potongan UI brand ini (null selama data belum siap).
  CmpBagian? get bagian => _embed?.bagian;

  /// null bila belum bisa dihitung (kategori belum dipilih, dll.) atau layar
  /// brand belum tampil.
  BrandHasil? hitung(double sell, double modal, double extra) =>
      _embed?.hitungFn?.call(sell, modal, extra);

  /// Layar kalkulator brand ini (mode tertanam). Ia sendiri tak menampilkan
  /// apa-apa; hasil gambarnya ada di [bagian]. Harus tetap terpasang di pohon
  /// widget selama brand aktif (boleh Offstage) supaya hitungannya hidup.
  Widget editor(BuildContext context);

  bool _mati = false;

  @override
  void notifyListeners() {
    if (!_mati) super.notifyListeners();
  }

  @override
  void dispose() {
    _mati = true;
    super.dispose();
  }
}

// ============================================================================
// Penyimpanan layar Bandingkan (file terpisah, tidak menyentuh pengaturan
// kalkulator masing-masing brand)
// ============================================================================
class CmpStore {
  static Future<File> _file() async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return File(pth.join(d.path, 'bandingkan_prefs.json'));
  }

  /// Pengaturan satu brand di layar Bandingkan (file sendiri per brand).
  static Future<File> _fileBrand(String id) async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return File(pth.join(d.path, 'bandingkan_$id.json'));
  }

  static Future<Map<String, dynamic>> bacaBrand(String id) async {
    try {
      final f = await _fileBrand(id);
      if (await f.exists()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) return Map<String, dynamic>.from(m);
      }
    } catch (_) {}
    return {};
  }

  static Future<void> tulisBrand(String id, Map<String, dynamic> m) async {
    try {
      await (await _fileBrand(id)).writeAsString(jsonEncode(m));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> baca() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) return Map<String, dynamic>.from(m);
      }
    } catch (_) {}
    return {};
  }

  static Future<void> tulis(Map<String, dynamic> m) async {
    try {
      await (await _file()).writeAsString(jsonEncode(m));
    } catch (_) {}
  }
}

// ============================================================================
// Pembantu angka
// ============================================================================

/// Ambil angka dari teks input (hanya digit, koma dan titik desimal).
double cmpParse(String s) {
  final t = s.trim().replaceAll(',', '.');
  return double.tryParse(t) ?? 0;
}

/// Ambil bilangan bulat Rupiah dari teks (abaikan pemisah ribuan).
double cmpParseRp(String s) {
  final d = s.replaceAll(RegExp(r'[^0-9]'), '');
  return d.isEmpty ? 0 : double.parse(d);
}

String cmpRp(num v) {
  final r = v.round();
  final s = r.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${r < 0 ? '-' : ''}Rp$b';
}

// ============================================================================
// Widget pengaturan bersama
// ============================================================================

Widget cmpLabel(String t) => Padding(
  padding: const EdgeInsets.only(top: 10, bottom: 6),
  child: Text(
    t,
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: cSub,
      letterSpacing: 0.2,
    ),
  ),
);

Widget cmpSwitch(
  String title,
  bool value,
  ValueChanged<bool>? onChanged, {
  String? sub,
}) => SwitchListTile(
  dense: true,
  contentPadding: EdgeInsets.zero,
  visualDensity: VisualDensity.compact,
  title: Text(title, style: TextStyle(fontSize: 13.5, color: cText)),
  subtitle: sub == null
      ? null
      : Text(sub, style: TextStyle(fontSize: 11.5, color: cSub)),
  value: value,
  onChanged: onChanged,
);

Widget cmpChips<T>(
  List<T> items,
  String Function(T) label,
  bool Function(T) selected,
  void Function(T) onTap,
) => Wrap(
  spacing: 6,
  runSpacing: 6,
  children: [
    for (final i in items)
      FilterChip(
        label: Text(label(i), style: const TextStyle(fontSize: 12)),
        selected: selected(i),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => onTap(i),
      ),
  ],
);

/// Kolom angka kecil (mis. komisi affiliasi %). Kosong = null.
class CmpNumField extends StatefulWidget {
  const CmpNumField({
    super.key,
    required this.label,
    required this.onChanged,
    this.suffix = '%',
    this.initial,
  });

  final String label;
  final String suffix;
  final double? initial;
  final ValueChanged<double?> onChanged;

  @override
  State<CmpNumField> createState() => _CmpNumFieldState();
}

class _CmpNumFieldState extends State<CmpNumField> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial == null ? '' : '${widget.initial}',
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      child: TextField(
        controller: _c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
        style: const TextStyle(fontSize: 13.5),
        decoration: InputDecoration(
          isDense: true,
          labelText: widget.label,
          suffixText: widget.suffix,
          border: const OutlineInputBorder(),
        ),
        onChanged: (s) =>
            widget.onChanged(s.trim().isEmpty ? null : cmpParse(s)),
      ),
    );
  }
}

/// Pencari kategori manual: ketik kata kunci, pilih salah satu hasil.
class CmpKategoriPicker<T> extends StatefulWidget {
  const CmpKategoriPicker({
    super.key,
    required this.cari,
    required this.label,
    required this.terpilih,
    required this.onPilih,
    this.hint = 'Cari kategori (mis. kaos pria)',
  });

  final List<T> Function(String q) cari;
  final String Function(T) label;
  final T? terpilih;
  final ValueChanged<T?> onPilih;
  final String hint;

  @override
  State<CmpKategoriPicker<T>> createState() => _CmpKategoriPickerState<T>();
}

class _CmpKategoriPickerState<T> extends State<CmpKategoriPicker<T>> {
  final _c = TextEditingController();
  List<T> _hits = <T>[];

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.terpilih;
    if (sel != null) {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(
          color: cSurface2,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.label(sel),
                style: TextStyle(fontSize: 13, color: cText),
              ),
            ),
            IconButton(
              tooltip: 'Ganti kategori',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () {
                widget.onPilih(null);
                setState(() => _hits = <T>[]);
              },
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _c,
          style: const TextStyle(fontSize: 13.5),
          decoration: InputDecoration(
            isDense: true,
            hintText: widget.hint,
            prefixIcon: const Icon(Icons.search, size: 18),
            border: const OutlineInputBorder(),
          ),
          onChanged: (q) => setState(
            () => _hits = q.trim().isEmpty ? <T>[] : widget.cari(q),
          ),
        ),
        if (_hits.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              border: Border.all(color: cLine),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                for (final h in _hits)
                  InkWell(
                    onTap: () {
                      widget.onPilih(h);
                      _c.clear();
                      setState(() => _hits = <T>[]);
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Text(
                        widget.label(h),
                        style: TextStyle(fontSize: 12.5, color: cText),
                      ),
                    ),
                  ),
              ],
            ),
          )
        else if (_c.text.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Tidak ada kategori yang cocok.',
              style: TextStyle(fontSize: 12, color: cSub),
            ),
          ),
      ],
    );
  }
}
