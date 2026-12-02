// akulaku_calculator.dart — Kalkulator Akulaku untuk Sellulator: laba bersih per pcs.
// Dibuka dari menu Akulaku di dashboard.
//
// Versi RINGKAS (sengaja lebih sederhana dari Shopee):
//   • Toko hanya 1 jenis (lokal) — tidak ada Star / Mall.
//   • Biaya platform hanya 2 elemen, keduanya persen dari harga jual:
//       1. Komisi  → mengikuti kategori produk
//       2. Fee     → tarif sama untuk semua kategori (di data: 1,5%)
//   • Tambahan opsional: "Biaya lain per pcs" (Rp) dan Ads ROAS.
//
// Sumber data (STATIS, tertanam di aplikasi, tanpa internet):
//   assets/kalkulator/admin_akulaku.xlsx — 1 tab, kolom dibaca berdasarkan
//   NAMA HEADER: "Kategori" (grup A–E) · "Kategori produk" · "Komisi" · "Fee".
// Untuk memperbarui tarif: ganti file xlsx, naikkan versi di pubspec.yaml,
// lalu build ulang.
//
// Catatan sel angka: sel berformat persen dibaca apa adanya (2,5% → 2.5).
// Sel biasa yang nilainya <= 1 dianggap pecahan (0.025 → 2,5%).

import 'dart:convert';
import 'dart:math' show max;

import 'package:archive/archive.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, rootBundle;
import 'rp_input.dart';
import 'package:xml/xml.dart';

import '../app/nav.dart' show titleBarExtra;
import '../app/palette.dart'
    show
        accent,
        cBg,
        cLine,
        cMute,
        cSub,
        cSurface,
        cSurface2,
        cText,
        isDark,
        syncPalette;
import '../widgets/ads_roas_panel.dart' show AdsRoasPanel;
import '../widgets/alat_menu.dart' show AlatMenuButton;
import '../widgets/title_back_button.dart'
    show TitleBackSlot, titleBackDesktop;
import 'compare_brand.dart';
import 'coret_saran.dart' show saranCoretKategori;
import 'harga_coret.dart';
import 'massal_engine.dart';
import 'product_log.dart';

const String _kAsset = 'assets/kalkulator/admin_akulaku.xlsx';
const Color _kAkuRed = Color(0xFFE5242B); // warna brand Akulaku
const Color _kPlatformOrange = Color(0xFFFF9500);

// ============================================================================
// FORMAT ANGKA
// ============================================================================
String _rp(num v) {
  final r = v.round();
  final s = r.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${r < 0 ? '-' : ''}Rp$b';
}

/// Tiap potongan dibulatkan ke rupiah penuh (setengah ke atas).
double _rnd(double v) => double.parse(v.toStringAsFixed(6)).roundToDouble();

String _fmtPct(double v) {
  var s = v.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '${s.replaceAll('.', ',')}%';
}

// ============================================================================
// MODEL DATA
// ============================================================================
class AkuCategory {
  AkuCategory({
    required this.name,
    required this.group,
    required this.komisi,
    required this.fee,
  }) : lname = name.toLowerCase();

  final String name;
  final String lname;
  final String group; // huruf grup A–E dari kolom "Kategori"
  final double komisi; // % dari harga jual
  final double fee; // % dari harga jual

  double get total => komisi + fee;
  String get key => '$group|$name';
}

class _Fees {
  const _Fees(this.komisi, this.fee);
  final double komisi; // Rp
  final double fee; // Rp
  double get total => komisi + fee;
}

_Fees _feesOf(double sell, AkuCategory c) =>
    _Fees(_rnd(sell * c.komisi / 100), _rnd(sell * c.fee / 100));

double _profitAt(double sell, double modal, double extra, AkuCategory c) =>
    sell - _feesOf(sell, c).total - extra - modal;

/// Harga jual agar laba = [marginPct]% dari harga jual (0 = impas).
double? _priceFor(
  double modal,
  double extra,
  AkuCategory c,
  double marginPct,
) {
  final d = 1 - c.total / 100 - marginPct / 100;
  if (d <= 0) return null;
  var p = ((modal + extra) / d).ceilToDouble();
  // koreksi akibat pembulatan potongan per rupiah
  for (var i = 0; i < 10; i++) {
    final need = p * marginPct / 100;
    if (_profitAt(p, modal, extra, c) + 0.5 >= need) break;
    p += 1;
  }
  return p;
}

// ============================================================================
// PEMBACA XLSX (tab pertama → baris × kolom, teks)
// ============================================================================
String _n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

String _numStr(double d) {
  final r = double.parse(d.toStringAsFixed(8));
  if (r == r.roundToDouble() && r.abs() < 1e15) return r.toInt().toString();
  return r.toStringAsFixed(8).replaceFirst(RegExp(r'0+$'), '');
}

int _colIndex(String letters) {
  var n = 0;
  for (final u in letters.codeUnits) {
    n = n * 26 + (u - 64);
  }
  return n - 1;
}

Iterable<XmlElement> _byLocal(XmlNode n, String l) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == l);

List<List<String>> _readFirstSheet(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final files = {
    for (final f in zip.files)
      if (f.isFile) f.name: f,
  };
  XmlDocument xml(String p) =>
      XmlDocument.parse(utf8.decode(files[p]!.content as List<int>));

  // string bersama
  final shared = <String>[];
  if (files.containsKey('xl/sharedStrings.xml')) {
    for (final si in _byLocal(xml('xl/sharedStrings.xml'), 'si')) {
      shared.add(
        _byLocal(si, 't')
            .where(
              (t) =>
                  !(t.parent is XmlElement &&
                      (t.parent as XmlElement).name.local == 'rPh'),
            )
            .map((e) => e.innerText)
            .join(),
      );
    }
  }

  // gaya: indeks xf mana yang berformat persen
  final pctXf = <bool>[];
  if (files.containsKey('xl/styles.xml')) {
    final st = xml('xl/styles.xml');
    final custom = <int, String>{};
    for (final nf in _byLocal(st, 'numFmt')) {
      final id = int.tryParse(nf.getAttribute('numFmtId') ?? '');
      if (id != null) custom[id] = nf.getAttribute('formatCode') ?? '';
    }
    final xfs = _byLocal(st, 'cellXfs').firstOrNull;
    if (xfs != null) {
      for (final xf in xfs.children.whereType<XmlElement>()) {
        final id = int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0;
        pctXf.add(id == 9 || id == 10 || (custom[id] ?? '').contains('%'));
      }
    }
  }

  final sheets =
      files.keys
          .where((k) => k.startsWith('xl/worksheets/sheet') && k.endsWith('.xml'))
          .toList()
        ..sort();
  if (sheets.isEmpty) throw const FormatException('File xlsx Akulaku kosong.');
  final part = files.containsKey('xl/worksheets/sheet1.xml')
      ? 'xl/worksheets/sheet1.xml'
      : sheets.first;

  final ref = RegExp(r'^([A-Z]+)(\d+)$');
  final grid = <int, Map<int, String>>{};
  var maxRow = 0, maxCol = 0;
  for (final c in _byLocal(xml(part), 'c')) {
    final m = ref.firstMatch(c.getAttribute('r') ?? '');
    if (m == null) continue;
    final t = c.getAttribute('t');
    String? v;
    if (t == 's') {
      final i = int.tryParse(c.getElement('v')?.innerText ?? '');
      v = (i == null || i >= shared.length) ? null : shared[i];
    } else if (t == 'inlineStr') {
      v = _byLocal(c, 't').map((e) => e.innerText).join();
    } else if (t == 'str') {
      v = c.getElement('v')?.innerText;
    } else if (t == 'b' || t == 'e') {
      continue;
    } else {
      final raw = c.getElement('v')?.innerText;
      final d = raw == null ? null : double.tryParse(raw);
      if (d != null) {
        final si = int.tryParse(c.getAttribute('s') ?? '');
        final isPct = si != null && si < pctXf.length && pctXf[si];
        v = isPct ? '${_numStr(d * 100)}%' : _numStr(d);
      } else {
        v = raw;
      }
    }
    if (v == null || v.trim().isEmpty) continue;
    final r = int.parse(m[2]!), col = _colIndex(m[1]!);
    (grid[r] ??= {})[col] = v.trim();
    maxRow = max(maxRow, r);
    maxCol = max(maxCol, col);
  }
  return [
    for (var r = 1; r <= maxRow; r++)
      [for (var c = 0; c <= maxCol; c++) grid[r]?[c] ?? ''],
  ];
}

double? _pctOf(String s) {
  final t = s.trim().replaceAll(',', '.');
  if (t.isEmpty) return null;
  if (t.endsWith('%')) return double.tryParse(t.substring(0, t.length - 1));
  final d = double.tryParse(t);
  if (d == null) return null;
  return d <= 1 ? d * 100 : d;
}

List<AkuCategory> _parseCats(List<List<String>> rows) {
  if (rows.isEmpty) throw const FormatException('Data Akulaku kosong.');
  int col(String n) => rows.first.indexWhere((h) => _n(h) == n);
  final iG = col('kategori');
  final iN = col('kategoriproduk');
  final iK = col('komisi');
  final iF = col('fee');
  if (iN < 0 || iK < 0 || iF < 0) {
    throw const FormatException(
      'Header tidak ditemukan. Butuh kolom "Kategori produk", "Komisi", dan "Fee".',
    );
  }
  String at(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i] : '';
  final out = <AkuCategory>[];
  for (final r in rows.skip(1)) {
    final name = at(r, iN);
    final k = _pctOf(at(r, iK));
    final f = _pctOf(at(r, iF));
    if (name.isEmpty || k == null || f == null) continue;
    out.add(
      AkuCategory(name: name, group: at(r, iG).toUpperCase(), komisi: k, fee: f),
    );
  }
  if (out.isEmpty) throw const FormatException('Tidak ada kategori terbaca.');
  return out;
}

// ============================================================================
// LAYAR KALKULATOR
// ============================================================================
class AkulakuCalculatorScreen extends StatefulWidget {
  const AkulakuCalculatorScreen({super.key, this.embed});

  /// Mode tertanam untuk layar Bandingkan (null = kalkulator biasa).
  final CmpEmbed? embed;

  @override
  State<AkulakuCalculatorScreen> createState() =>
      _AkulakuCalculatorScreenState();
}

class _Tier {
  const _Tier(this.name, this.margin, this.color);
  final String name;
  final double margin; // % laba dari harga jual (0 = impas)
  final Color color;
}

const _kTiers = [
  _Tier('Impas', 0, Color(0xFFE5484D)),
  _Tier('Tipis', 8, Color(0xFFFF9500)),
  _Tier('Sedang', 15, Color(0xFF3B82F6)),
  _Tier('Tinggi', 25, Color(0xFF22A55B)),
];

class _AkulakuCalculatorScreenState extends State<AkulakuCalculatorScreen> {
  static List<AkuCategory>? _cache; // dibaca sekali per sesi aplikasi

  List<AkuCategory> _cats = const [];
  bool _ready = false;
  String? _error;

  bool get _emb => widget.embed != null;
  final TitleBackSlot _titleBack = TitleBackSlot();

  // Desktop: menu "Alat" pindah ke title bar (sejajar ikon Pengaturan) dan
  // header halaman dihilangkan supaya isi halaman naik.
  Widget? _titleAlat;
  bool _alatSched = false;

  void _ensureTitleAlat() {
    if (!titleBackDesktop) return;
    if (_titleAlat != null && identical(titleBarExtra.value, _titleAlat)) {
      return;
    }
    if (_alatSched) return;
    _alatSched = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _alatSched = false;
      if (!mounted) return;
      _titleAlat ??= AlatMenuButton(key: UniqueKey(), onDark: true);
      titleBarExtra.value = _titleAlat;
    });
  }

  // Mode Bandingkan: modal, harga jual dan biaya lain dimiliki layar Bandingkan
  // dan dipakai bersama semua brand.
  late final TextEditingController _modal =
      widget.embed?.modal ?? RpController();
  late final TextEditingController _sell =
      widget.embed?.sell ?? RpController();
  late final TextEditingController _extra =
      widget.embed?.extra ?? RpController();
  final _q = TextEditingController();
  final _produkNama = TextEditingController(); // nama produk untuk fitur Simpan

  AkuCategory? _cat;
  final CoretState _coret = CoretState(); // harga coret (markup diskon)
  bool _pickOpen = true; // daftar kategori terbuka
  bool _sellAuto = true; // harga jual mengikuti tingkat saran
  String _tier = 'Tinggi';

  static int _num(String s) =>
      int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

  @override
  void initState() {
    super.initState();
    final emb = widget.embed;
    if (emb != null) {
      emb.hitungFn = _embedHasil;
      emb.harga.addListener(_onHargaEmbed);
    }
    _load();
  }

  @override
  void dispose() {
    _coret.dispose();
    _titleBack.release();
    final alat = _titleAlat;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (alat != null && identical(titleBarExtra.value, alat)) {
        titleBarExtra.value = null;
      }
    });
    final emb = widget.embed;
    if (emb != null) {
      emb.harga.removeListener(_onHargaEmbed);
      if (emb.hitungFn == _embedHasil) {
        emb.hitungFn = null;
        emb.bagian = null; // widget bagian terikat State yang dilepas
        emb.siap = false;
      }
    } else {
      _modal.dispose();
      _sell.dispose();
      _extra.dispose();
    }
    _q.dispose();
    _produkNama.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      var c = _cache;
      if (c == null) {
        final data = await rootBundle.load(_kAsset);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        c = _parseCats(_readFirstSheet(bytes));
        _cache = c;
      }
      AkuCategory? pulih;
      final emb = widget.embed;
      if (emb != null) {
        final m = await CmpStore.bacaBrand(emb.id);
        final k = m['cat'];
        if (k is String) {
          for (final x in c!) {
            if (x.key == k) {
              pulih = x;
              break;
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _cats = c!;
        _ready = true;
        _error = null;
        if (pulih != null) {
          _cat = pulih;
          _pickOpen = false;
        }
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(
          () => _error =
              'Gagal membaca data Akulaku (${e.runtimeType}). Pastikan $_kAsset '
              'ada di folder assets dan terdaftar di pubspec.yaml.',
        );
      }
    }
  }

  // ---------- mode tertanam (layar Bandingkan) ----------
  bool _embPinged = false;

  /// Beritahu layar Bandingkan bahwa pengaturan / hasil brand ini berubah.
  void _embPing() {
    final emb = widget.embed;
    if (emb == null || _embPinged) return;
    _embPinged = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _embPinged = false;
      if (!mounted) return;
      emb.siap = _ready;
      emb.error = _error;
      emb.ubah();
    });
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _embPing();
  }

  void _onHargaEmbed() {
    if (mounted) setState(() {});
  }

  void _embSimpan() {
    final emb = widget.embed;
    if (emb == null) return;
    // ignore: unawaited_futures
    CmpStore.tulisBrand(emb.id, {'cat': _cat?.key});
  }

  /// Laba Akulaku pada harga bersama, memakai kategori yang dipilih di layar ini.
  BrandHasil? _embedHasil(double sell, double modal, double extra) {
    final c = _cat;
    if (c == null || !_ready) return null;
    final f = _feesOf(sell, c);
    final profit = _profitAt(sell, modal, extra, c);
    return BrandHasil(
      kategori: '${c.name}  ·  grup ${c.group}',
      profit: profit,
      potongan: sell - modal - extra - profit,
      rincian: [
        (label: 'Komisi ${_fmtPct(c.komisi)}', amount: f.komisi),
        (label: 'Fee ${_fmtPct(c.fee)}', amount: f.fee),
      ],
    );
  }

  /// Harga jual otomatis mengikuti tingkat saran yang aktif.
  void _recalc() {
    if (!_sellAuto || _emb) return;
    final cat = _cat;
    final modal = _num(_modal.text).toDouble();
    if (cat == null || modal <= 0) return;
    final t = _kTiers.firstWhere((x) => x.name == _tier);
    final p = _priceFor(modal, _num(_extra.text).toDouble(), cat, t.margin);
    if (p != null) _sell.text = p.toStringAsFixed(0);
  }

  void _pick(AkuCategory c) {
    setState(() {
      _cat = c;
      _pickOpen = false;
      _q.clear();
      _recalc();
    });
    _embSimpan();
  }

  // ---------- widget kecil ----------
  /// Label kategori terpilih untuk saran harga coret.
  String? _labelCoret() {
    return _cat?.name;
  }

  Widget _sec(String n, String t) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          child: Text(
            n,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            t.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 0.5,
              fontWeight: FontWeight.w800,
              color: cText,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _hint(String t) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(t, style: TextStyle(fontSize: 11.5, color: cMute)),
  );

  Widget _card(Widget c) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: cSurface,
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [
        BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 2)),
      ],
    ),
    child: c,
  );

  Widget _field(
    String label,
    TextEditingController c, {
    String? prefix,
    VoidCallback? onEdit,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: cSub),
      ),
      const SizedBox(height: 4),
      SizedBox(
        height: 38,
        child: TextField(
          controller: c,
          onChanged: (_) => setState(() => onEdit?.call()),
          keyboardType: TextInputType.number,
          inputFormatters: _emb
              ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9]'))]
              : const [RpFormatter()],
          style: TextStyle(fontSize: 14, color: cText),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: cSurface2,
            prefixText: prefix,
            hintStyle: TextStyle(fontSize: 14, color: cMute),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: accent, width: 1.5),
            ),
          ),
        ),
      ),
    ],
  );

  // ---------- saran harga jual ----------
  Widget _suggestions(double modal, double extra, AkuCategory cat, double sell) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'SARAN HARGA JUAL',
                style: TextStyle(
                  fontSize: 11.5,
                  letterSpacing: 0.5,
                  fontWeight: FontWeight.w700,
                  color: cSub,
                ),
              ),
            ),
            if (_sellAuto)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'Auto',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final t in _kTiers)
              _tierChip(t, _priceFor(modal, extra, cat, t.margin)),
          ],
        ),
      ],
    );
  }

  Widget _tierChip(_Tier t, double? price) {
    final active = _sellAuto && _tier == t.name;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: price == null
          ? null
          : () => setState(() {
              if (active) {
                _sellAuto = false; // ketuk lagi tingkat aktif → Auto mati
              } else {
                _tier = t.name;
                _sellAuto = true;
                _recalc();
              }
            }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: active ? t.color.withValues(alpha: 0.14) : cSurface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? t.color : Colors.transparent,
            width: 1.4,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: t.color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  t.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              price == null ? '–' : _rp(price),
              style: TextStyle(fontSize: 12, color: cSub),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- kategori ----------
  Widget _catSearch() => SizedBox(
    height: 38,
    child: TextField(
      controller: _q,
      onChanged: (_) => setState(() {
        // Mengetik saat kategori sudah terpilih = buka daftar untuk ganti.
        if (_q.text.trim().isNotEmpty) _pickOpen = true;
      }),
      style: TextStyle(fontSize: 14, color: cText),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: cSurface2,
        hintText: 'Cari kategori produk…',
        hintStyle: TextStyle(fontSize: 14, color: cMute),
        prefixIcon: Icon(Icons.search, size: 18, color: cMute),
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
      ),
    ),
  );

  Widget _catBlock({bool cari = true, bool daftar = true}) {
    if (!daftar) return _catSearch();
    final cat = _cat;
    if (cat != null && !_pickOpen) {
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: _kAkuRed.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kAkuRed.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cat.name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: cText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Komisi ${_fmtPct(cat.komisi)} + Fee ${_fmtPct(cat.fee)} '
                    '= ${_fmtPct(cat.total)}',
                    style: TextStyle(fontSize: 12, color: cSub),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _pickOpen = true),
              child: const Text('Ganti'),
            ),
          ],
        ),
      );
    }

    final q = _q.text.trim().toLowerCase();
    final list = q.isEmpty
        ? _cats
        : _cats
              .where((c) => c.lname.contains(q) || c.group.toLowerCase() == q)
              .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (cari) ...[_catSearch(), const SizedBox(height: 8)],
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Kategori tidak ditemukan.',
              style: TextStyle(fontSize: 12.5, color: cMute),
            ),
          )
        else
          for (final c in list) _catRow(c),
      ],
    );
  }

  Widget _catRow(AkuCategory c) {
    final sel = _cat?.key == c.key;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _pick(c),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _kAkuRed.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                c.group.isEmpty ? '–' : c.group,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _kAkuRed,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                c.name,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                  color: cText,
                ),
              ),
            ),
            Text(
              _fmtPct(c.total),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: cSub,
              ),
            ),
            if (sel) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, size: 16, color: _kAkuRed),
            ],
          ],
        ),
      ),
    );
  }

  // ---------- hasil ----------
  Widget _line(
    String label,
    String value, {
    String? tag,
    Color? color,
    bool bold = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    color: cText,
                  ),
                ),
              ),
              if (tag != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: _kPlatformOrange.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    tag,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _kPlatformOrange,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color ?? cText,
          ),
        ),
      ],
    ),
  );

  Widget _breakdown({
    required double sell,
    required double modal,
    required double extra,
    required AkuCategory cat,
    required _Fees fees,
    required double profit,
    required Color profitColor,
  }) {
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'RINCIAN PENGHASILAN',
            style: TextStyle(
              fontSize: 11.5,
              letterSpacing: 0.5,
              fontWeight: FontWeight.w700,
              color: cSub,
            ),
          ),
          const SizedBox(height: 6),
          _line('Harga jual', _rp(sell)),
          _line(
            'Komisi',
            '-${_rp(fees.komisi)}',
            tag: _fmtPct(cat.komisi),
            color: _kPlatformOrange,
          ),
          _line(
            'Fee',
            '-${_rp(fees.fee)}',
            tag: _fmtPct(cat.fee),
            color: _kPlatformOrange,
          ),
          if (extra > 0) _line('Biaya lain', '-${_rp(extra)}'),
          _line('Modal / HPP', '-${_rp(modal)}'),
          Divider(height: 18, color: cLine),
          _line('Laba bersih', _rp(profit), color: profitColor, bold: true),
        ],
      ),
    );
  }

  // ---------- Simpan ke daftar produk (Produk Saya) ----------
  void _notice(String title, String msg) {
    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(msg),
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _simpanProduk() async {
    final nama = _produkNama.text.trim();
    final modal = _num(_modal.text).toDouble();
    final sell = _num(_sell.text).toDouble();
    final cat = _cat;
    if (nama.isEmpty) {
      _notice('Nama produk kosong', 'Isi nama produk dulu sebelum menyimpan.');
      return;
    }
    if (cat == null) {
      _notice(
        'Kategori belum dipilih',
        'Pilih kategori produk dulu sebelum menyimpan.',
      );
      return;
    }
    if (modal <= 0) {
      _notice('Modal belum diisi', 'Isi harga modal / HPP dulu.');
      return;
    }
    if (sell <= 0) {
      _notice('Harga jual belum diisi', 'Isi harga jual dulu.');
      return;
    }

    final extra = _num(_extra.text).toDouble();
    final fees = _feesOf(sell, cat);
    final profit = sell - fees.total - extra - modal;

    // Biaya admin Akulaku = Komisi kategori + Fee (keduanya masuk kolom admin).
    final biaya = <FeeItem>[
      FeeItem(
        label: 'Komisi',
        group: 'Biaya Platform Akulaku',
        amount: fees.komisi,
        tag: _fmtPct(cat.komisi),
        admin: true,
      ),
      FeeItem(
        label: 'Fee',
        group: 'Biaya Platform Akulaku',
        amount: fees.fee,
        tag: _fmtPct(cat.fee),
        admin: true,
      ),
      if (extra > 0)
        FeeItem(label: 'Biaya lain per pcs', group: 'Biaya Lain', amount: extra),
    ];

    // Harga coret (sama dengan kartu Harga coret di layar).
    final saran = saranCoretKategori(_labelCoret());
    final efektif = _coret.manual ? _coret.diskon : (saran?.pct ?? 0);
    final cr = hitungCoret(_coret, sell, efektif);

    final entry = ProductEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      nama: nama,
      marketplace: 'Akulaku',
      kategori: cat.group.isEmpty ? cat.name : '${cat.group}/${cat.name}',
      kodeKategori: '',
      tipeToko: 'Toko lokal',
      modal: modal,
      adminPct: cat.total,
      adminRp: fees.total,
      biaya: biaya,
      totalBiayaPlatform: fees.total,
      hargaJual: sell,
      hargaCoret: cr.coret,
      diskonPct: cr.diskon,
      laba: profit,
      margin: sell > 0 ? profit * 100 / sell : 0,
      tanggal: DateTime.now(),
    );

    final updated = await ProductLogStore.of('Akulaku').simpan(entry);
    if (!mounted) return;
    _produkNama.clear();
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            updated
                ? 'Produk "$nama" diperbarui di daftar'
                : 'Produk "$nama" tersimpan',
          ),
          action: SnackBarAction(
            label: 'Lihat',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProductLogPage(marketplace: 'Akulaku')),
            ),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    if (_emb) _sellAuto = false; // harga jual bersama: tidak ada mode Auto
    final modal = _num(_modal.text) > 0 ? _num(_modal.text).toDouble() : null;
    final sell = _num(_sell.text).toDouble();
    final extra = _num(_extra.text).toDouble();
    final cat = _cat;
    final fees = cat == null ? null : _feesOf(sell, cat);
    final profit = (modal == null || fees == null)
        ? null
        : sell - fees.total - extra - modal;
    final profitV = profit ?? 0.0;
    final margin = (profit != null && sell > 0) ? profit * 100 / sell : 0.0;
    final good = isDark ? Colors.green.shade300 : Colors.green.shade700;
    final bad = isDark ? Colors.red.shade300 : Colors.red.shade600;
    final profitColor = sell > 0 ? (profitV >= 0 ? good : bad) : cMute;

    // Mode Bandingkan: hanya bagian per-brand (modal, harga jual dan biaya lain
    // ada di panel Harga milik layar Bandingkan).
    // Mode Bandingkan: layar ini tidak menggambar apa pun sendiri. Bagiannya
    // (kategori, saran harga jual) dipasang oleh layar Bandingkan.
    if (_emb) {
      widget.embed!.bagian = (_error != null || !_ready)
          ? null
          : CmpBagian(
              cari: _catBlock(daftar: false),
              status: _hint(
                'Biaya admin Akulaku = Komisi kategori + Fee. Toko lokal.',
              ),
              daftar: _catBlock(cari: false),
              saran: (modal != null && cat != null)
                  ? _suggestions(modal, extra, cat, sell)
                  : _hint(
                      modal == null
                          ? 'Isi modal dan pilih kategori untuk melihat saran harga jual.'
                          : 'Pilih kategori untuk melihat saran harga jual.',
                    ),
            );
      return const SizedBox.shrink();
    }

    // ----- kolom input -----
    final inputs = _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProductSaveCard(
            marketplace: 'Akulaku',
            nama: _produkNama,
            warna: _kAkuRed,
            onSimpan: _simpanProduk,
          ),
          const SizedBox(height: 14),
          _sec('1', 'Harga'),
          _field(
            'Harga modal / HPP per pcs',
            _modal,
            prefix: 'Rp ',
            onEdit: _recalc,
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  'Harga jual',
                  _sell,
                  prefix: 'Rp ',
                  onEdit: () => _sellAuto = false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _field(
                  'Biaya lain per pcs',
                  _extra,
                  prefix: 'Rp ',
                  onEdit: _recalc,
                ),
              ),
            ],
          ),
          if (modal != null && cat != null) ...[
            const SizedBox(height: 14),
            _suggestions(modal, extra, cat, sell),
          ] else
            _hint(
              modal == null
                  ? 'Isi modal dan pilih kategori untuk melihat saran harga jual.'
                  : 'Pilih kategori untuk melihat saran harga jual.',
            ),
          const SizedBox(height: 20),
          _sec('2', 'Kategori produk'),
          _catBlock(),
          _hint('Biaya admin Akulaku = Komisi kategori + Fee. Toko lokal.'),
          const SizedBox(height: 18),
          _sec('3', 'Harga coret (markup diskon)'),
          HargaCoretCard(
            state: _coret,
            brand: 'Akulaku',
            warna: _kAkuRed, // warna brand
            sell: sell,
            kategori: _labelCoret(),
            onChanged: () => setState(() {}),
          ),
        ],
      ),
    );

    // ----- kolom hasil -----
    final Widget result;
    if (cat == null) {
      result = Padding(
        padding: const EdgeInsets.all(4),
        child: Text(
          'Pilih kategori produk dulu untuk melihat laba.',
          style: TextStyle(fontSize: 12.5, color: cMute),
        ),
      );
    } else if (modal == null) {
      result = Padding(
        padding: const EdgeInsets.all(4),
        child: Text(
          'Isi harga modal (HPP) untuk melihat laba dan saran harga.',
          style: TextStyle(fontSize: 12.5, color: cSub),
        ),
      );
    } else {
      result = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _card(
            LayoutBuilder(
              builder: (_, bc) {
                final left = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'LABA PER PCS',
                      style: TextStyle(
                        fontSize: 11.5,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w700,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sell > 0 ? _rp(profitV) : '–',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: profitColor,
                      ),
                    ),
                    if (sell > 0)
                      Text(
                        'Margin ${_fmtPct(margin)} dari harga jual',
                        style: TextStyle(fontSize: 12.5, color: cSub),
                      ),
                  ],
                );
                if (sell <= 0 || fees == null) return left;
                final detail = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'BIAYA PLATFORM / PCS',
                      style: TextStyle(
                        fontSize: 11.5,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w700,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _rp(fees.total),
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: _kPlatformOrange,
                      ),
                    ),
                    Text(
                      '${_fmtPct(sell > 0 ? fees.total / sell * 100 : 0)} dari harga jual',
                      style: TextStyle(fontSize: 12.5, color: cSub),
                    ),
                  ],
                );
                if (bc.maxWidth >= 380) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: left),
                      const SizedBox(width: 14),
                      SizedBox(width: 190, child: detail),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [left, const SizedBox(height: 12), detail],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (sell > 0 && fees != null) ...[
            _breakdown(
              sell: sell,
              modal: modal,
              extra: extra,
              cat: cat,
              fees: fees,
              profit: profitV,
              profitColor: profitColor,
            ),
            const SizedBox(height: 16),
            AdsRoasPanel(
              modal: modal + extra,
              price: sell,
              totalPlatformFee: fees.total,
              brandColor: _kAkuRed,
              landscape: false,
              persistKey: 'akulaku_ads_roas',
              followPrice: true,
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Isi harga jual untuk melihat rincian dan laba.',
                style: TextStyle(fontSize: 12.5, color: cMute),
              ),
            ),
        ],
      );
    }

    _titleBack.ensure(this);
    _ensureTitleAlat();
    final header = Container(
      color: cSurface,
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      child: Row(
        children: [
          // Desktop: panah kembali ada di title bar (kiri), bukan di sini.
          if (!titleBackDesktop)
            IconButton(
              tooltip: 'Kembali',
              icon: Icon(Icons.arrow_back, color: cSub),
              onPressed: () => Navigator.pop(context),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.asset('assets/images/logo.png', width: 36, height: 36),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kalkulator Akulaku',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: cText,
                  ),
                ),
                Text(
                  'Hitung laba bersih per pcs',
                  style: TextStyle(fontSize: 12.5, color: cSub),
                ),
              ],
            ),
          ),
          const AlatMenuButton(),
        ],
      ),
    );

    Widget scroll(Widget child, {Color? bg}) => Container(
      color: bg ?? cBg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    );

    final Widget body;
    if (_error != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: cSub),
          ),
        ),
      );
    } else if (!_ready) {
      body = const Center(child: CircularProgressIndicator());
    } else if (MediaQuery.sizeOf(context).width >= 860) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 10, child: scroll(inputs)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(flex: 11, child: scroll(result, bg: cSurface2)),
        ],
      );
    } else {
      body = scroll(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            inputs,
            const SizedBox(height: 16),
            Divider(height: 1, color: cLine),
            const SizedBox(height: 16),
            result,
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: cBg,
      body: SafeArea(
        child: Column(
          children: [
            if (!titleBackDesktop) ...[
              header,
              Divider(height: 1, color: cLine),
            ],
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// PERBANDINGAN: Akulaku di layar "Bandingkan" (perbandingan.dart).
// UI-nya adalah layar kalkulator ini sendiri dalam mode tertanam (embed).
// Pilihan kategori disimpan sendiri oleh Bandingkan (bandingkan_akulaku.json).
// ============================================================================
class AkulakuCompare extends BrandCompare {
  @override
  String get id => 'akulaku';
  @override
  String get nama => 'Akulaku';
  @override
  Color get warna => const Color(0xFFE5242B);

  @override
  Widget editor(BuildContext context) =>
      AkulakuCalculatorScreen(key: ValueKey('cmp-$id'), embed: embed);
}

// ============================================================================
// HITUNG MASSAL: Akulaku di layar "Hitung Massal" (hitung_massal.dart).
// Memakai _feesOf / _profitAt yang SAMA dengan kalkulator satuan. Akulaku
// tidak punya status toko maupun program: cukup kategori.
// ============================================================================
class AkulakuBulk extends BulkEngine {
  List<AkuCategory> _cats = const [];
  List<BulkCat> _kat = const [];
  String? _err;
  Future<void>? _init;

  @override
  String get id => 'akulaku';
  @override
  String get nama => 'Akulaku';

  static String _label(AkuCategory c) =>
      c.group.isEmpty ? c.name : '${c.group} › ${c.name}';

  @override
  Future<void> ensureLoaded() async {
    await (_init ??= _muat());
    if (_cats.isEmpty && _err != null) _init = null; // izinkan coba lagi
  }

  Future<void> _muat() async {
    try {
      final data = await rootBundle.load(_kAsset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      _cats = _parseCats(_readFirstSheet(bytes));
      _kat = [
        for (final c in _cats) BulkCat(label: _label(c), nama: c.name),
      ];
      _err = null;
    } on FormatException catch (e) {
      _err = e.message;
    } catch (e) {
      _err = 'Gagal membaca data Akulaku (${e.runtimeType}).';
    }
  }

  @override
  bool get ready => _cats.isNotEmpty;
  @override
  String? get error => _err;

  @override
  List<BulkCat> get kategori => _kat;

  @override
  List<String> get statusKode => const [];


  @override
  List<BulkWajib> get wajib => const [
    BulkWajib('Komisi kategori', 'Persen dari harga menurut kategori produk.'),
    BulkWajib('Fee', 'Tarif sama untuk semua kategori, sesuai data tarif Akulaku.'),
  ];

  @override
  List<BulkProgram> get program => const [];

  @override
  bool get punyaAff => false;
  @override
  bool get punyaBiaya => false;

  @override
  BulkCalc hitung(BulkInput i) {
    if (i.program.isNotEmpty) {
      throw BulkError('Akulaku tidak punya program opsional; kosongkan opsi_program.');
    }
    final c = _cats[cariKategori(i.kategori, id: i.idKategori)];
    final warn = <String>[
      if (i.aff != null && i.aff! > 0)
        'Akulaku tidak punya komisi affiliasi; kolom afiliasi_persen diabaikan.',
    ];
    final f = _feesOf(i.sell, c);
    final profit = _profitAt(i.sell, i.modal, i.extra, c);
    return BulkCalc(
      kategori: _label(c),
      sell: i.sell,
      modal: i.modal,
      extra: i.extra,
      laba: profit,
      rincian: [
        (label: 'Komisi ${_fmtPct(c.komisi)}', amount: f.komisi, grup: 'Biaya wajib', note: 'Komisi kategori dari harga produk'),
        (label: 'Fee ${_fmtPct(c.fee)}', amount: f.fee, grup: 'Biaya wajib', note: 'Fee dari harga produk'),
      ],
      peringatan: warn,
    );
  }
}
