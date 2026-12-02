// tiktokshop_calculator.dart — Kalkulator TikTok Shop untuk Sellulator: laba bersih per pcs
// dari data biaya admin per kategori. Dibuka dari menu TikTok Shop di dashboard.
//
// Tampilan & cara kerja SAMA dengan kalkulator Shopee / Lazada. Yang berbeda hanya data biaya.
//
// Alur biaya (sesuai urutan di UI):
//   1. Status toko (Reguler / Mall) + kategori produk                → WAJIB, selalu aktif
//        · komisi platform  (kolom G Reguler / kolom H Mall)
//        · biaya komisi dinamis (kolom E, maksimal kolom F)
//        · biaya layanan Mall (khusus Mall) + biaya proses pesanan
//   2. Diskon komisi GMV Max (5 mode, kolom I–M, pilih salah satu)   → mengurangi komisi G / H
//   3. Program opsional: Growth Xtra (GXP) / GXP Super (pilih salah satu), Program SAP,
//      Live Special, pre-order, biaya pengembalian
//   4. Ongkir ditanggung seller (Standard / Economy / Cargo / Instan) → asal pengiriman × berat
//   5. Pajak (PPh 22)
//
// Sumber data: file STATIS yang tertanam di aplikasi (tanpa internet / Google):
//   assets/kalkulator/admin_tiktok.xlsx — 10 sheet
//     biaya admin          A–D kategori, E komisi dinamis, F maksimalnya, G Reguler, H Mall,
//                          I–M diskon 5 mode GMV Max (nilai negatif, ditambahkan ke G / H)
//     biaya progam         A proses pesanan (Rp), C layanan Mall (%), D maksimalnya,
//                          F pre-order (%), H biaya pengembalian (Rp)
//     standard / economy / cargo / instant & same day   tarif ongkir: asal × berat
//     Program Growth Xtra (GXP)       A kategori, B biaya (%)
//     Growth Xtra Program Super       A kategori, B biaya (%), C maksimal (Rp)
//     program live specials           A biaya (%), B maksimal (Rp)
//     SAP                             A–B kategori, C–D batas bawah / atas komisi afiliasi,
//                                     E–G biaya layanan (Basic / Tier 1 / Tier 2)
//     pajak (opsional)                PPh 22 — bila sheet ini tidak ada dipakai 0,5%
// Untuk memperbarui tarif: ganti file xlsx tersebut, naikkan versi di pubspec.yaml,
// lalu build ulang. Lihat TtFeeDb._parse.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random, max, min;
import 'dart:ui' show FontFeature, ImageFilter;

import 'package:archive/archive.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoAlertDialog,
        CupertinoDialogAction,
        CupertinoIcons,
        CupertinoSlider,
        showCupertinoDialog;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, rootBundle;
import 'rp_input.dart';
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../app/nav.dart' show appNavKey, titleBarExtra;
import '../widgets/title_back_button.dart'
    show TitleBackSlot, titleBackDesktop;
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
import 'compare_brand.dart';
import 'coret_saran.dart' show saranCoretKategori;
import 'harga_coret.dart';
import 'info_biaya.dart';
import 'massal_engine.dart';
import 'product_log.dart';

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

/// Pembulatan kebijakan marketplace: tiap potongan dibulatkan ke rupiah penuh,
/// setengah dibulatkan ke atas (2933,5 -> 2934).
double _rnd(double v) => double.parse(v.toStringAsFixed(6)).roundToDouble();

String _fmtPct(double v) {
  var s = v.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '${s.replaceAll('.', ',')}%';
}

// ============================================================================
// MODEL DATA BIAYA
// ============================================================================
/// Satu tarif: persen dari harga jual, batas maksimal per item (opsional),
/// dan/atau biaya tetap.
class TtFeeRate {
  const TtFeeRate(this.pct, {this.cap, this.flat = 0});
  final double pct; // persen, mis. 5.25
  final double? cap; // maksimal Rp per item (null = tanpa batas)
  final double flat; // biaya tetap Rp

  double of(double base) {
    final v = base * pct / 100;
    return _rnd(flat + (cap == null ? v : min(v, cap!)));
  }

  /// Apakah batas maksimal per item sudah tercapai pada harga [base].
  bool isCapped(double base) => cap != null && base * pct / 100 > cap!;

  String get label {
    if (pct == 0 && flat > 0) return '${_rp(flat)} / pesanan';
    return cap == null ? _fmtPct(pct) : '${_fmtPct(pct)} (maks ${_rp(cap!)})';
  }
}

String _tagOf(TtFeeRate r) =>
    (r.pct == 0 && r.flat > 0) ? _rp(r.flat) : _fmtPct(r.pct);

String _noteOf(TtFeeRate r, double sell) {
  if (r.pct == 0 && r.flat > 0) return 'Biaya tetap ${_rp(r.flat)}';
  final base = '${_fmtPct(r.pct)} dari harga produk';
  if (r.cap == null) return base;
  return r.isCapped(sell)
      ? '$base · batas maks ${_rp(r.cap!)} tercapai'
      : '$base · maks ${_rp(r.cap!)}';
}

/// Program SAP per kategori: batas komisi afiliasi (bawah–atas, % dari harga) dan
/// 3 tingkat biaya layanan SAP (Basic / Tier 1 / Tier 2, % dari harga).
class TtSap {
  const TtSap(this.low, this.high, this.tiers);
  final double low, high;
  final List<double> tiers; // [basic, tier 1, tier 2]
}

class TtFeeCategory {
  TtFeeCategory({
    required this.klaster,
    required this.lvl1,
    required this.lvl2,
    required this.lvl3,
    required this.reg,
    required this.mall,
    required this.gmv,
    this.dyn,
    this.gxp,
    this.gxpSuper,
    this.sap,
  }) : path = _dedupe([klaster, lvl1, lvl2, lvl3]);

  static List<String> _dedupe(List<String> l) {
    final out = <String>[];
    for (final v in l) {
      if (v.isNotEmpty && (out.isEmpty || out.last != v)) out.add(v);
    }
    return out;
  }

  final String klaster, lvl1, lvl2, lvl3; // lvl3 boleh kosong
  final List<String> path; // jalur tampil: Klaster › Level 1 › Level 2 › Level 3
  late final String lname = path.last.toLowerCase();
  late final String lpath = path.join(' ').toLowerCase();

  /// Kunci untuk mengingat kategori yang dipilih per produk.
  late final String key = [klaster, lvl1, lvl2, lvl3].map(_n).join('|');

  final double reg; // % komisi platform Reguler (kolom G)
  final double mall; // % komisi platform Mall (kolom H)
  final List<double> gmv; // diskon 5 mode GMV Max (kolom I–M, nilai negatif)
  final TtFeeRate? dyn; // biaya komisi dinamis: persen (kolom E) + maksimal (kolom F)
  final double? gxp; // % Growth Xtra Program (null = kategori tidak ikut)
  final TtFeeRate? gxpSuper; // Growth Xtra Super: persen + maksimal
  final TtSap? sap; // Program SAP (null = kategori tidak ada di sheet SAP)

  String get name => path.last;
  String get top => lvl1;

  /// "Level 1 › Level 2" (tanpa klaster dan tanpa nama kategori itu sendiri).
  String get group =>
      path.length > 2 ? path.sublist(1, path.length - 1).join(' › ') : '';
  String get lgroup => group.toLowerCase();

  /// Komisi dasar sesuai status toko: Reguler (G) atau Mall (H).
  double baseFor(bool isMall) => isMall ? mall : reg;

  /// Komisi setelah diskon GMV Max mode [m] (-1 = tanpa diskon); tidak kurang dari 0.
  double commissionFor(bool isMall, int m) {
    final d = (m >= 0 && m < gmv.length) ? gmv[m] : 0.0;
    return max(0.0, baseFor(isMall) + d);
  }
}

enum TtOpt {
  gxp('Growth Xtra (GXP)'),
  gxpSuper('Growth Xtra Super'),
  sap('Program SAP'),
  live('Live Special'),
  preOrder('Produk pre-order'),
  retur('Biaya pengembalian');

  const TtOpt(this.title);
  final String title;
}

class TtOptionalFees {
  TtFeeRate? pph22;
  TtFeeRate? proses; // biaya proses pesanan (Rp tetap)
  TtFeeRate? mallFee; // biaya layanan Mall: persen + maksimal
  TtFeeRate? live; // Live Special: persen + maksimal
  TtFeeRate? preOrder; // pre-order (% dari harga)
  TtFeeRate? retur; // biaya pengembalian (Rp tetap)
}

/// Tarif ongkir satu layanan: asal pengiriman × rentang berat (Rp per paket).
class TtShipTable {
  TtShipTable(this.title, this.weights, this.rows);
  final String title; // Standard / Economy / Cargo / Instan
  final List<String> weights; // label kolom berat
  final Map<String, List<double?>> rows; // asal → tarif per kolom (null = N/A)
  List<String> get origins => rows.keys.toList();
}

/// Biaya tambahan buatan sendiri.
/// [seller] = false → biaya platform (masuk "Biaya Promosi").
/// [seller] = true  → biaya seller: voucher / subsidi (mengurangi harga jual).
/// [pct] = true → persen dari harga (+ batas maksimal [cap]); false → Rupiah tetap.
class TtCustomFee {
  TtCustomFee({
    required this.id,
    required this.name,
    required this.seller,
    required this.pct,
    required this.value,
    this.cap,
    this.on = true,
  });
  final String id, name;
  final bool seller, pct;
  final double value;
  final double? cap;
  bool on;

  TtFeeRate get rate =>
      pct ? TtFeeRate(value, cap: cap) : TtFeeRate(0, flat: value);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'seller': seller,
    'pct': pct,
    'value': value,
    'cap': cap,
    'on': on,
  };

  factory TtCustomFee.fromJson(Map<String, dynamic> j) => TtCustomFee(
    id: '${j['id']}',
    name: '${j['name']}',
    seller: j['seller'] == true,
    pct: j['pct'] != false,
    value: (j['value'] as num?)?.toDouble() ?? 0,
    cap: (j['cap'] as num?)?.toDouble(),
    on: j['on'] != false,
  );
}

class _Parsed {
  final cats = <TtFeeCategory>[];
  final opt = TtOptionalFees();
  final ship = <TtShipTable>[];
}

// ============================================================================
// PENYIMPANAN LOKAL (pengaturan kalkulator)
// ============================================================================
class _KalkFiles {
  /// Folder penyimpanan pengaturan (…/sellulator di Application Support).
  static Future<Directory> _dir() async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return d;
  }

  // File TERPISAH dari kalkulator Shopee / Lazada supaya pengaturan keduanya tidak saling timpa.
  static Future<File> _prefsFile() async =>
      File(pth.join((await _dir()).path, 'kalkulator_tiktok_prefs.json'));

  static Future<Map<String, dynamic>> readPrefs() async {
    try {
      final f = await _prefsFile();
      if (await f.exists()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) return Map<String, dynamic>.from(m);
      }
    } catch (_) {}
    return {};
  }

  static Future<void> writePrefs(Map<String, dynamic> m) async {
    try {
      await (await _prefsFile()).writeAsString(jsonEncode(m));
    } catch (_) {}
  }
}

// ============================================================================
// PEMBACA XLSX — semua tab → baris × kolom (teks)
// ============================================================================

/// Nama/teks dinormalkan: huruf kecil, tanpa spasi/enter/tanda baca (tanda + tetap).
String _n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

Iterable<XmlElement> _byLocal(XmlNode n, String l) =>
    n.descendants.whereType<XmlElement>().where((e) => e.name.local == l);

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

/// Nama tab → baris (tiap baris = daftar sel, indeks 0 = kolom A). Sel persen
/// (format % di Sheets) dikembalikan sebagai teks "9%" agar tidak ambigu.
Map<String, List<List<String>>> _readXlsx(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final files = {
    for (final f in zip.files)
      if (f.isFile) f.name: f,
  };

  XmlDocument xml(String path) =>
      XmlDocument.parse(utf8.decode(files[path]!.content as List<int>));

  Map<String, Map<String, String>> rels(String part) {
    final rp = pth.posix.join(
      pth.posix.dirname(part),
      '_rels',
      '${pth.posix.basename(part)}.rels',
    );
    if (!files.containsKey(rp)) return {};
    return {
      for (final r in _byLocal(xml(rp), 'Relationship'))
        r.getAttribute('Id')!: {'t': r.getAttribute('Target')!},
    };
  }

  String resolve(String part, String target) => target.startsWith('/')
      ? target.substring(1)
      : pth.posix.normalize(pth.posix.join(pth.posix.dirname(part), target));

  // string bersama
  final shared = <String>[];
  if (files.containsKey('xl/sharedStrings.xml')) {
    for (final si in _byLocal(xml('xl/sharedStrings.xml'), 'si')) {
      // hanya <t> yang bukan bagian fonetik (rPh)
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

  final wbRels = rels('xl/workbook.xml');
  final out = <String, List<List<String>>>{};
  final ref = RegExp(r'^([A-Z]+)(\d+)$');

  for (final s in _byLocal(xml('xl/workbook.xml'), 'sheet')) {
    final name = s.getAttribute('name')!;
    final rid = s.attributes.firstWhere((a) => a.name.local == 'id').value;
    final target = wbRels[rid]?['t'];
    if (target == null) continue;
    final part = resolve('xl/workbook.xml', target);
    if (!files.containsKey(part)) continue;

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
    out[name] = [
      for (var r = 1; r <= maxRow; r++)
        [for (var c = 0; c <= maxCol; c++) grid[r]?[c] ?? ''],
    ];
  }
  return out;
}

// ============================================================================
// DATABASE BIAYA (singleton) — baca file tertanam & parse
// ============================================================================
String _cell(List<String> r, int i) =>
    (i >= 0 && i < r.length) ? r[i].trim() : '';

/// "8.18%" / "8,18%" / "-0.71%" → angka persen. Tanpa tanda % dibaca apa adanya.
double? _pctOf(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  return double.tryParse(t.replaceAll('%', '').replaceAll(',', '.').trim());
}

/// Seperti [_pctOf], tetapi angka TANPA tanda % yang ≤ 1 dianggap pecahan
/// (0,16 → 16%; 0,025 → 2,5%). Dipakai untuk sheet GXP / SAP / program.
double? _fracPct(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final v = double.tryParse(t.replaceAll('%', '').replaceAll(',', '.').trim());
  if (v == null) return null;
  final p = (t.contains('%') || v > 1) ? v : v * 100;
  return double.parse(p.toStringAsFixed(4));
}

/// "50000" / "50.000" / "Rp 50.000" → 50000
double? _moneyOf(String raw) {
  var s = raw.replaceAll(RegExp(r'[^0-9,.]'), '');
  if (s.isEmpty) return null;
  if (RegExp(r'^\d{1,3}([.,]\d{3})+$').hasMatch(s)) {
    s = s.replaceAll(RegExp(r'[.,]'), '');
  } else {
    s = s.replaceAll(',', '.');
  }
  return double.tryParse(s);
}

/// Indeks kolom header pertama (mulai [from]) yang memenuhi [test]; -1 bila tidak ada.
int _hcol(List<String> head, bool Function(String h) test, {int from = 0}) {
  for (var i = from; i < head.length; i++) {
    if (test(_n(head[i]))) return i;
  }
  return -1;
}

/// Letak kolom di sheet "biaya admin" (A = 0). Ubah angka ini bila kolomnya berbeda.
const int _kColDyn = 4; // E  biaya komisi dinamis (%)
const int _kColDynCap = 5; // F  maksimalnya (Rp)
const int _kColReg = 6; // G  komisi Reguler (%)
const int _kColMall = 7; // H  komisi Mall (%)
const int _kColGmv = 8; // I–M  5 mode diskon GMV Max

/// Tarif ongkir: angka kecil (< 100) di sheet ditulis dalam ribuan rupiah
/// (mis. 5,06 = Rp5.060) → dikalikan 1.000.
double? _shipVal(String s) {
  final v = _moneyOf(s);
  if (v == null || v <= 0) return null;
  return v < 100 ? (v * 1000).roundToDouble() : v;
}

class TtFeeDb extends ChangeNotifier {
  TtFeeDb._();
  static final TtFeeDb instance = TtFeeDb._();

  /// File data biaya admin yang tertanam di aplikasi (daftar di pubspec.yaml).
  static const assetPath = 'assets/kalkulator/admin_tiktok.xlsx';

  List<TtFeeCategory> categories = const [];
  TtOptionalFees opt = TtOptionalFees();
  List<TtShipTable> ship = const [];
  bool loading = false;
  String? error;
  Future<void>? _init;

  bool get ready => categories.isNotEmpty;

  /// Dipanggil sekali (idempoten): baca data dari file yang tertanam.
  Future<void> ensureLoaded() async {
    await (_init ??= _load());
  }

  /// Baca ulang file tertanam (dipakai tombol "Coba lagi" bila gagal baca).
  Future<void> refresh() async {
    loading = true;
    error = null;
    notifyListeners();
    await _loadAsset();
    loading = false;
    notifyListeners();
  }

  Future<void> _load() async {
    loading = true;
    notifyListeners();
    await _loadAsset();
    loading = false;
    notifyListeners();
  }

  Future<bool> _loadAsset() async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // file besar (±1.100 kategori + 236 baris SAP) → dibaca di isolate terpisah
      final sheets = await compute(_readXlsx, bytes);
      _apply(_parse(sheets));
      error = null;
      return true;
    } on FormatException catch (e) {
      error = e.message;
    } catch (e) {
      error =
          'Gagal membaca data biaya bawaan (${e.runtimeType}). '
          'Pastikan $assetPath ada di folder assets dan terdaftar di pubspec.yaml.';
    }
    return false;
  }

  void _apply(_Parsed p) {
    _byKey = null;
    categories = List.unmodifiable(p.cats);
    opt = p.opt;
    ship = List.unmodifiable(p.ship);
  }

  Map<String, TtFeeCategory>? _byKey;

  TtFeeCategory? byKey(String k) {
    final m = _byKey ??= {for (final c in categories) c.key: c};
    return m[k];
  }

  /// Nama kategori level 1 yang unik, sesuai urutan data.
  List<String> topGroups({int limit = 16}) {
    final seen = <String>{};
    final out = <String>[];
    for (final c in categories) {
      if (!seen.add(c.top)) continue;
      out.add(c.top);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Cari kategori. Semua kata harus cocok dengan jalur kategori (klaster, level 1–3).
  /// Nama yang sama persis / diawali kata pertama diurutkan lebih dulu.
  List<TtFeeCategory> search(String q, {int limit = 30}) {
    final query = q.toLowerCase().trim();
    final tokens = query
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return const [];
    final hits = <(int, TtFeeCategory)>[];
    for (final c in categories) {
      if (!tokens.every((t) => c.lpath.contains(t))) continue;
      final n = c.lname;
      var score = 3;
      if (n == query) {
        score = 0;
      } else if (n.startsWith(tokens.first)) {
        score = 1;
      } else if (n.contains(tokens.first)) {
        score = 2;
      }
      hits.add((score, c));
    }
    hits.sort((a, b) {
      var d = a.$1.compareTo(b.$1);
      if (d != 0) return d;
      d = a.$2.path.length.compareTo(b.$2.path.length);
      return d != 0 ? d : a.$2.name.compareTo(b.$2.name);
    });
    return [for (final h in hits.take(limit)) h.$2];
  }

  // ---------------- parser ----------------
  //
  // Sheet (dikenali dari NAMA sheet, tidak peka huruf besar/kecil):
  //   "biaya admin"        kolom tetap: lihat konstanta _kCol* di atas
  //   "biaya progam"       baris 1 = judul, baris 2 = nilai (dibaca lewat judul kolom)
  //   "standard" / "economy" / "cargo" / "instant & same day"   baris 1 = judul berat
  //   "Program Growth Xtra (GXP)" / "Growth Xtra Program Super"  A kategori, B biaya, C maks
  //   "program live specials"    A biaya (%), B maksimal
  //   "SAP"                A–B kategori, C–D batas komisi afiliasi, E–G biaya layanan
  //   "pajak" (opsional)   PPh 22
  //
  // GXP / GXP Super dicocokkan ke kategori lewat nama kategori (level 3 → 2 → 1; level 2
  // dipakai hanya bila namanya bukan nama level 1). SAP dicocokkan lewat (level 1, level 2),
  // lalu (level 1, level 3).
  static _Parsed _parse(Map<String, List<List<String>>> sheets) {
    List<List<String>>? find(bool Function(String n) test) {
      for (final e in sheets.entries) {
        if (test(_n(e.key))) return e.value;
      }
      return null;
    }

    List<List<String>> need(String label, bool Function(String n) test) {
      final r = find(test);
      if (r != null) return r;
      throw FormatException(
        'Sheet "$label" tidak ditemukan di admin_tiktok.xlsx. '
        'Sheet yang terbaca: ${sheets.keys.join(', ')}.',
      );
    }

    final admS = need('biaya admin', (n) => n.contains('biayaadmin'));
    final prgS = need(
      'biaya progam',
      (n) => n.contains('biayaprogam') || n.contains('biayaprogram'),
    );
    final superS = find((n) => n.contains('super'));
    final gxpS = find(
      (n) => !n.contains('super') && (n.contains('gxp') || n.contains('growth')),
    );
    final liveS = find((n) => n.contains('live'));
    final sapS = find((n) => n.startsWith('sap'));
    final pjkS = find((n) => n.contains('pajak'));

    final out = _Parsed();
    final o = out.opt;

    // ----- sheet biaya progam -----
    if (prgS.length < 2) {
      throw const FormatException('Sheet "biaya progam" belum berisi data.');
    }
    final ph = prgS[0], pv = prgS[1];
    final cProc = _hcol(ph, (h) => h.contains('proses'));
    final cMall = _hcol(ph, (h) => h.contains('mall'));
    final cMallCap = cMall < 0
        ? -1
        : _hcol(ph, (h) => h.contains('maks'), from: cMall + 1);
    final cPre = _hcol(ph, (h) => h.contains('preorder'));
    final cRet = _hcol(
      ph,
      (h) => h.contains('pengembalian') || h.contains('retur'),
    );
    final proses = _moneyOf(_cell(pv, cProc < 0 ? 0 : cProc));
    final mallPct = _fracPct(_cell(pv, cMall < 0 ? 2 : cMall));
    final mallCap = _moneyOf(_cell(pv, cMallCap < 0 ? 3 : cMallCap));
    final pre = _fracPct(_cell(pv, cPre < 0 ? 5 : cPre));
    final ret = _moneyOf(_cell(pv, cRet < 0 ? 7 : cRet));
    if (proses == null) {
      throw const FormatException(
        'Isi sheet "biaya progam" tidak terbaca (biaya proses pesanan).',
      );
    }
    o.proses = TtFeeRate(0, flat: proses);
    if (mallPct != null) {
      o.mallFee = TtFeeRate(
        mallPct,
        cap: (mallCap != null && mallCap > 0) ? mallCap : null,
      );
    }
    if (pre != null) o.preOrder = TtFeeRate(pre);
    if (ret != null && ret > 0) o.retur = TtFeeRate(0, flat: ret);

    // ----- sheet program live specials -----
    if (liveS != null && liveS.length >= 2) {
      final lh = liveS[0], lv = liveS[1];
      final c0 = _hcol(lh, (h) => h.contains('live'));
      final cc = _hcol(lh, (h) => h.contains('maks'));
      final pct = _fracPct(_cell(lv, c0 < 0 ? 0 : c0));
      final cap = _moneyOf(_cell(lv, cc < 0 ? 1 : cc));
      if (pct != null) {
        o.live = TtFeeRate(pct, cap: (cap != null && cap > 0) ? cap : null);
      }
    }

    // ----- sheet pajak (opsional; tanpa sheet ini dipakai 0,5%) -----
    double? pph;
    if (pjkS != null) {
      for (final row in pjkS) {
        for (final c in row) {
          if (pph == null && RegExp(r'^[\d.,]+\s*%?$').hasMatch(c.trim())) {
            pph = _fracPct(c);
          }
        }
      }
    }
    o.pph22 = TtFeeRate(pph ?? 0.5);

    // ----- sheet GXP & GXP Super (kunci = nama kategori) -----
    final gxpMap = <String, double>{};
    if (gxpS != null) {
      for (final r in gxpS.skip(1)) {
        final name = _cell(r, 0);
        final p = _fracPct(_cell(r, 1));
        if (name.isEmpty || p == null) continue;
        gxpMap.putIfAbsent(_n(name), () => p);
      }
    }
    final superMap = <String, TtFeeRate>{};
    if (superS != null) {
      for (final r in superS.skip(1)) {
        final name = _cell(r, 0);
        final p = _fracPct(_cell(r, 1));
        if (name.isEmpty || p == null) continue;
        final cap = _moneyOf(_cell(r, 2));
        superMap.putIfAbsent(
          _n(name),
          () => TtFeeRate(p, cap: (cap != null && cap > 0) ? cap : null),
        );
      }
    }

    // ----- sheet SAP (kunci = kategori 1 | kategori 2) -----
    final sapMap = <String, TtSap>{};
    if (sapS != null) {
      for (final r in sapS.skip(2)) {
        final k1 = _cell(r, 0), k2 = _cell(r, 1);
        final lo = _fracPct(_cell(r, 2)), hi = _fracPct(_cell(r, 3));
        final t = [for (var i = 4; i <= 6; i++) _fracPct(_cell(r, i))];
        if (k1.isEmpty || k2.isEmpty || lo == null || hi == null) continue;
        if (t.any((e) => e == null)) continue;
        sapMap.putIfAbsent(
          '${_n(k1)}|${_n(k2)}',
          () => TtSap(lo, hi, [for (final e in t) e!]),
        );
      }
    }

    // ----- sheet biaya admin -----
    final raw = <List<String>>[];
    for (final r in admS) {
      if (_pctOf(_cell(r, _kColReg)) == null ||
          _pctOf(_cell(r, _kColMall)) == null) {
        continue; // baris judul / baris kosong
      }
      if (_cell(r, 0).isEmpty || _cell(r, 1).isEmpty) continue;
      raw.add(r);
    }
    if (raw.isEmpty) {
      throw const FormatException(
        'Tidak ada kategori yang terbaca dari sheet "biaya admin".',
      );
    }
    final l1Names = {for (final r in raw) _n(_cell(r, 1))};

    T? deepest<T>(Map<String, T> m, String l1, String l2, String l3) {
      if (l3.isNotEmpty && !l1Names.contains(_n(l3))) {
        final v = m[_n(l3)];
        if (v != null) return v;
      }
      if (l2.isNotEmpty && !l1Names.contains(_n(l2))) {
        final v = m[_n(l2)];
        if (v != null) return v;
      }
      return m[_n(l1)];
    }

    for (final r in raw) {
      final kl = _cell(r, 0), l1 = _cell(r, 1);
      final l2 = _cell(r, 2), l3 = _cell(r, 3);
      final dp = _pctOf(_cell(r, _kColDyn));
      final dc = _moneyOf(_cell(r, _kColDynCap));
      out.cats.add(
        TtFeeCategory(
          klaster: kl,
          lvl1: l1,
          lvl2: l2,
          lvl3: l3,
          reg: _pctOf(_cell(r, _kColReg))!,
          mall: _pctOf(_cell(r, _kColMall))!,
          gmv: [
            for (var i = 0; i < 5; i++) _pctOf(_cell(r, _kColGmv + i)) ?? 0.0,
          ],
          dyn: dp == null
              ? null
              : TtFeeRate(dp, cap: (dc != null && dc > 0) ? dc : null),
          gxp: deepest(gxpMap, l1, l2, l3),
          gxpSuper: deepest(superMap, l1, l2, l3),
          sap:
              sapMap['${_n(l1)}|${_n(l2)}'] ??
              (l3.isEmpty ? null : sapMap['${_n(l1)}|${_n(l3)}']),
        ),
      );
    }

    // ----- sheet ongkir -----
    void addShip(String title, bool Function(String n) test, {String? w}) {
      final rows = find(test);
      if (rows == null || rows.length < 2) return;
      final head = rows[0];
      final weights = w != null
          ? [w]
          : [
              for (var i = 1; i < head.length; i++)
                if (_cell(head, i).isNotEmpty) _cell(head, i),
            ];
      final map = <String, List<double?>>{};
      for (final r in rows.skip(1)) {
        final origin = _cell(r, 0);
        if (origin.isEmpty) continue;
        final vals = <double?>[
          for (var i = 1; i <= weights.length; i++) _shipVal(_cell(r, i)),
        ];
        if (vals.every((v) => v == null)) continue;
        map.putIfAbsent(origin, () => vals);
      }
      if (map.isNotEmpty) out.ship.add(TtShipTable(title, weights, map));
    }

    addShip('Standard', (n) => n.contains('standard'));
    addShip('Economy', (n) => n.contains('economy'));
    addShip('Cargo', (n) => n.contains('cargo'));
    addShip(
      'Instan / Same Day',
      (n) => n.contains('instant') || n.contains('sameday'),
      w: 'Semua jarak',
    );
    return out;
  }
}

// ============================================================================
// PERHITUNGAN
// ============================================================================
// Judul kelompok biaya di kartu Rincian Penghasilan.
const String _gPlatform = 'Biaya Platform TikTok Shop';
const String _gShip = 'Biaya Pengiriman';
const String _gPromo = 'Biaya Promosi';
const String _gLayanan = 'Biaya Program';
const String _gPajak = 'Pajak';

/// Warna TikTok Shop: Reguler = merah-pink khas TikTok, Mall = hitam, potongan /
/// hemat (GMV Max, komisi dinamis, ongkir) = cyan khas TikTok (versi lebih gelap
/// agar teksnya terbaca di latar terang).
const Color _kTtPink = Color(0xFFFE2C55);
const Color _kTtCyan = Color(0xFF0E9E98);
const Color _kMallBlack = Color(0xFF25252B);

/// Biaya tambahan platform = merah-pink TikTok, biaya seller = biru (accent); PPh = merah.
const Color _kPlatformOrange = _kTtPink;
const Color _kPphRed = Color(0xFFC62828);

/// Warna tunggal kartu & daftar kategori.
const Color _kCatTone = _kTtPink;

/// 5 mode diskon komisi GMV Max (kolom I–M sheet "biaya admin"); hanya satu yang aktif.
class _GmvMode {
  const _GmvMode(this.title, this.sub, this.needsGxp);
  final String title, sub;
  final bool needsGxp; // mode ini hanya untuk toko yang sudah bergabung GXP
}

const List<_GmvMode> _kGmvModes = [
  _GmvMode('GMV Max <3% · Pesanan GMV Max', 'Belum bergabung GXP', false),
  _GmvMode('GMV Max <3% · Pesanan non GMV Max', 'Sudah bergabung GXP', true),
  _GmvMode('GMV Max <3% · Pesanan GMV Max', 'Sudah bergabung GXP', true),
  _GmvMode('GMV Max ≥3% · Semua pesanan', 'Belum bergabung GXP', false),
  _GmvMode('GMV Max ≥3% · Semua pesanan', 'Sudah bergabung GXP', true),
];

/// Tingkat biaya layanan SAP (kolom E–G sheet SAP), berdasarkan GMV toko 30 hari terakhir.
class _SapTier {
  const _SapTier(this.title, this.range);
  final String title, range;
}

const List<_SapTier> _kSapTiers = [
  _SapTier('Basic', 'GMV toko 30 hari terakhir ≤ \$15.000'),
  _SapTier('Tier 1', 'GMV toko 30 hari terakhir \$15.000 – \$60.000'),
  _SapTier('Tier 2', 'GMV toko 30 hari terakhir > \$60.000'),
];

/// Tarif program opsional untuk kategori [cat] (null bila tidak tersedia).
TtFeeRate? _optRate(TtOpt o, TtFeeCategory? cat, int sapTier) {
  final d = TtFeeDb.instance.opt;
  switch (o) {
    case TtOpt.gxp:
      final p = cat?.gxp;
      return p == null ? null : TtFeeRate(p);
    case TtOpt.gxpSuper:
      return cat?.gxpSuper;
    case TtOpt.sap:
      final s = cat?.sap;
      if (s == null) return null;
      final t = sapTier.clamp(0, s.tiers.length - 1).toInt();
      return TtFeeRate(s.tiers[t]);
    case TtOpt.live:
      return d.live;
    case TtOpt.preOrder:
      return d.preOrder;
    case TtOpt.retur:
      return d.retur;
  }
}

class TtFeeLine {
  TtFeeLine(
    this.label,
    double amount, {
    this.note,
    this.group = '',
    this.tag,
    this.rate,
  }) : amount = _rnd(amount);
  final TtFeeRate?
  rate; // tarif sumber (untuk detail di tooltip Rincian Penghasilan)
  final String? tag; // tarif singkat di samping nama, mis. "9%" atau "Rp1.250"
  final String label;
  final double amount;
  final String? note;
  final String group; // judul kelompok di kartu rincian
}

class _Cfg {
  const _Cfg({
    required this.cat,
    required this.procRate,
    required this.affPct,
    required this.mall,
    required this.gmv,
    required this.opts,
    required this.sapTier,
    required this.pph,
    this.ship,
    this.shipNote = '',
    this.platform = const [],
    this.seller = const [],
  });
  final List<TtCustomFee> platform, seller; // biaya kustom aktif
  final TtFeeCategory? cat;
  final TtFeeRate? procRate; // biaya proses pesanan (Rp tetap)
  final double affPct; // komisi affiliasi (% dari harga jual)
  final bool mall, pph;
  final int gmv; // mode diskon GMV Max (0–4), -1 = tanpa diskon
  final int sapTier; // tingkat biaya layanan SAP (0–2)
  final Set<TtOpt> opts;
  final TtFeeRate? ship; // ongkir ditanggung seller (Rp tetap), null = tidak aktif
  final String shipNote;

  /// Salinan dengan komisi affiliasi [p] % (untuk simulasi tier affiliasi).
  _Cfg withAff(double p) => _Cfg(
    cat: cat,
    procRate: procRate,
    affPct: p,
    mall: mall,
    gmv: gmv,
    opts: opts,
    sapTier: sapTier,
    pph: pph,
    ship: ship,
    shipNote: shipNote,
    platform: platform,
    seller: seller,
  );
}

/// Semua potongan (di luar "biaya lain per pcs") untuk harga jual [sell].
List<TtFeeLine> _computeFees(double sell, _Cfg c) {
  final db = TtFeeDb.instance;
  final cat = c.cat;
  final out = <TtFeeLine>[];

  // 1. Biaya wajib: komisi platform (+ diskon GMV Max) + komisi dinamis + layanan Mall
  //    + biaya proses pesanan
  const gAdmin = _gPlatform;
  if (cat != null) {
    final base = cat.baseFor(c.mall);
    final pct = cat.commissionFor(c.mall, c.gmv);
    final disc = base - pct;
    out.add(
      TtFeeLine(
        c.mall ? 'Komisi platform Mall' : 'Komisi platform Reguler',
        sell * pct / 100,
        note: disc > 0
            ? '${_fmtPct(base)} − diskon GMV Max ${_fmtPct(disc)} = '
                  '${_fmtPct(pct)} dari harga produk'
            : '${_fmtPct(pct)} dari harga produk',
        group: gAdmin,
        tag: _fmtPct(pct),
        rate: TtFeeRate(pct),
      ),
    );
    final dyn = cat.dyn;
    if (dyn != null) {
      out.add(
        TtFeeLine(
          'Biaya komisi dinamis',
          dyn.of(sell),
          note: _noteOf(dyn, sell),
          group: gAdmin,
          tag: _tagOf(dyn),
          rate: dyn,
        ),
      );
    }
    final mf = db.opt.mallFee;
    if (c.mall && mf != null) {
      out.add(
        TtFeeLine(
          'Biaya layanan Mall',
          mf.of(sell),
          note: _noteOf(mf, sell),
          group: gAdmin,
          tag: _tagOf(mf),
          rate: mf,
        ),
      );
    }
  }
  final proc = c.procRate;
  if (proc != null) {
    out.add(
      TtFeeLine(
        'Biaya proses pesanan',
        proc.of(sell),
        note: proc.pct == 0 ? 'Biaya tetap per pesanan' : _noteOf(proc, sell),
        group: gAdmin,
        tag: _tagOf(proc),
        rate: proc,
      ),
    );
  }

  // 2. Program opsional (GXP / GXP Super / SAP / Live Special / pre-order / pengembalian)
  const gOpt = _gLayanan;
  for (final o in TtOpt.values) {
    if (!c.opts.contains(o)) continue;
    final r = _optRate(o, cat, c.sapTier);
    if (r == null) continue;
    var note = _noteOf(r, sell);
    if (o == TtOpt.sap) {
      final i = c.sapTier.clamp(0, _kSapTiers.length - 1).toInt();
      note = '$note · biaya layanan SAP ${_kSapTiers[i].title}';
    }
    if (o == TtOpt.retur) note = 'Biaya tetap ${_rp(r.flat)} per pengembalian';
    out.add(
      TtFeeLine(
        o.title,
        r.of(sell),
        note: note,
        group: gOpt,
        tag: _tagOf(r),
        rate: r,
      ),
    );
  }

  // 3. Ongkir ditanggung seller (tarif tetap per paket)
  final ship = c.ship;
  if (ship != null) {
    out.add(
      TtFeeLine(
        'Ongkir ditanggung seller',
        ship.of(sell),
        note: c.shipNote.isEmpty ? 'Biaya tetap per paket' : c.shipNote,
        group: _gShip,
        tag: _tagOf(ship),
        rate: ship,
      ),
    );
  }

  // 3b. Biaya platform kustom (ikut "Biaya Promosi")
  const gPromo = _gPromo;
  for (final f in c.platform) {
    final r = f.rate;
    out.add(
      TtFeeLine(
        f.name,
        r.of(sell),
        note: _noteOf(r, sell),
        group: gPromo,
        tag: _tagOf(r),
        rate: r,
      ),
    );
  }

  // 4. Pajak
  if (c.pph) {
    final r = db.opt.pph22;
    if (r != null) {
      out.add(
        TtFeeLine(
          'PPh 22',
          r.of(sell),
          note: _noteOf(r, sell),
          group: _gPajak,
          tag: _tagOf(r),
          rate: r,
        ),
      );
    }
  }

  // 5. Komisi affiliasi
  if (c.affPct > 0) {
    out.add(
      TtFeeLine(
        'Komisi affiliasi',
        sell * c.affPct / 100,
        note: '${_fmtPct(c.affPct)} dari harga produk',
        group: gPromo,
        tag: _fmtPct(c.affPct),
        rate: TtFeeRate(c.affPct),
      ),
    );
  }
  return out;
}

/// Biaya seller (voucher / subsidi): mengurangi harga jual pembeli [price].
List<TtFeeLine> _sellerLines(double price, _Cfg c) => [
  for (final f in c.seller)
    TtFeeLine(
      f.name,
      min(f.rate.of(price), price),
      note: _noteOf(f.rate, price),
      group: 'Voucher & Subsidi',
      tag: _tagOf(f.rate),
    ),
];

double _sumFees(List<TtFeeLine> l) =>
    l.fold<double>(0, (a, e) => a + e.amount);

/// Harga jual terendah agar laba >= 0 (biner, karena ada batas maksimal per biaya).
double? _minSell(double modal, double extra, _Cfg c) {
  double net(double s) {
    final p = max(s - _sumFees(_sellerLines(s, c)), 0.0);
    return p - _sumFees(_computeFees(p, c)) - extra - modal;
  }

  var hi = max(1000.0, (modal + extra) * 2);
  var guard = 0;
  while (net(hi) < 0 && guard++ < 40) {
    hi *= 2;
  }
  if (net(hi) < 0) return null;
  var lo = 0.0;
  for (var i = 0; i < 40; i++) {
    final mid = (lo + hi) / 2;
    if (net(mid) >= 0) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

/// Harga jual terendah agar margin (laba / harga jual) mencapai [marginPct].
/// null bila target tidak mungkin tercapai dengan biaya yang aktif.
double? _sellForMargin(double modal, double extra, _Cfg c, double marginPct) {
  double f(double sell) {
    final p = max(sell - _sumFees(_sellerLines(sell, c)), 0.0);
    return p -
        _sumFees(_computeFees(p, c)) -
        extra -
        modal -
        sell * marginPct / 100;
  }

  var hi = max(1000.0, (modal + extra) * 2);
  var guard = 0;
  while (f(hi) < 0 && guard++ < 40) {
    hi *= 2;
  }
  if (f(hi) < 0) return null;
  var lo = 0.0;
  for (var i = 0; i < 40; i++) {
    final mid = (lo + hi) / 2;
    if (f(mid) >= 0) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

/// Harga jual terendah agar laba per pcs mencapai [targetRp] (Rupiah).
/// null bila target tidak mungkin tercapai dengan biaya yang aktif.
double? _sellForProfit(double modal, double extra, _Cfg c, double targetRp) {
  double f(double sell) {
    final p = max(sell - _sumFees(_sellerLines(sell, c)), 0.0);
    return p - _sumFees(_computeFees(p, c)) - extra - modal - targetRp;
  }

  var hi = max(1000.0, (modal + extra + targetRp) * 2);
  var guard = 0;
  while (f(hi) < 0 && guard++ < 60) {
    hi *= 2;
  }
  if (f(hi) < 0) return null;
  var lo = 0.0;
  for (var i = 0; i < 40; i++) {
    final mid = (lo + hi) / 2;
    if (f(mid) >= 0) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return hi;
}

/// Laba per pcs pada harga jual [sell] (sama persis dengan hitungan kalkulator).
double _profitAt(double sell, double modal, double extra, _Cfg c) {
  final p = max(sell - _sumFees(_sellerLines(sell, c)), 0.0);
  return p - _sumFees(_computeFees(p, c)) - extra - modal;
}

/// Profil margin menurut jenis kategori. Barang seperti fashion/kecantikan
/// biasanya bermargin tebal, sedangkan alat tulis/pena atau elektronik sangat
/// tipis, jadi target margin tiap tingkat harga ikut menyesuaikan.
class _MarginProfile {
  const _MarginProfile(this.label, this.tipis, this.sedang, this.tinggi);
  final String label; // mis. "Margin tebal"
  final double tipis, sedang, tinggi; // target margin (% dari harga jual)
}

const _kProfTebal = _MarginProfile('Margin tebal', 12, 25, 40);
const _kProfSedang = _MarginProfile('Margin sedang', 8, 15, 25);
const _kProfTipis = _MarginProfile('Margin tipis', 4, 8, 14);
const _kProfReceh = _MarginProfile('Margin receh', 3, 6, 10);

_MarginProfile _profileOf(TtFeeCategory? cat) {
  if (cat == null) return _kProfSedang;
  final t = cat.lpath;
  bool has(List<String> ks) => ks.any(t.contains);
  // 1) receh: alat tulis, pena, buku, perlengkapan kantor
  if (has([
    'alat tulis',
    'pena',
    'pulpen',
    'stationery',
    'buku',
    'kertas',
    'perlengkapan kantor',
    'perlengkapan sekolah',
  ])) {
    return _kProfReceh;
  }
  // aksesoris barang elektronik/gadget: margin menengah, bukan tipis
  final aksElek =
      t.contains('aksesoris') &&
      has(['handphone', 'elektronik', 'komputer', 'kamera', 'gadget']);
  if (aksElek) return _kProfSedang;
  // 2) tipis: elektronik, gadget, makanan-minuman, voucher
  if (has([
    'elektronik',
    'handphone',
    'tablet',
    'komputer',
    'laptop',
    'kamera',
    'gadget',
    'makanan',
    'minuman',
    'groceries',
    'sembako',
    'voucher',
    'pulsa',
    'tiket',
    'konsol',
    'game',
  ])) {
    return _kProfTipis;
  }
  // 3) tebal: fashion, kecantikan, tas, sepatu, perhiasan
  if (has([
    'fashion',
    'pakaian',
    'muslim',
    'hijab',
    'batik',
    'kecantikan',
    'perawatan',
    'kosmetik',
    'skincare',
    'parfum',
    'tas ',
    'sepatu',
    'perhiasan',
    'aksesoris',
    'jam tangan',
  ])) {
    return _kProfTebal;
  }
  return _kProfSedang;
}

class _PriceTier {
  const _PriceTier(this.name, this.price, this.profit, this.margin);
  final String name;
  final double price, profit, margin;
}

// ============================================================================
// WIDGET KALKULATOR UNTUNG
// ============================================================================
/// Halaman Kalkulator TikTok Shop (layar lebar: input kiri, program, analisis iklan, hasil).
class TikTokCalculatorScreen extends StatefulWidget {
  const TikTokCalculatorScreen({super.key, this.embed});

  /// Mode tertanam untuk layar Bandingkan (null = kalkulator biasa).
  final CmpEmbed? embed;

  @override
  State<TikTokCalculatorScreen> createState() => _TikTokCalculatorScreenState();
}

class _TikTokCalculatorScreenState extends State<TikTokCalculatorScreen> {
  final _db = TtFeeDb.instance;

  /// Kunci penyimpanan kategori / harga jual terakhir.
  final String? _pk = 'tiktok';

  /// Kategori yang terakhir dipakai (kunci kategori, terbaru di depan).
  final List<String> _recent = [];

  bool get _emb => widget.embed != null;

  // Mode Bandingkan: modal, harga jual, biaya lain dan affiliasi dimiliki layar
  // Bandingkan dan dipakai bersama semua brand.
  late final TextEditingController _modal =
      widget.embed?.modal ?? RpController();
  late final TextEditingController _sell =
      widget.embed?.sell ?? RpController();
  late final TextEditingController _extra =
      widget.embed?.extra ?? RpController();
  bool _sugOpen = true; // kartu Saran Harga Jual: true = terbuka, false = disembunyikan
  bool _sellAuto = true; // Auto: harga jual mengikuti tingkat saran [_autoTier]
  String _autoTier = 'Tinggi'; // Impas | Tipis | Sedang | Tinggi | Target
  // v-TargetProfit: target profit bebas (bar geser + kotak nilai + popup pengaturan).
  bool _tpPct = true; // satuan target: true = %, false = Rupiah
  bool _tpMargin = false; // basis %: false = dari modal, true = margin dari harga jual
  double _tpMaxPct = 500; // batas panjang slider (%), bebas diatur user
  double _tpMaxRp = 100000; // batas panjang slider (Rp), bebas diatur user
  final _tp = TextEditingController(text: '50'); // nilai target (boleh melebihi batas slider)
  Timer? _saveTimer;
  late final TextEditingController _aff =
      widget.embed?.aff ?? TextEditingController(); // affiliasi (%)
  final _q = TextEditingController();
  final _produkNama = TextEditingController(); // nama produk untuk fitur Simpan
  final _qFocus = FocusNode();

  TtFeeCategory? _cat;
  final CoretState _coret = CoretState(); // harga coret (markup diskon)
  bool _mall = false; // false = Reguler, true = Mall
  int _gmv = -1; // mode diskon komisi GMV Max aktif (0–4), -1 = tidak ada
  bool _pph = false;
  final Set<TtOpt> _opts = {};
  int _sapTier = 0; // tingkat biaya layanan SAP: 0 Basic, 1 Tier 1, 2 Tier 2
  bool _shipOn = false; // ongkir ditanggung seller
  int _shipSvc = 0; // indeks layanan (Standard / Economy / Cargo / Instan)
  String? _shipFrom; // asal pengiriman
  int _shipW = 0; // indeks rentang berat

  Map<String, dynamic> _prefs = {};
  bool _prefsLoaded = false;
  List<TtCustomFee> _customs = [];
  bool _customSeller = false; // tab aktif: false = platform, true = seller

  static String _numText(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  static int _num(String s) =>
      int.tryParse(s.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
  static double _pctIn(String s) =>
      (double.tryParse(s.replaceAll(',', '.')) ?? 0).clamp(0, 99.9).toDouble();

  @override
  void initState() {
    super.initState();
    _db.addListener(_onDb);
    final emb = widget.embed;
    if (emb != null) {
      emb.hitungFn = _embedHasil;
      emb.harga.addListener(_onHargaEmbed);
    }
    _loadPrefs();
    WidgetsBinding.instance.addPostFrameCallback((_) => _db.ensureLoaded());
    // Tombol "Affiliasi" tampil di title bar, sejajar ikon Pengaturan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _emb) return;
      _titleBtn = _buildTitleAffiliate();
      titleBarExtra.value = _titleBtn;
    });
  }

  VoidCallback? _affTap;
  Widget? _titleBtn;
  final TitleBackSlot _titleBack = TitleBackSlot();
  bool _titleRegScheduled = false;

  /// Pastikan tombol Affiliasi terpasang di title bar (juga setelah hot reload,
  /// saat initState tidak dijalankan ulang).
  void _ensureTitleBtn() {
    if (_titleBtn != null && identical(titleBarExtra.value, _titleBtn)) return;
    if (_titleRegScheduled) return;
    _titleRegScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleRegScheduled = false;
      if (!mounted) return;
      _titleBtn ??= _buildTitleAffiliate();
      titleBarExtra.value = _titleBtn;
    });
  }

  /// Biaya platform per pcs untuk kartu Laba (format sama dengan "Laba per pcs").
  Widget _platformFeeMini(List<TtFeeLine> lines, double sell) {
    final total = _sumFees(lines);
    return Column(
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
          _rp(total),
          style: const TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w700,
            color: _kPlatformOrange,
          ),
        ),
        Text(
          '${_fmtPct(sell > 0 ? total / sell * 100 : 0)} dari harga jual',
          style: TextStyle(fontSize: 12.5, color: cSub),
        ),
      ],
    );
  }

  /// Title bar desktop: menu "Alat" (dropdown saat hover) + tombol Affiliasi.
  Widget _buildTitleAffiliate() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const AlatMenuButton(onDark: true),
      const SizedBox(width: 6),
      _buildAffTip(),
      const SizedBox(width: 6),
      _buildInfoBiaya(),
    ],
  );

  /// Menu "Info biaya": artikel resmi TikTok Shop Seller University sebagai rujukan tarif.
  Widget _buildInfoBiaya() => const InfoBiayaButton(
    sumber: 'TikTok Shop Seller University',
    warna: _kTtPink,
    links: [
      LinkBiaya(
        judul: 'Komisi platform',
        url:
            'https://p16-oec-university-file-sign-sg.ibyteimg.com/tos-alisg-i-76w05nhsss-sg/b12e727df0244336aa262b77a80a898f.pdf?lk3s=5d1a069b&x-expires=2109137939&x-signature=hr%2FNiFFoS0oy0VcQ5qK1iIkkue4%3D',
      ),
      LinkBiaya(
        judul: 'Layanan Mall',
        url:
            'https://seller-id.tokopedia.com/university/essay?knowledge_id=7868735055857409',
      ),
      LinkBiaya(
        judul: 'Biaya proses pesanan',
        url:
            'https://seller-id.tokopedia.com/university/essay?knowledge_id=2767365667784464',
      ),
      LinkBiaya(
        judul: 'Biaya logistik',
        url:
            'https://view.officeapps.live.com/op/view.aspx?src=https%3A%2F%2Fp16-oec-university-file-sign-sg.ibyteimg.com%2Ftos-alisg-i-76w05nhsss-sg%2F155b92db88d84048bc35b5f34a949428.xlsx%3Flk3s%3D5d1a069b%26x-expires%3D2101467611%26x-signature%3DhiBDuT%252Bv5aj3WEXjxGqfg9ew0Bk%253D&wdOrigin=BROWSELINK',
      ),
      LinkBiaya(
        judul: 'Swift Accelerator Program (SAP)',
        url:
            'https://seller-id.tokopedia.com/university/course?learning_id=6992591972534033&content_id=5831830017705745&lang=en',
      ),
      LinkBiaya(
        judul: 'Program Growth Xtra (GXP)',
        url:
            'https://seller-id.tokopedia.com/university/essay?knowledge_id=260252827371281&role=1&course_type=1&from=search',
      ),
    ],
  );

  Widget _buildAffTip() => _IosTip(
    title: 'Affiliasi',
    message:
        'Komisi affiliasi dipotong dari harga jual dan mengurangi laba bersih.',
    sections: const [
      MapEntry(
        'Apa ini?',
        'Simulasi komisi affiliator per tier terhadap laba produk ini, '
            'supaya kamu tahu komisi maksimal yang masih aman.',
      ),
      MapEntry(
        'Cara pakai',
        'Isi modal dan harga jual dulu, lalu ketuk untuk membuka simulasi. '
            'Persentase yang dipilih bisa dipakai ke kolom Affiliasi.',
      ),
    ],
    delay: const Duration(milliseconds: 450),
    child: _TitleTextButton(
      key: _affKey,
      label: 'Affiliasi',
      onTap: () => _affTap?.call(),
    ),
  );

  @override
  void dispose() {
    _coret.dispose();
    _titleBack.release();
    final mine = _titleBtn;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mine != null && identical(titleBarExtra.value, mine)) {
        titleBarExtra.value = null;
      }
    });
    _saveTimer?.cancel();
    _savePrefs();
    final emb = widget.embed;
    if (emb != null) {
      emb.harga.removeListener(_onHargaEmbed);
      if (emb.hitungFn == _embedHasil) {
        emb.hitungFn = null;
        emb.bagian = null; // widget bagian terikat State yang dilepas
        emb.siap = false;
      }
    }
    _db.removeListener(_onDb);
    if (!_emb) {
      _modal.dispose();
      _sell.dispose();
      _extra.dispose();
      _aff.dispose();
    }
    _tp.dispose();
    _q.dispose();
    _produkNama.dispose();
    _qFocus.dispose();
    super.dispose();
  }

  // ---------- state & penyimpanan ----------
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
      emb.siap = _prefsLoaded && _db.ready;
      emb.error = _db.error;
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

  /// Laba brand ini pada harga bersama, memakai pengaturan di layar ini.
  BrandHasil? _embedHasil(double sell, double modal, double extra) {
    final c = _cat;
    if (c == null || !_prefsLoaded || !_db.ready) return null;
    final cfg = _cfg;
    final seller = _sellerLines(sell, cfg);
    final p = max(sell - _sumFees(seller), 0.0);
    final lines = [...seller, ..._computeFees(p, cfg)];
    final profit = _profitAt(sell, modal, extra, cfg);
    return BrandHasil(
      kategori: c.group.isEmpty ? c.name : '${c.name}  ·  ${c.group}',
      profit: profit,
      potongan: sell - modal - extra - profit,
      rincian: [
        for (final l in lines)
          if (l.amount != 0) (label: l.label, amount: l.amount),
      ],
    );
  }

  void _onDb() {
    if (!mounted) return;
    setState(() {
      _restoreCat();
    });
  }

  Future<void> _loadPrefs() async {
    final m = _emb
        ? await CmpStore.bacaBrand(widget.embed!.id)
        : await _KalkFiles.readPrefs();
    if (!mounted) return;
    setState(() {
      _prefs = m;
      _mall = (m['mall'] as bool?) ?? false;
      _gmv = ((m['gmv'] as num?)?.toInt() ?? -1)
          .clamp(-1, _kGmvModes.length - 1)
          .toInt();
      _sapTier = ((m['sapTier'] as num?)?.toInt() ?? 0)
          .clamp(0, _kSapTiers.length - 1)
          .toInt();
      _shipOn = (m['shipOn'] as bool?) ?? false;
      _shipSvc = (m['shipSvc'] as num?)?.toInt() ?? 0;
      _shipFrom = m['shipFrom'] as String?;
      _shipW = (m['shipW'] as num?)?.toInt() ?? 0;
      _pph = (m['pph'] as bool?) ?? false;
      final names = ((m['opts'] as List?) ?? const []).map((e) => '$e').toSet();
      _opts
        ..clear()
        ..addAll(TtOpt.values.where((o) => names.contains(o.name)));
      if (!_emb) {
        _aff.text = (m['aff'] as String?) ?? '';
        _modal.text = (m['modal'] as String?) ?? '';
        _extra.text = (m['extra'] as String?) ?? '';
      }
      _recent
        ..clear()
        ..addAll([for (final e in (m['recent'] as List?) ?? const []) '$e']);
      _customs = [
        for (final e in (m['custom'] as List?) ?? const [])
          if (e is Map) TtCustomFee.fromJson(Map<String, dynamic>.from(e)),
      ];
      // Tab "Biaya tambahan": tampilkan yang sudah terisi (platform dulu), bukan tab kosong.
      final hasP = _customs.any((e) => !e.seller);
      final hasS = _customs.any((e) => e.seller);
      _customSeller = !hasP && hasS;
      // Harga jual terakhir untuk produk ini (auto-simpan).
      final pkk = _pk;
      final sm = m['sells'];
      final am = m['autos'];
      final hasSell =
          !_emb &&
          pkk != null &&
          sm is Map &&
          sm[pkk] is String &&
          (sm[pkk] as String).isNotEmpty;
      if (pkk != null && am is Map && am[pkk] is String) {
        // Auto aktif untuk produk ini: ikuti tingkat saran yang terakhir dipilih.
        _autoTier = am[pkk] as String;
        _sellAuto = true;
        if (hasSell) _sell.text = sm[pkk] as String;
      } else if (hasSell) {
        _sell.text = sm[pkk] as String;
        _sellAuto = false;
      }
      final tpm = m['tp'];
      if (tpm is Map) {
        _tpPct = tpm['pct'] != false;
        _tpMargin = tpm['margin'] == true;
        _tpMaxPct = ((tpm['maxPct'] as num?)?.toDouble() ?? 500)
            .clamp(1.0, 1000000.0)
            .toDouble();
        _tpMaxRp = ((tpm['maxRp'] as num?)?.toDouble() ?? 100000)
            .clamp(100.0, 1000000000000.0)
            .toDouble();
        final tv = tpm['v'];
        if (tv is String && tv.isNotEmpty) {
          _tp.text = _tpPct ? tv : rpGroup(tv);
        }
      }
      _sugOpen = m['sugOpen'] != false;
      _prefsLoaded = true;
      _restoreCat();
    });
  }

  void _restoreCat() {
    if (_cat != null || !_prefsLoaded || !_db.ready) return;
    final pk = _pk;
    if (pk == null) return;
    final k = (_prefs['cats'] as Map?)?[pk];
    if (k is! String) return;
    _cat = _db.byKey(k);
    _syncGmv();
  }

  void _savePrefs() {
    if (!_prefsLoaded) return;
    final sells = Map<String, dynamic>.from(
      (_prefs['sells'] as Map?) ?? const {},
    );
    final cats = Map<String, dynamic>.from(
      (_prefs['cats'] as Map?) ?? const {},
    );
    final autos = Map<String, dynamic>.from(
      (_prefs['autos'] as Map?) ?? const {},
    );
    final pk = _pk;
    if (pk != null) {
      if (_sellAuto) {
        autos[pk] = _autoTier;
      } else {
        autos.remove(pk);
      }
    }
    if (pk != null) {
      if (_cat != null) {
        cats[pk] = _cat!.key;
      } else {
        cats.remove(pk);
      }
    }
    if (pk != null) {
      if (_sell.text.isNotEmpty) {
        sells[pk] = rpDigits(_sell.text);
      } else {
        sells.remove(pk);
      }
    }
    while (sells.length > 500) {
      sells.remove(sells.keys.first);
    }
    while (cats.length > 500) {
      cats.remove(cats.keys.first);
    }
    while (autos.length > 500) {
      autos.remove(autos.keys.first);
    }
    _prefs = {
      'mall': _mall,
      'gmv': _gmv,
      'sapTier': _sapTier,
      'shipOn': _shipOn,
      'shipSvc': _shipSvc,
      'shipFrom': _shipFrom,
      'shipW': _shipW,
      'pph': _pph,
      'aff': _aff.text,
      'modal': rpDigits(_modal.text),
      'extra': rpDigits(_extra.text),
      'recent': _recent,
      'custom': [for (final f in _customs) f.toJson()],
      'opts': [for (final o in _opts) o.name],
      'cats': cats,
      'sells': sells,
      'autos': autos,
      'sugOpen': _sugOpen,
      'tp': {
        'pct': _tpPct,
        'margin': _tpMargin,
        'maxPct': _tpMaxPct,
        'maxRp': _tpMaxRp,
        'v': _tpPct ? _tp.text : rpDigits(_tp.text),
      },
    };
    unawaited(
      _emb
          ? CmpStore.tulisBrand(widget.embed!.id, _prefs)
          : _KalkFiles.writePrefs(_prefs),
    );
  }

  /// Auto-simpan (tertunda 0,5 dtk): modal, harga jual, biaya lain, affiliasi, pilihan biaya.
  void _autoSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      _savePrefs();
    });
  }

  /// Biaya proses pesanan SELALU mengikuti data biaya tertanam (sheet "biaya progam");
  /// user tidak bisa mengubahnya.
  TtFeeRate? get _procRate => _db.opt.proses;

  String get _procText {
    final pr = _db.opt.proses, mf = _db.opt.mallFee;
    final parts = <String>[
      if (pr != null && pr.flat > 0) _rp(pr.flat).replaceFirst('Rp', 'Rp '),
      if (_mall && mf != null && mf.pct > 0) _fmtPct(mf.pct),
    ];
    return parts.isEmpty ? 'Rp 0' : parts.join(' + ');
  }

  /// Komisi afiliasi yang dipakai hitungan. Bila Program SAP aktif, komisi dibatasi ke
  /// rentang SAP kategori (kolom kosong = batas bawah).
  double get _effAff {
    final typed = _pctIn(_aff.text);
    final s = _cat?.sap;
    if (_opts.contains(TtOpt.sap) && s != null) {
      final v = _aff.text.trim().isEmpty ? s.low : typed;
      return v.clamp(s.low, s.high).toDouble();
    }
    return typed;
  }

  // ---------- ongkir ditanggung seller (layanan × asal × berat) ----------
  TtShipTable? get _shipTable {
    if (_db.ship.isEmpty) return null;
    return _db.ship[_shipSvc.clamp(0, _db.ship.length - 1).toInt()];
  }

  String? get _shipOrigin {
    final t = _shipTable;
    if (t == null) return null;
    final f = _shipFrom;
    return (f != null && t.rows.containsKey(f)) ? f : t.origins.first;
  }

  int get _shipWeightIdx {
    final t = _shipTable, from = _shipOrigin;
    if (t == null || from == null) return 0;
    return _shipW.clamp(0, t.rows[from]!.length - 1).toInt();
  }

  double? get _shipValue {
    final t = _shipTable, from = _shipOrigin;
    if (t == null || from == null) return null;
    return t.rows[from]![_shipWeightIdx];
  }

  TtFeeRate? get _shipRate {
    final v = _shipValue;
    return (_shipOn && v != null) ? TtFeeRate(0, flat: v) : null;
  }

  String get _shipNote {
    final t = _shipTable, from = _shipOrigin;
    if (t == null || from == null) return '';
    return '${t.title} · dari $from · ${t.weights[_shipWeightIdx]} · tarif tetap per paket';
  }

  void _set(VoidCallback f) {
    setState(f);
    _savePrefs();
  }

  void _toggleOpt(TtOpt o, bool v) => _set(() {
    if (v) {
      _opts.add(o);
      // GXP dan GXP Super saling menggantikan (pilih salah satu)
      if (o == TtOpt.gxp) _opts.remove(TtOpt.gxpSuper);
      if (o == TtOpt.gxpSuper) _opts.remove(TtOpt.gxp);
    } else {
      _opts.remove(o);
      // mode GMV Max "sudah bergabung GXP" tidak berlaku tanpa GXP
      if ((o == TtOpt.gxp || o == TtOpt.gxpSuper) &&
          !_opts.contains(TtOpt.gxp) &&
          !_opts.contains(TtOpt.gxpSuper) &&
          _gmv >= 0 &&
          _kGmvModes[_gmv].needsGxp) {
        _gmv = -1;
      }
    }
  });

  /// Pilih mode diskon GMV Max (ketuk lagi untuk mematikan). Mode "sudah bergabung GXP"
  /// otomatis mengaktifkan GXP bila belum ada GXP / GXP Super, supaya biayanya ikut dihitung.
  void _pickGmv(int i) => _set(() {
    if (_gmv == i) {
      _gmv = -1;
      return;
    }
    _gmv = i;
    if (_kGmvModes[i].needsGxp &&
        !_opts.contains(TtOpt.gxp) &&
        !_opts.contains(TtOpt.gxpSuper)) {
      final c = _cat;
      if (c?.gxp != null) {
        _opts.add(TtOpt.gxp);
      } else if (c?.gxpSuper != null) {
        _opts.add(TtOpt.gxpSuper);
      }
    }
  });

  /// Mode GMV Max "sudah bergabung GXP" dimatikan bila kategori tidak punya GXP / GXP Super.
  void _syncGmv() {
    final c = _cat;
    if (c != null &&
        _gmv >= 0 &&
        _kGmvModes[_gmv].needsGxp &&
        c.gxp == null &&
        c.gxpSuper == null) {
      _gmv = -1;
    }
  }

  /// Ganti status toko (Reguler / Mall). Semua kategori punya tarif untuk keduanya,
  /// jadi kategori yang dipilih tetap dipakai.
  void _setMall(bool m) {
    if (m == _mall) return;
    _set(() => _mall = m);
  }

  _Cfg get _cfg => _Cfg(
    cat: _cat,
    procRate: _procRate,
    affPct: _effAff,
    mall: _mall,
    gmv: _gmv,
    opts: _opts,
    sapTier: _sapTier,
    ship: _shipRate,
    shipNote: _shipNote,
    pph: _pph,
    platform: [
      for (final f in _customs)
        if (!f.seller && f.on) f,
    ],
    seller: [
      for (final f in _customs)
        if (f.seller && f.on) f,
    ],
  );

  // ---------- potongan kecil ----------
  /// Label kategori terpilih untuk saran harga coret.
  String? _labelCoret() {
    return _cat?.path.join(' › ');
  }

  Widget _sec(String n, String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          child: Text(
            n,
            style: TextStyle(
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
        if (trailing != null) trailing,
      ],
    ),
  );

  Widget _choice(String t, bool sel, VoidCallback f) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: f,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: sel ? accent : cSurface2,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        t,
        style: TextStyle(
          fontSize: 12.5,
          color: sel ? Colors.white : cText,
          fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
    ),
  );

  Widget _field(
    String label,
    TextEditingController c, {
    String? prefix,
    String? suffix,
    String? hint,
    bool decimal = false,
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
          onChanged: (_) {
            onEdit?.call();
            setState(() {});
          },
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          inputFormatters: (!decimal && prefix == 'Rp ' && !_emb)
              ? const [RpFormatter()]
              : [
                  FilteringTextInputFormatter.allow(
                    RegExp(decimal ? r'[0-9.,]' : r'[0-9]'),
                  ),
                ],
          style: TextStyle(fontSize: 14, color: cText),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: cSurface2,
            prefixText: prefix,
            suffixText: suffix,
            hintText: hint,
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

  /// Kolom hanya-baca (terkunci) — nilai dari Google Sheet, tidak bisa diketik.
  Widget _lockedField(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: cSub),
      ),
      const SizedBox(height: 4),
      MouseRegion(
        cursor: SystemMouseCursors.forbidden,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: cSurface2,
            border: Border.all(color: Colors.transparent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: cSub),
                ),
              ),
              Icon(CupertinoIcons.lock_fill, size: 14, color: cMute),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _hint(String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            t,
            style: TextStyle(fontSize: 11, height: 1.25, color: cMute),
          ),
        ),
        if (trailing != null) trailing,
      ],
    ),
  );

  Widget _line(
    String k,
    String v, {
    String? sub,
    Color? color,
    bool bold = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(k, style: TextStyle(fontSize: 13, color: cSub)),
              if (sub != null)
                Text(
                  sub,
                  style: TextStyle(fontSize: 11.5, color: cMute, height: 1.25),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          v,
          style: TextStyle(
            fontSize: bold ? 16 : 13.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color ?? cText,
          ),
        ),
      ],
    ),
  );

  // ---------- 1. kategori & admin ----------
  // ---------- daftar kategori: baris, terakhir dipakai, saran ----------
  /// Chip nominal biaya sesuai status toko (gaya baru: label abu-abu + nilai tebal).
  /// Reguler → "Reguler · Komisi 9,25%"; Mall → "Mall · Komisi 10%". Ikut menampilkan
  /// komisi dinamis dan diskon GMV Max. [detail] (kartu kategori terpilih) menambah
  /// maksimal komisi dinamis, GXP dan SAP.
  List<Widget> _statusChips(TtFeeCategory c, {bool detail = false}) {
    Widget chip(String label, String value) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isDark ? cSurface2 : Colors.white,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: label,
              style: TextStyle(fontSize: 11, color: cSub),
            ),
            if (value.isNotEmpty)
              TextSpan(
                text: ' $value',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: cText,
                ),
              ),
          ],
        ),
      ),
    );

    final base = c.baseFor(_mall);
    final eff = c.commissionFor(_mall, _gmv);
    final dyn = c.dyn;
    return [
      chip('${_mall ? 'Mall' : 'Reguler'} · Komisi', _fmtPct(eff)),
      if (_gmv >= 0 && base - eff > 0)
        chip('Diskon GMV Max', '−${_fmtPct(base - eff)}'),
      if (dyn != null)
        chip(
          'Dinamis',
          '${_fmtPct(dyn.pct)}'
          '${(detail && dyn.cap != null) ? ' · maks ${_rp(dyn.cap!)}' : ''}',
        ),
      if (detail) ...[
        if (c.gxp != null) chip('GXP', _fmtPct(c.gxp!)),
        if (c.gxpSuper != null) chip('GXP Super', _fmtPct(c.gxpSuper!.pct)),
        if (c.sap != null)
          chip('SAP afiliasi', '${_fmtPct(c.sap!.low)}–${_fmtPct(c.sap!.high)}'),
      ],
    ];
  }

  void _pickCat(TtFeeCategory c) {
    _q.clear();
    _qFocus.unfocus();
    _recent
      ..remove(c.key)
      ..insert(0, c.key);
    while (_recent.length > 8) {
      _recent.removeLast();
    }
    _set(() {
      _cat = c;
      _syncGmv();
    });
  }

  /// Lingkaran penanda di kanan kartu kategori: terisi + centang = terpilih.
  Widget _catCheck(bool on) => Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: on ? _kCatTone : Colors.transparent,
      shape: BoxShape.circle,
      border: on
          ? null
          : Border.all(color: _kCatTone.withValues(alpha: 0.4), width: 1.5),
    ),
    child: on ? const Icon(Icons.check, size: 14, color: Colors.white) : null,
  );

  Widget _catRow(TtFeeCategory c) {
    final sub = c.group;
    final chips = _statusChips(c);
    return Container(
      decoration: BoxDecoration(
        color: _kCatTone.withValues(alpha: isDark ? 0.14 : 0.07),
        border: Border.all(color: _kCatTone.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _pickCat(c),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: cText,
                        ),
                      ),
                      if (sub.isNotEmpty)
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: cSub),
                        ),
                      if (chips.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: chips,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _catCheck(false),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _catList(List<TtFeeCategory> list, {String? empty}) => list.isEmpty
      ? Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cSurface,
            border: Border.all(color: cLine),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            empty ?? 'Tidak ada data.',
            style: TextStyle(fontSize: 12.5, color: cSub),
          ),
        )
      : ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _catRow(list[i]),
          ),
        );

  /// Isi area di bawah kolom pencarian saat belum mengetik: kategori terakhir
  /// dipakai, saran kategori, dan penjelajah kategori utama.
  List<Widget> _catSuggestions() {
    final recents = [
      for (final k in _recent)
        if (_db.byKey(k) != null) _db.byKey(k)!,
    ];
    final suggest = <TtFeeCategory>[];
    if (recents.length < 3) {
      for (final kw in const [
        'hijab',
        'makeup',
        'skincare',
        'parfum',
        'celana',
        'kemeja',
        'headphone',
        'charger',
      ]) {
        final r = _db.search(kw, limit: 1);
        if (r.isNotEmpty &&
            !recents.contains(r.first) &&
            !suggest.contains(r.first)) {
          suggest.add(r.first);
        }
        if (suggest.length >= 5) break;
      }
    }
    final groups = _db.topGroups(limit: 16);

    Widget label(String t, {Widget? trailing, IconData? icon}) =>
        _catLabel(t, icon: icon, trailing: trailing);

    Widget tag(String g) => InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        setState(() {
          _q.text = g;
          _q.selection = TextSelection.collapsed(offset: g.length);
        });
        _qFocus.requestFocus();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: cSurface2,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(g, style: TextStyle(fontSize: 12, color: cText)),
      ),
    );

    return [
      if (recents.isNotEmpty) ...[
        label(
          'Terakhir dipakai',
          icon: CupertinoIcons.clock,
          trailing: InkWell(
            onTap: () => _set(_recent.clear),
            child: Text(
              'Hapus',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
          ),
        ),
        _catList(recents),
      ],
      if (suggest.isNotEmpty) ...[
        label('Saran kategori', icon: CupertinoIcons.lightbulb),
        _catList(suggest),
      ],
      if (groups.isNotEmpty) ...[
        label('Jelajahi kategori', icon: CupertinoIcons.square_grid_2x2),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final g in groups) tag(g)],
        ),
      ],
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          'Tips pencarian: ketik nama kategori, mis. '
          '"Hijab", "Skincare", atau "Charger".',
          style: TextStyle(fontSize: 11.5, color: cMute),
        ),
      ),
    ];
  }

  /// Judul bagian di daftar kategori (tebal & jelas).
  Widget _catLabel(String t, {IconData? icon, Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: accent),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            t,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              color: cText,
            ),
          ),
        ),
        if (trailing != null) trailing,
      ],
    ),
  );

  Widget _catSearchField() => SizedBox(
    height: 38,
    child: TextField(
      controller: _q,
      focusNode: _qFocus,
      onChanged: (_) => setState(() {}),
      style: TextStyle(fontSize: 13.5, color: cText),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: cSurface2,
        hintText: _cat == null
            ? 'Cari kategori, mis. Hijab, Skincare, Charger'
            : 'Ganti kategori',
        hintStyle: TextStyle(fontSize: 13, color: cMute),
        prefixIcon: Icon(CupertinoIcons.search, size: 16, color: cSub),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
        suffixIcon: _q.text.isEmpty
            ? null
            : IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 16, color: cSub),
                onPressed: () => setState(_q.clear),
              ),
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
  );

  Widget _selectedCatCard(TtFeeCategory cat) {
    final chips = _statusChips(cat, detail: true);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: _kCatTone.withValues(alpha: isDark ? 0.16 : 0.10),
        border: Border.all(color: _kCatTone.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(12),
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
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: cText,
                  ),
                ),
                if (cat.group.isNotEmpty)
                  Text(
                    cat.group,
                    style: TextStyle(fontSize: 11.5, color: cSub),
                  ),
                if (chips.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, runSpacing: 4, children: chips),
                  ),
              ],
            ),
          ),
          // Centang = kategori terpilih; ketuk untuk melepas dan mencari kategori lain.
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Tooltip(
              message: 'Hapus pilihan',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _set(() => _cat = null);
                  _qFocus.requestFocus();
                },
                child: _catCheck(true),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pengganti ruang kosong di bawah kategori terpilih: kategori terakhir dipakai
  /// dan kategori serupa (kelompok yang sama), supaya ganti kategori cukup 1 klik.
  List<Widget> _quickSwitch(TtFeeCategory cat) {
    final out = <Widget>[];
    final used = <String>{cat.key};
    final recents = <TtFeeCategory>[
      for (final k in _recent)
        if (k != cat.key && _db.byKey(k) != null) _db.byKey(k)!,
    ].take(5).toList();
    used.addAll(recents.map((e) => e.key));
    if (recents.isNotEmpty) {
      out.add(
        _catLabel(
          'Terakhir dipakai',
          icon: CupertinoIcons.clock,
          trailing: InkWell(
            onTap: () => _set(_recent.clear),
            child: Text(
              'Hapus',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
          ),
        ),
      );
      out.add(_catList(recents));
    }
    final top = cat.top;
    final similar = <TtFeeCategory>[
      if (top.isNotEmpty)
        for (final c in _db.categories)
          if (!used.contains(c.key) && c.top == top) c,
    ].take(8).toList();
    if (similar.isNotEmpty) {
      out.add(
        _catLabel(
          'Kategori serupa · $top',
          icon: CupertinoIcons.square_grid_2x2,
        ),
      );
      out.add(_catList(similar));
    }
    if (out.isEmpty) out.addAll(_catSuggestions());
    return out;
  }

  Widget _catBlock({bool cari = true, bool daftar = true}) {
    if (!daftar) return _catSearchField();
    if (!_db.ready) {
      if (_db.loading) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Text(
                'Memuat data biaya admin…',
                style: TextStyle(fontSize: 12.5, color: cSub),
              ),
            ],
          ),
        );
      }
      return Row(
        children: [
          Expanded(
            child: Text(
              _db.error ?? 'Data biaya admin belum dimuat.',
              style: TextStyle(fontSize: 12.5, color: cSub, height: 1.35),
            ),
          ),
          TextButton(onPressed: _db.refresh, child: const Text('Coba lagi')),
        ],
      );
    }

    final cat = _cat;
    final q = _q.text.trim();
    final children = <Widget>[
      if (cari) ...[_catSearchField(), const SizedBox(height: 10)],
    ];

    if (q.isNotEmpty) {
      children.add(
        _catList(
          _db.search(q),
          empty: 'Kategori tidak ditemukan. Coba kata kunci lain.',
        ),
      );
    } else if (cat != null) {
      children.add(_selectedCatCard(cat));
      children.addAll(_quickSwitch(cat));
    } else {
      children.addAll(_catSuggestions());
    }

    children.add(
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          'Data biaya bawaan aplikasi · ${_db.categories.length} kategori',
          style: TextStyle(fontSize: 11, color: cMute),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  // ---------- 2. program & biaya tambahan (tombol dengan rincian) ----------
  String _rateSub(TtFeeRate r) {
    if (r.pct == 0 && r.flat > 0) return _rp(r.flat);
    final p = _fmtPct(r.pct);
    return r.cap == null ? p : '$p • maks ${_rp(r.cap!)}';
  }

  Widget _tile({
    required String title,
    required String sub,
    required bool on,
    double? amount,
    VoidCallback? onTap,
    Color tone = _kTtPink,
    String? amountText,
    _TileTip? tip,
  }) {
    final tile = Opacity(
      opacity: onTap != null ? 1 : 0.5,
      child: Material(
        color: on ? tone.withValues(alpha: 0.08) : cSurface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: on ? tone.withValues(alpha: 0.55) : Colors.transparent,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                on
                    ? Icon(
                        CupertinoIcons.checkmark_alt_circle_fill,
                        size: 20,
                        color: tone,
                      )
                    : Icon(CupertinoIcons.circle, size: 20, color: cMute),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: cText,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.25,
                          color: on ? tone : cSub,
                        ),
                      ),
                    ],
                  ),
                ),
                if (on && (amount != null || amountText != null))
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(
                      amountText ?? '-${_rp(amount!)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: tone,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (tip == null) return tile;
    return _IosTip(
      title: title,
      subtitle: tip.group,
      sections: [
        MapEntry('Apa ini?', tip.what),
        MapEntry('Pilih jika', tip.when),
      ],
      rowsTitle: 'DATA SAAT INI',
      rows: tip.rows,
      message: 'Ketentuan program bisa berubah. Cek informasi terbaru di Seller Center TikTok Shop.',
      delay: const Duration(milliseconds: 450),
      child: tile,
    );
  }

  /// Isi tooltip tiap program (muncul saat kursor diarahkan / ditekan lama).
  _TileTip _tipOf(
    String key, {
    TtFeeRate? r,
    String group = 'Program Opsional',
  }) {
    final t = _kTipTexts[key]!;
    return _TileTip(group, t.$1, t.$2, [
      if (_cat != null) MapEntry('Kategori Aktif', _cat!.name),
      if (r != null) MapEntry('Tarif', _rateSub(r)),
    ]);
  }

  /// Tombol disusun 2 kolom; bila jumlahnya ganjil, yang terakhir selebar penuh.
  Widget _grid(List<Widget> t) {
    final rows = <Widget>[];
    for (var i = 0; i < t.length; i += 2) {
      final single = i == t.length - 1;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: t[i]),
              if (!single) ...[
                const SizedBox(width: 8),
                Expanded(child: t[i + 1]),
              ],
            ],
          ),
        ),
      );
      if (i + 2 < t.length) rows.add(const SizedBox(height: 8));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _cap(String t, {bool first = false, Widget? trailing}) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 12, bottom: 6),
    child: Row(
      children: [
        Text(
          t.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            letterSpacing: 0.5,
            fontWeight: FontWeight.w700,
            color: cMute,
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 2), trailing],
      ],
    ),
  );

  Widget _programGrid(double sell, double price) {
    final cat = _cat;
    double? amt(TtFeeRate? r) => (r == null || sell <= 0) ? null : r.of(sell);

    // --- Diskon komisi GMV Max: 5 mode, pilih salah satu (ketuk lagi = mati) ---
    final hasGxp = cat != null && (cat.gxp != null || cat.gxpSuper != null);
    Widget gmvTile(int i) {
      final m = _kGmvModes[i];
      var enabled = cat != null;
      String sub;
      String? saveText;
      if (cat == null) {
        sub = 'Pilih kategori dulu';
      } else {
        final base = cat.baseFor(_mall);
        final eff = cat.commissionFor(_mall, i);
        final disc = base - eff;
        if (m.needsGxp && !hasGxp) {
          enabled = false;
          sub = '${m.sub}\nKategori ini tidak ikut GXP';
        } else {
          sub = '${m.sub}\nDiskon −${_fmtPct(disc)} → komisi ${_fmtPct(eff)}';
        }
        if (sell > 0 && disc > 0) {
          saveText =
              '+${_rp(_rnd(sell * base / 100) - _rnd(sell * eff / 100))}';
        }
      }
      return _tile(
        title: m.title,
        sub: sub,
        on: _gmv == i,
        amountText: saveText,
        tone: _kTtCyan,
        tip: _tipOf('gmv', group: 'Diskon Komisi Platform'),
        onTap: enabled ? () => _pickGmv(i) : null,
      );
    }

    // --- Program opsional ---
    Widget optTile(TtOpt o) {
      final r = _optRate(o, cat, _sapTier);
      final on = _opts.contains(o) && r != null;
      final byCat =
          o == TtOpt.gxp || o == TtOpt.gxpSuper || o == TtOpt.sap;
      String sub;
      if (r == null) {
        sub = !byCat
            ? 'Tarif tidak ada di data biaya'
            : (cat == null
                  ? 'Pilih kategori dulu'
                  : 'Tidak tersedia untuk kategori ini');
      } else if (o == TtOpt.sap) {
        final s = cat!.sap!;
        final ti = _sapTier.clamp(0, _kSapTiers.length - 1).toInt();
        sub =
            '${_rateSub(r)} · ${_kSapTiers[ti].title}\n'
            'Komisi afiliasi ${_fmtPct(s.low)}–${_fmtPct(s.high)}';
      } else {
        sub = _rateSub(r);
      }
      return _tile(
        title: o.title,
        sub: sub,
        on: on,
        amount: amt(r),
        tip: _tipOf(o.name, r: r),
        onTap: r == null ? null : () => _toggleOpt(o, !on),
      );
    }

    // --- pilihan tingkat SAP (muncul saat Program SAP aktif) ---
    Widget sapTierBox() {
      final s = cat?.sap;
      if (!_opts.contains(TtOpt.sap) || s == null) {
        return const SizedBox.shrink();
      }
      final i = _sapTier.clamp(0, _kSapTiers.length - 1).toInt();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SegControl(
              labels: [for (final t in _kSapTiers) t.title],
              index: i,
              onChanged: (v) => _set(() => _sapTier = v),
            ),
            _hint(
              '${_kSapTiers[i].range} · biaya layanan ${_fmtPct(s.tiers[i])}\n'
              'Komisi afiliasi wajib ${_fmtPct(s.low)}–${_fmtPct(s.high)} '
              '(isi di kolom Affiliasi; kosong = batas bawah)',
            ),
          ],
        ),
      );
    }

    // --- Ongkir ditanggung seller: layanan × asal pengiriman × berat paket ---
    Widget shipBlock() {
      final t = _shipTable;
      final v = _shipValue;
      final rate = _shipRate;
      final tile = _tile(
        title: 'Ongkir ditanggung seller',
        sub: t == null
            ? 'Tarif ongkir tidak ada di data biaya'
            : !_shipOn
            ? 'Pilih layanan, asal & berat paket'
            : (v == null
                  ? 'Tarif tidak tersedia untuk pilihan ini'
                  : '${t.title} · ${_rp(v)} per paket'),
        on: _shipOn && v != null,
        amount: rate?.of(sell),
        tone: _kTtCyan,
        tip: _tipOf('ship', group: 'Pengiriman'),
        onTap: t == null ? null : () => _set(() => _shipOn = !_shipOn),
      );
      if (!_shipOn || t == null) return tile;
      final from = _shipOrigin!;
      final row = t.rows[from]!;
      final svcIdx = _db.ship.indexOf(t);

      Widget group(String label, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11.5, color: cSub)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 6, children: chips),
          ],
        ),
      );

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tile,
          group('Layanan', [
            for (var i = 0; i < _db.ship.length; i++)
              _choice(
                _db.ship[i].title,
                i == svcIdx,
                () => _set(() => _shipSvc = i),
              ),
          ]),
          group('Asal pengiriman', [
            for (final o in t.origins)
              _choice(o, o == from, () => _set(() => _shipFrom = o)),
          ]),
          group('Berat paket', [
            for (var i = 0; i < t.weights.length; i++)
              Opacity(
                opacity: row[i] == null ? 0.4 : 1,
                child: IgnorePointer(
                  ignoring: row[i] == null,
                  child: _choice(
                    t.weights[i],
                    i == _shipWeightIdx,
                    () => _set(() => _shipW = i),
                  ),
                ),
              ),
          ]),
          _hint(
            'Tarif per paket dari sheet ongkir (Zona B). Ongkir ini hanya '
            'dihitung bila ditanggung seller.',
          ),
        ],
      );
    }

    // --- Pajak ---
    final pph = _db.opt.pph22;
    final pajak = _tile(
      title: 'Pajak PPh 22',
      sub: pph == null
          ? 'Tarif tidak ada di data biaya'
          : '${_rateSub(pph)} dari harga jual',
      on: _pph,
      amount: amt(pph),
      tip: _tipOf('pph', r: pph, group: 'Pajak'),
      onTap: (pph == null && !_pph) ? null : () => _set(() => _pph = !_pph),
      tone: _kPphRed,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cap(
          'Diskon komisi GMV Max',
          first: true,
          trailing: const _IosTip(
            title: 'Diskon komisi GMV Max',
            message:
                'Pilih salah satu dari 5 mode. Persentase pengeluaran GMV Max '
                'terhadap GMV dan status Growth Xtra (GXP) menentukan diskon yang '
                'mengurangi komisi platform (Reguler atau Mall) kategori ini. '
                'Mode "sudah bergabung GXP" otomatis menyalakan GXP.',
          ),
        ),
        _grid([for (var i = 0; i < _kGmvModes.length; i++) gmvTile(i)]),
        _cap('Program opsional'),
        _grid([for (final o in TtOpt.values) optTile(o)]),
        sapTierBox(),
        _cap('Ongkir'),
        shipBlock(),
        _cap('Pajak'),
        _grid([pajak]),
        _customSection(sell, price),
      ],
    );
  }

  // ---------- biaya tambahan kustom (tab: platform / seller) ----------
  String _customSub(TtCustomFee f) {
    if (!f.pct) return _rp(f.value);
    final p = _fmtPct(f.value);
    return f.cap == null ? p : '$p • maks ${_rp(f.cap!)}';
  }

  Widget _customSection(double net, double price) {
    final seller = _customSeller;
    final tone = seller ? accent : _kPlatformOrange;
    final items = [
      for (final f in _customs)
        if (f.seller == seller) f,
    ];

    Widget item(TtCustomFee f) {
      final base = seller ? price : net;
      final amt = base > 0 ? min(f.rate.of(base), base) : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: f.on ? tone.withValues(alpha: 0.08) : cSurface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: f.on ? tone.withValues(alpha: 0.55) : Colors.transparent,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _set(() => f.on = !f.on),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
              child: Row(
                children: [
                  f.on
                      ? Icon(
                          CupertinoIcons.checkmark_alt_circle_fill,
                          size: 20,
                          color: tone,
                        )
                      : Icon(CupertinoIcons.circle, size: 20, color: cMute),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: cText,
                            ),
                          ),
                          Text(
                            _customSub(f),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: f.on ? tone : cSub,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (f.on && amt != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 2),
                      child: Text(
                        '-${_rp(amt)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: tone,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Ubah',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    icon: Icon(CupertinoIcons.pencil, size: 16, color: cSub),
                    onPressed: () => _editCustom(base: base, f: f),
                  ),
                  IconButton(
                    tooltip: 'Hapus',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    icon: Icon(CupertinoIcons.trash, size: 16, color: cSub),
                    onPressed: () =>
                        _set(() => _customs.removeWhere((e) => e.id == f.id)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cap('Biaya tambahan'),
        _SegControl(
          labels: const ['Biaya platform', 'Biaya seller'],
          colors: [_kPlatformOrange, accent],
          index: seller ? 1 : 0,
          onChanged: (i) => setState(() => _customSeller = i == 1),
        ),
        Container(
          margin: const EdgeInsets.only(top: 8, bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: seller ? 'Biaya seller · ' : 'Biaya platform · ',
                  style: TextStyle(fontWeight: FontWeight.w700, color: tone),
                ),
                TextSpan(
                  text: seller
                      ? 'Voucher, subsidi, atau diskon dari seller. Masuk ke '
                            '"Voucher & Subsidi" dan mengurangi harga jual.'
                      : 'Biaya dari platform di luar daftar di atas. Masuk ke '
                            '"Biaya Promosi" dan dihitung dari harga setelah diskon seller.',
                ),
              ],
            ),
            style: TextStyle(fontSize: 11.5, height: 1.35, color: cSub),
          ),
        ),
        for (final f in items) item(f),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _editCustom(base: seller ? price : net),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: tone.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.add_circled, size: 16, color: tone),
                const SizedBox(width: 6),
                Text(
                  'Tambah biaya ${seller ? 'seller' : 'platform'}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: tone,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Buka popup terpisah untuk tambah / ubah biaya kustom. Biaya platform dan
  /// biaya seller punya halaman sendiri (tanpa pilihan kelompok) agar tidak tertukar.
  Future<void> _editCustom({required double base, TtCustomFee? f}) async {
    final seller = f?.seller ?? _customSeller;
    final res = await showDialog<TtCustomFee>(
      context: context,
      useRootNavigator: true,
      barrierColor: const Color(0x59000000),
      builder: (_) => _CustomFeePage(seller: seller, base: base, fee: f),
    );
    if (res == null || !mounted) return;
    _set(() {
      final i = _customs.indexWhere((e) => e.id == res.id);
      if (i >= 0) {
        _customs[i] = res;
      } else {
        _customs.add(res);
      }
      _customSeller = res.seller;
    });
  }

  // ---------- rincian penghasilan (kartu per bagian, gaya aplikasi iOS) ----------
  Widget _breakdownCard({
    required double sell,
    required double net,
    required List<TtFeeLine> discLines,
    required List<TtFeeLine> lines,
    required double extra,
    required double modal,
    required double profit,
    required Color profitColor,
    required Color good,
    required Color bad,
  }) {
    final fees = _sumFees(lines);
    final cut = fees + extra;
    final disc = _sumFees(discLines);
    final income = net - cut; // dana yang diterima seller (sebelum modal)

    String sp(num v) => _rp(v).replaceFirst('Rp', 'Rp ');
    final base = net > 0 ? net : sell;
    String pctOf(double v) => _fmtPct(v * 100 / base);
    const modalName = 'modal';

    const order = [_gPlatform, _gPromo, _gLayanan, _gShip, _gPajak];
    final groups = <String, List<TtFeeLine>>{};
    for (final l in lines) {
      (groups[l.group] ??= []).add(l);
    }
    final names = [
      ...order.where(groups.containsKey),
      ...groups.keys.where((k) => !order.contains(k)),
    ];

    // Tiap bagian hanya berupa kolom; pembungkus kartu SATU saja ada di return paling bawah,
    // jadi seluruh rincian penghasilan menyatu dalam satu kartu.
    Widget box(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );

    Widget line() => Divider(height: 1, thickness: 1, color: cLine);

    /// Baris judul kartu: nama bagian (kiri) + total (kanan).
    Widget head(
      String t,
      String v, {
      Color? color,
      Color? bg,
      Color? labelColor,
    }) => Container(
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              t,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: labelColor ?? color ?? cText,
              ),
            ),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: color ?? cText,
            ),
          ),
        ],
      ),
    );

    /// Baris isi: nama + tarif kecil + ikon bantuan (ⓘ → penjelasan) | nominal.
    Widget row(
      String k,
      String v, {
      String? tag,
      String? help,
      String? helpTitle,
      String? helpSub,
      List<MapEntry<String, String>>? details,
      Color? helpColor,
      Color? vColor,
      bool bold = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              children: [
                Text(
                  k,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                    color: bold ? cText : cSub,
                  ),
                ),
                if (tag != null)
                  Text(
                    tag.startsWith('Rp') ? tag.replaceFirst('Rp', 'Rp ') : tag,
                    style: TextStyle(fontSize: 11.5, color: cMute),
                  ),
                if (help != null)
                  _IosTip(
                    title: helpTitle ?? k,
                    message: help,
                    subtitle: helpSub ?? 'Rincian Penghasilan',
                    rows: details ?? [MapEntry('Nominal', v)],
                    icon: CupertinoIcons.question_circle,
                    size: 15,
                    pad: 3,
                    color: helpColor ?? _kTtPink, // ikon ? mengikuti warna platform
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            v,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: vColor ?? (bold ? cText : cSub),
            ),
          ),
        ],
      ),
    );

    Widget feeRow(TtFeeLine l) {
      final r = l.rate;
      return row(
        l.label,
        '-${sp(l.amount)}',
        tag: l.tag,
        helpSub: l.group,
        details: [
          if (_cat != null) MapEntry('Kategori Aktif', _cat!.name),
          MapEntry('Program Aktif', l.label),
          if (r != null && r.pct > 0) MapEntry('Persentase', _fmtPct(r.pct)),
          if (r != null && r.flat > 0) MapEntry('Biaya Tetap', sp(r.flat)),
          if (r?.cap != null) MapEntry('Batas Maksimal', sp(r!.cap!)),
          MapEntry('Perhitungan', sp(l.amount)),
        ],
        help: '${l.note ?? ''} (${pctOf(l.amount)} dari harga jual).',
      );
    }

    List<Widget> rows(List<Widget> r) => [
      for (final w in r) ...[line(), w],
    ];

    // ----- kartu paling atas: dana akan diterima -----
    final profitPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: profitColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        profit >= 0 ? 'Profit +${sp(profit)}' : 'Rugi ${sp(profit)}',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: profitColor,
        ),
      ),
    );

    final top = box([
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'DANA AKAN DITERIMA',
              style: TextStyle(fontSize: 11, letterSpacing: 0.4, color: cSub),
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      sp(income),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: cText,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                profitPill,
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Estimasi dana masuk seller setelah potongan platform',
              style: TextStyle(fontSize: 11.5, color: cSub),
            ),
          ],
        ),
      ),
    ]);

    // ----- total pesanan -----
    final orderBox = box([
      head('Total Pesanan', sp(net)),
      line(),
      Container(
        margin: const EdgeInsets.fromLTRB(10, 8, 10, 2),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: isDark ? 0.16 : 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: Color(0xFFFF9800),
                shape: BoxShape.circle,
              ),
              child: const Text(
                '!',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Hasil kalkulasi mengikuti ketentuan biaya platform yang berlaku, dan '
                'kebijakan tersebut dapat berubah sewaktu-waktu. Pastikan data tarif '
                'selalu diperbarui.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: isDark
                      ? Colors.orange.shade200
                      : const Color(0xFF7A4A12),
                ),
              ),
            ),
          ],
        ),
      ),
      row('Harga Jual Pembeli', sp(sell), bold: true),
      if (disc > 0)
        ...rows([row('Harga Setelah Diskon Seller', sp(net), bold: true)]),
    ]);

    // ----- voucher & subsidi (biaya seller: mengurangi harga jual) -----
    final discBox = discLines.isEmpty
        ? const SizedBox.shrink()
        : box([
            head(
              'Voucher & Subsidi',
              '-${sp(disc)}',
              color: bad,
              labelColor: cText,
            ),
            ...rows([
              for (final l in discLines)
                row(
                  l.label,
                  '-${sp(l.amount)}',
                  tag: l.tag,
                  help:
                      '${l.note ?? ''}\n\nNominal: -${sp(l.amount)} '
                      '(${_fmtPct(l.amount * 100 / sell)} dari harga jual).',
                ),
            ]),
          ]);

    // ----- kartu biaya per bagian -----
    final feeBoxes = [
      for (final n in names)
        box([
          head(
            n,
            '-${sp(_sumFees(groups[n]!))}',
            color: bad,
            labelColor: cText,
          ),
          ...rows([for (final l in groups[n]!) feeRow(l)]),
        ]),
    ];

    final otherBox = extra > 0
        ? box([
            head('Biaya Lain', '-${sp(extra)}', color: bad, labelColor: cText),
            ...rows([
              row(
                'Biaya lain per pcs',
                '-${sp(extra)}',
                help:
                    'Biaya tambahan yang Anda isi sendiri, mis. kemasan atau ongkos lain. '
                    '(${pctOf(extra)} dari harga jual)',
              ),
            ]),
          ])
        : const SizedBox.shrink();

    // ----- ringkasan & hasil akhir -----
    final summary = box([
      head(
        'Ringkasan Penghasilan',
        sp(income),
        color: good,
        labelColor: cText,
      ),
      ...rows([
        row('Total Biaya Platform', '-${sp(fees)}', vColor: bad),
        if (extra > 0) row('Biaya Lain', '-${sp(extra)}', vColor: bad),
        row(
          'Omset',
          sp(income),
          bold: true,
          help:
              'Dana yang masuk ke seller: harga jual dikurangi semua biaya platform '
              'dan biaya lain. Belum dikurangi modal.',
        ),
      ]),
    ]);

    final result = box([
      head(
        'Hasil Akhir',
        'Margin ${_fmtPct(profit * 100 / sell)}',
        color: good,
        labelColor: cText,
      ),
      line(),
      row(
        'Modal / HPP',
        '-${sp(modal)}',
        vColor: bad,
        help: 'Harga $modalName per pcs.',
      ),
      Container(
        margin: const EdgeInsets.fromLTRB(0, 2, 0, 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Profit Bersih Estimasi',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: cText,
                ),
              ),
            ),
            Text(
              sp(profit),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: profitColor,
              ),
            ),
          ],
        ),
      ),
    ]);

    // Satu kartu utuh; antar bagian dipisah garis tipis (bagian kosong dilewati).
    final sections = <Widget>[
      top,
      orderBox,
      discBox,
      ...feeBoxes,
      otherBox,
      summary,
      result,
    ].where((w) => w is! SizedBox).toList();

    return Container(
      decoration: BoxDecoration(
        color: cSurface,
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 12,
            offset: Offset(0, 2),
          ),
        ],
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) line(),
            sections[i],
          ],
        ],
      ),
    );
  }

  // ---------- target profit bebas (bar + popup pengaturan) ----------
  double get _tpValue => _tpPct
      ? (double.tryParse(_tp.text.replaceAll(',', '.')) ?? 0)
      : (double.tryParse(rpDigits(_tp.text)) ?? 0);

  /// Panjang slider target saat ini (margin dibatasi 99%).
  double get _tpMaxNow =>
      _tpPct ? (_tpMargin ? min(_tpMaxPct, 99.0) : _tpMaxPct) : _tpMaxRp;

  /// Harga jual (belum dibulatkan) agar target profit tercapai. null bila target
  /// kosong / tidak mungkin tercapai.
  double? _tpPrice(double modal, double extra, _Cfg cfg) {
    final v = _tpValue;
    if (v <= 0) return null;
    if (_tpPct && _tpMargin) {
      return _sellForMargin(modal, extra, cfg, min(v, 99.0));
    }
    final rp = _tpPct ? (modal + extra) * v / 100 : v;
    return _sellForProfit(modal, extra, cfg, rp);
  }

  Future<void> _openTpSettings() async {
    final res = await showDialog<_TpSettings>(
      context: context,
      useRootNavigator: true,
      barrierColor: const Color(0x59000000),
      builder: (_) => _TpSettingsDialog(
        margin: _tpMargin,
        maxPct: _tpMaxPct,
        maxRp: _tpMaxRp,
      ),
    );
    if (res == null || !mounted) return;
    setState(() {
      _tpMargin = res.margin;
      _tpMaxPct = res.maxPct;
      _tpMaxRp = res.maxRp;
    });
    _autoSave();
  }

  /// Harga tingkat saran [name] (Impas / Tipis / Sedang / Tinggi), dibulatkan seperti
  /// kartu Saran Harga Jual. null bila tidak tercapai dengan biaya yang aktif.
  double? _tierPrice(
    String name,
    double modal,
    double extra,
    _Cfg cfg,
    double? minSell,
  ) {
    if (name == 'Impas') return minSell?.ceilToDouble();
    if (name == 'Target') {
      final r = _tpPrice(modal, extra, cfg);
      return r == null ? null : (r / 100).ceil() * 100.0;
    }
    final p = _profileOf(cfg.cat);
    final m = name == 'Tipis'
        ? p.tipis
        : (name == 'Sedang' ? p.sedang : p.tinggi);
    final raw = _sellForMargin(modal, extra, cfg, m);
    return raw == null ? null : (raw / 100).ceil() * 100.0;
  }

  // ---------- saran harga jual (harga cepat) ----------
  Widget _priceSuggestions({
    required double modal,
    required double extra,
    required _Cfg cfg,
    required double sell,
    required double? minSell,
  }) {
    final prof = _profileOf(cfg.cat);
    double roundUp(double v) => (v / 100).ceil() * 100.0;

    _PriceTier? tier(String name, double? raw, {bool exact = false}) {
      if (raw == null) return null;
      final price = exact ? raw.ceilToDouble() : roundUp(raw);
      final pf = _profitAt(price, modal, extra, cfg);
      return _PriceTier(name, price, pf, price > 0 ? pf * 100 / price : 0);
    }

    final tiers = <_PriceTier>[];
    void add(_PriceTier? t) {
      if (t != null) tiers.add(t);
    }

    add(tier('Impas', minSell, exact: true));
    add(tier('Tipis', _sellForMargin(modal, extra, cfg, prof.tipis)));
    add(tier('Sedang', _sellForMargin(modal, extra, cfg, prof.sedang)));
    add(tier('Tinggi', _sellForMargin(modal, extra, cfg, prof.tinggi)));
    if (tiers.isEmpty) return const SizedBox.shrink();

    final cname = cfg.cat?.name;
    Widget row(int i) {
      final t = tiers[i];
      final on = _sellAuto && t.name == _autoTier; // tingkat Auto yang aktif
      // warna status per tingkat: Impas merah, Tipis oranye, Sedang biru, Tinggi hijau
      final Color c = switch (t.name) {
        'Impas' => isDark ? Colors.red.shade300 : Colors.red.shade600,
        'Tipis' => isDark ? Colors.orange.shade300 : Colors.orange.shade800,
        'Sedang' => isDark ? Colors.blue.shade300 : Colors.blue.shade700,
        'Tinggi' => isDark ? Colors.green.shade300 : Colors.green.shade700,
        _ => accent,
      };
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          setState(() {
            if (on) {
              _sellAuto = false; // ketuk lagi tingkat yang aktif -> Auto mati, harga tetap
            } else {
              _autoTier = t.name;
              _sellAuto = true;
              _sell.text = '${t.price.round()}';
            }
          });
          _autoSave();
        },
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: on ? c.withValues(alpha: 0.12) : cSurface,
            border: Border.all(color: on ? c : Colors.transparent, width: 1.2),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          t.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: c,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      t.name == 'Impas'
                          ? 'balik modal, belum untung'
                          : 'untung ${_rp(t.profit)} · margin ${_fmtPct(t.margin)}',
                      style: TextStyle(fontSize: 11, color: cMute),
                    ),
                  ],
                ),
              ),
              Text(
                _rp(t.price),
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: c,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      );
    }

    // v-TargetProfit: baris target profit -- bar geser + nilai bebas (% / Rp) +
    // popup pengaturan batas. Mengikuti Auto seperti tingkat saran lainnya.
    Widget targetRow() {
      final on = _sellAuto && _autoTier == 'Target';
      final raw = _tpPrice(modal, extra, cfg);
      final price = raw == null ? null : roundUp(raw);
      final pf = price == null ? null : _profitAt(price, modal, extra, cfg);
      final mg = (price != null && price > 0 && pf != null)
          ? pf * 100 / price
          : null;
      final maxV = _tpMaxNow;
      final cur = _tpValue.clamp(0.0, maxV).toDouble();
      String n1(double v) =>
          v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

      void activate() {
        _autoTier = 'Target';
        _sellAuto = true;
      }

      void switchUnit(bool toPct) {
        if (toPct == _tpPct) return;
        String t;
        if (pf != null && pf > 0 && (modal + extra) > 0) {
          t = toPct
              ? n1(_tpMargin ? (mg ?? 0) : pf / (modal + extra) * 100)
              : '${pf.round()}';
        } else {
          t = toPct ? '50' : '5000';
        }
        setState(() {
          _tpPct = toPct;
          _tp.text = toPct ? t : rpGroup(t);
          activate();
        });
        _autoSave();
      }

      final sub = (price == null || pf == null)
          ? (_tpValue <= 0
                ? 'isi target profit di bawah'
                : 'target tidak tercapai dengan biaya aktif')
          : 'untung ${_rp(pf)} · margin ${_fmtPct(mg ?? 0)}';

      return Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
        decoration: BoxDecoration(
          color: on ? accent.withValues(alpha: 0.10) : cSurface,
          border: Border.all(
            color: on ? accent : Colors.transparent,
            width: 1.2,
          ),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() {
                  if (on) {
                    _sellAuto = false;
                  } else {
                    activate();
                    if (price != null) _sell.text = '${price.round()}';
                  }
                });
                _autoSave();
              },
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Target profit',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: cText,
                          ),
                        ),
                        Text(
                          sub,
                          style: TextStyle(fontSize: 11, color: cMute),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    price == null ? '-' : _rp(price),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: on ? accent : cText,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 128,
                  height: 34,
                  child: TextField(
                    controller: _tp,
                    onChanged: (_) {
                      setState(activate);
                      _autoSave();
                    },
                    keyboardType: TextInputType.numberWithOptions(
                      decimal: _tpPct,
                    ),
                    inputFormatters: _tpPct
                        ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))]
                        : const [RpFormatter()],
                    cursorColor: accent,
                    style: TextStyle(fontSize: 14, color: cText),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: cSurface2,
                      prefixText: _tpPct ? null : 'Rp ',
                      suffixText: _tpPct
                          ? (_tpMargin ? '% margin' : '% modal')
                          : null,
                      prefixStyle: TextStyle(fontSize: 14, color: cSub),
                      suffixStyle: TextStyle(fontSize: 12, color: cSub),
                      hintText: '0',
                      hintStyle: TextStyle(fontSize: 14, color: cMute),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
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
                const SizedBox(width: 8),
                SizedBox(
                  width: 92,
                  child: _SegControl(
                    labels: const ['%', 'Rp'],
                    index: _tpPct ? 0 : 1,
                    onChanged: (i) => switchUnit(i == 0),
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Pengaturan target profit',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Image.asset(
                    'assets/images/setting.png',
                    width: 24,
                    height: 24,
                    filterQuality: FilterQuality.high,
                    errorBuilder: (_, __, ___) => Icon(
                      CupertinoIcons.slider_horizontal_3,
                      size: 18,
                      color: cSub,
                    ),
                  ),
                  onPressed: _openTpSettings,
                ),
              ],
            ),
            CupertinoSlider(
              value: cur,
              min: 0,
              max: maxV,
              activeColor: accent,
              onChanged: (nv) {
                final v = _tpPct ? nv.roundToDouble() : (nv / 100).round() * 100.0;
                // nilai belum berubah (geseran sub-langkah) -> tidak perlu hitung ulang
                if (v == _tpValue && _sellAuto && _autoTier == 'Target') return;
                _tp.text = _tpPct ? '${v.round()}' : rpGroup('${v.round()}');
                // hitung harga sekali di sini, supaya build tidak perlu rebuild kedua
                final r = _tpPrice(modal, extra, cfg);
                setState(() {
                  activate();
                  if (r != null) _sell.text = '${((r / 100).ceil() * 100.0).round()}';
                });
                _autoSave();
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('0', style: TextStyle(fontSize: 10.5, color: cMute)),
                  Text(
                    'Batas ${_tpPct ? '${n1(maxV)}%' : _rp(maxV)}',
                    style: TextStyle(fontSize: 10.5, color: cMute),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: cSurface2,
        border: Border.all(color: Colors.transparent),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    setState(() => _sugOpen = !_sugOpen);
                    _savePrefs();
                  },
                  child: Row(
                  children: [
                    AnimatedRotation(
                      turns: _sugOpen ? 0.25 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'SARAN HARGA JUAL',
                      style: TextStyle(
                        fontSize: 11.5,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w700,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (_sellAuto ? accent : cMute).withValues(
                          alpha: 0.14,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _sellAuto ? 'AUTO · $_autoTier' : 'MANUAL',
                        style: TextStyle(
                          fontSize: 9.5,
                          letterSpacing: 0.4,
                          fontWeight: FontWeight.w700,
                          color: _sellAuto ? accent : cSub,
                        ),
                      ),
                    ),
                  ],
                ),
                ),
              ),
              _IosTip(
                title: 'Saran harga jual',
                message:
                    'Harga dihitung dari modal, biaya platform, program, dan pajak yang aktif '
                    'sekarang, lalu dibulatkan ke atas per Rp100.\n\n'
                    'Target margin menyesuaikan jenis kategori: '
                    '${_fmtPct(prof.tipis)} / ${_fmtPct(prof.sedang)} / ${_fmtPct(prof.tinggi)} '
                    'untuk Tipis / Sedang / Tinggi (${prof.label.toLowerCase()}). '
                    'Barang seperti fashion bermargin lebih tebal, sedangkan alat tulis atau '
                    'elektronik jauh lebih tipis.\n\nAUTO: harga jual mengikuti tingkat yang dipilih setiap '
                    'kategori atau program berubah. Ketik harga sendiri, atau ketuk lagi tingkat '
                    'yang aktif, untuk mematikan Auto.',
                size: 15,
                pad: 2,
              ),
            ],
          ),
          // Ketuk judul / tanda > untuk sembunyikan atau tampilkan daftar saran harga.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: _sugOpen
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          cname == null
                              ? 'Pilih kategori agar target margin pas · ketuk untuk Auto'
                              : '${prof.label} · $cname · ketuk untuk Auto, ketuk lagi untuk mematikan',
                          style: TextStyle(fontSize: 11, color: cMute),
                        ),
                      ),
                      for (var i = 0; i < tiers.length; i++) row(i),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
          targetRow(),
        ],
      ),
    );
  }

  // ---------- gerbang kategori: halaman 2-4 buram sampai kategori dipilih ----------
  void _askCategory() {
    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Pilih kategori dulu'),
        content: const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'Silakan pilih kategori produk yang sesuai pada "Status toko & komisi (wajib)" '
            'terlebih dahulu. Program, hasil, dan analisis iklan akan terbuka setelah itu.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Nanti'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              _qFocus.requestFocus();
            },
            child: const Text('Pilih kategori'),
          ),
        ],
      ),
    );
  }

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

  final _affKey =
      GlobalKey(); // posisi tombol Affiliasi (tempat popover menempel)

  /// Tombol Affiliasi: simulasi komisi affiliator per tier terhadap laba produk ini.
  void _openAffiliate(
    double sell,
    double net,
    double? modal,
    double extra,
    _Cfg cfg,
  ) {
    if (_cat == null) return _askCategory();
    if (modal == null || sell <= 0) {
      return _notice(
        'Isi harga jual dulu',
        'Simulasi affiliasi membutuhkan modal dan harga jual untuk menghitung profit.',
      );
    }
    final start = _effAff;
    // Popover menempel di tombol Affiliasi (bukan dialog di tengah layar).
    final box = _affKey.currentContext?.findRenderObject() as RenderBox?;
    final navBox = Navigator.of(
      context,
      rootNavigator: true,
    ).context.findRenderObject();
    final origin = (navBox is RenderBox && navBox.hasSize)
        ? navBox.localToGlobal(Offset.zero)
        : Offset.zero;
    final anchor = (box != null && box.hasSize)
        ? (box.localToGlobal(Offset.zero) & box.size).shift(-origin)
        : null;
    showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: 'Tutup',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => _AffiliateSheet(
        sell: sell,
        net: net,
        modal: modal,
        extra: extra,
        cfg: cfg,
        initialPct: start > 0 ? start : 10,
        anchor: anchor,
      ),
    );
  }

  Widget _gate(Widget child, {required bool locked}) {
    if (!locked) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _askCategory,
              child: ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: 1.5,
                    sigmaY: 1.5,
                    tileMode: TileMode.decal,
                  ),
                  child: Container(color: cSurface.withValues(alpha: 0.25)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------- Simpan ke daftar produk (Produk Saya) ----------
  Future<void> _simpanProduk() async {
    final nama = _produkNama.text.trim();
    final modal = _num(_modal.text).toDouble();
    final sell = _num(_sell.text).toDouble();
    if (nama.isEmpty) {
      _notice('Nama produk kosong', 'Isi nama produk dulu sebelum menyimpan.');
      return;
    }
    if (_cat == null) {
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
    final cfg = _cfg;
    final sellerLines = _sellerLines(sell, cfg);
    final net = max(sell - _sumFees(sellerLines), 0.0);
    final lines = _computeFees(net, cfg);
    final total = _sumFees(lines);
    final profit = net - total - extra - modal;

    // Semua biaya yang aktif / terisi dicatat: komisi/admin, biaya wajib, program,
    // biaya platform kustom, affiliasi, pajak, voucher & subsidi seller, biaya lain.
    double adminRp = 0;
    double adminPct = 0;
    var gotPct = false;
    final biaya = <FeeItem>[];
    for (final l in lines) {
      final isAdmin = l.label.startsWith('Komisi platform');
      if (isAdmin) {
        adminRp += l.amount;
        if (!gotPct) {
          adminPct = l.rate?.pct ?? 0;
          gotPct = true;
        }
      }
      biaya.add(
        FeeItem(
          label: l.label,
          group: l.group,
          amount: l.amount,
          tag: l.tag,
          admin: isAdmin,
        ),
      );
    }
    for (final l in sellerLines) {
      biaya.add(
        FeeItem(
          label: 'Voucher/Subsidi: ${l.label}',
          group: l.group,
          amount: l.amount,
          tag: l.tag,
        ),
      );
    }
    if (extra > 0) {
      biaya.add(
        FeeItem(label: 'Biaya lain per pcs', group: 'Biaya Lain', amount: extra),
      );
    }

    // Harga coret (sama dengan kartu Harga coret di layar).
    final saran = saranCoretKategori(_labelCoret());
    final efektif = _coret.manual ? _coret.diskon : (saran?.pct ?? 0);
    final cr = hitungCoret(_coret, sell, efektif);

    // Kategori untuk Excel: "Induk/Sub/Nama kategori"
    final cat = _cat!;
    final kategoriExcel = [
      for (final p in cat.path)
        if (p.trim().isNotEmpty) p.trim(),
    ].join('/');

    final entry = ProductEntry(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      nama: nama,
      marketplace: 'TikTok Shop',
      kategori: kategoriExcel,
      kodeKategori: '',
      tipeToko: _mall ? 'Mall' : 'Reguler',
      modal: modal,
      adminPct: adminPct,
      adminRp: adminRp,
      biaya: biaya,
      totalBiayaPlatform: total,
      hargaJual: sell,
      hargaCoret: cr.coret,
      diskonPct: cr.diskon,
      laba: profit,
      margin: sell > 0 ? profit * 100 / sell : 0,
      tanggal: DateTime.now(),
    );

    final updated = await ProductLogStore.of('TikTok Shop').simpan(entry);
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
              MaterialPageRoute<void>(builder: (_) => const ProductLogPage(marketplace: 'TikTok Shop')),
            ),
          ),
        ),
      );
  }

  // ---------- build ----------
  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    if (_emb) _sellAuto = false; // harga jual bersama: tidak ada mode Auto
    final modal = _num(_modal.text) > 0 ? _num(_modal.text).toDouble() : null;
    final sell = _num(_sell.text).toDouble();
    final extra = _num(_extra.text).toDouble();
    final cfg = _cfg;
    final sellerLines = _sellerLines(sell, cfg);
    final net = max(
      sell - _sumFees(sellerLines),
      0.0,
    ); // harga setelah diskon seller
    final lines = _computeFees(net, cfg);
    final total = _sumFees(lines);
    final profit = modal == null ? null : net - total - extra - modal;
    final margin = (profit != null && sell > 0) ? profit * 100 / sell : null;
    final profitV = profit ?? 0.0;
    final marginV = margin ?? 0.0;
    final minSell = modal == null ? null : _minSell(modal, extra, cfg);
    final good = isDark ? Colors.green.shade300 : Colors.green.shade700;
    final bad = isDark ? Colors.red.shade300 : Colors.red.shade600;
    final profitColor = sell > 0 ? (profitV >= 0 ? good : bad) : cMute;

    // Auto: harga jual selalu mengikuti tingkat saran yang aktif (bawaan Tinggi) setiap
    // kategori / program / biaya berubah. Mati bila user mengetik harga sendiri atau
    // mengetuk lagi tingkat yang aktif. Cadangan bila tingkat tak tercapai: Impas.
    final defSell = (_sellAuto && _prefsLoaded && _db.ready && modal != null)
        ? (_tierPrice(_autoTier, modal, extra, cfg, minSell) ?? minSell)
        : null;
    if (defSell != null) {
      final t = defSell.ceil().toString();
      if (rpDigits(_sell.text) != t) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _sellAuto && rpDigits(_sell.text) != t)
            setState(() => _sell.text = t);
        });
      }
    }

    final locked =
        _prefsLoaded && _db.ready && _cat == null; // kategori belum dipilih

    final scr = MediaQuery.sizeOf(context);
    final wide4 =
        scr.width >= 1480; // 4 kolom: input · program · analisis ROAS · hasil
    final wide3 =
        scr.width >= 1180; // 3 kolom: input · program · (analisis ROAS + hasil)
    final wide2 = scr.width >= 760; // 2 kolom: input · (analisis ROAS + hasil)

    // ----- kolom input -----
    // Bagian atas (modal, harga jual, saran harga, target profit)
    final Widget prosesField = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_lockedField('Biaya proses pesanan', _procText),
                  _hint(
                    _db.opt.proses == null
                        ? 'Tidak ada di data "biaya progam"'
                        : (_mall
                              ? 'Proses pesanan + layanan Mall · terkunci'
                              : 'Terkunci · mengikuti data "biaya progam"'),
                  )],
    );
    final Widget affField = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [_field(
                    'Affiliasi',
                    _aff,
                    suffix: '%',
                    hint: '0',
                    decimal: true,
                    onEdit: _savePrefs,
                  ),
                  _hint(
                    _opts.contains(TtOpt.sap) && _cat?.sap != null
                        ? 'SAP: wajib ${_fmtPct(_cat!.sap!.low)}–${_fmtPct(_cat!.sap!.high)}'
                              '${sell > 0 ? ' · = ${_rp(sell * _effAff / 100)}' : ''}'
                        : (sell > 0 && _effAff > 0
                              ? '= ${_rp(sell * _effAff / 100)} per pcs'
                              : 'Komisi affiliasi dari harga jual'),
                  )],
    );
    final inputsTop = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProductSaveCard(
          marketplace: 'TikTok Shop',
          nama: _produkNama,
          warna: _kTtPink,
          onSimpan: _simpanProduk,
        ),
        const SizedBox(height: 12),
        _field(
          'Harga modal / HPP per pcs',
          _modal,
          prefix: 'Rp ',
          onEdit: _autoSave,
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _field(
                    'Harga jual',
                    _sell,
                    prefix: 'Rp ',
                    onEdit: () {
                      _sellAuto = false;
                      _autoSave();
                    },
                  ),
                  const SizedBox(height: 12),
                  prosesField,
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _field(
                    'Biaya lain per pcs',
                    _extra,
                    prefix: 'Rp ',
                    onEdit: _autoSave,
                  ),
                  const SizedBox(height: 12),
                  affField,
                ],
              ),
            ),
          ],
        ),
        if (modal != null) ...[
          const SizedBox(height: 12),
          _priceSuggestions(
            modal: modal,
            extra: extra,
            cfg: cfg,
            sell: sell,
            minSell: minSell,
          ),
        ],
      ],
    );

    // Status toko / biaya admin + kategori
    final statusHead = <Widget>[
        _sec('1', 'Status toko & kategori (wajib)'),
        Row(
          children: [
            _choice('Reguler', !_mall, () => _setMall(false)),
            const SizedBox(width: 6),
            _choice('Mall', _mall, () => _setMall(true)),
          ],
        ),
    ];
    final statusCat = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...statusHead,
        const SizedBox(height: 10),
        _catBlock(),
      ],
    );

    // Susunan lama (1 kolom / 2 kolom): input di atas, lalu status toko & kategori
    final inputsA0 = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [inputsTop, const SizedBox(height: 16), statusCat],
    );

    final inputsB0 = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sec('2', 'Harga coret (markup diskon)'),
        HargaCoretCard(
          state: _coret,
          brand: 'TikTok Shop',
          warna: _kTtPink, // warna brand
          sell: sell,
          kategori: _labelCoret(),
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 18),
        _sec('3', 'Program & biaya tambahan'),
        _programGrid(net, sell),
      ],
    );

    // Gaya iOS "grouped": tiap kolom input dibungkus kartu putih di atas latar abu.
    Widget card(Widget c) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cSurface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 12,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: c,
    );
    // Mode Bandingkan: hanya bagian per-brand (modal, harga jual, biaya lain
    // dan affiliasi ada di panel Harga milik layar Bandingkan).
    // Mode Bandingkan: layar ini tidak menggambar apa pun sendiri. Tiap
    // bagiannya diserahkan ke layar Bandingkan (kiri: kategori & status
    // toko, tengah: harga, saran harga jual, program & biaya tambahan).
    // Layar ini tetap terpasang supaya hitungannya hidup.
    if (_emb) {
      widget.embed!.bagian = CmpBagian(
        cari: _catBlock(daftar: false),
        status: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: statusHead.skip(1).toList(),
        ),
        daftar: _catBlock(cari: false),
        proses: prosesField,
        aff: affField,
        saran: modal != null
            ? _priceSuggestions(
                modal: modal,
                extra: extra,
                cfg: cfg,
                sell: sell,
                minSell: minSell,
              )
            : _hint('Isi harga modal untuk melihat saran harga jual.'),
        opsional: _gate(_programGrid(net, sell), locked: locked),
      );
      return const SizedBox.shrink();
    }
    final inputsA = card(inputsA0);
    final inputsB = card(inputsB0);
    // 3 & 4 kolom: kolom kiri = status toko & kategori; kolom tengah = input + saran harga
    // + program. Input tetap bisa diisi sebelum kategori dipilih, hanya program yang digembok.
    final inputsAw = card(statusCat);
    final inputsBw = card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          inputsTop,
          const SizedBox(height: 18),
          _gate(inputsB0, locked: locked),
        ],
      ),
    );

    // ----- kolom hasil -----
    final result = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (modal == null)
          Text(
            'Isi harga modal (HPP) untuk melihat laba dan saran harga.',
            style: TextStyle(fontSize: 12.5, color: cSub),
          )
        else ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cSurface,
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0F000000),
                  blurRadius: 12,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: LayoutBuilder(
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
                        'Margin ${_fmtPct(marginV)} dari harga jual',
                        style: TextStyle(fontSize: 12.5, color: cSub),
                      ),
                  ],
                );
                if (sell <= 0) return left;
                final detail = _platformFeeMini(lines, sell);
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
          if (sell > 0) ...[
            const SizedBox(height: 14),
            _breakdownCard(
              sell: sell,
              net: net,
              discLines: sellerLines,
              lines: lines,
              extra: extra,
              modal: modal,
              profit: profitV,
              profitColor: profitColor,
              good: good,
              bad: bad,
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Isi harga jual untuk melihat rincian dan laba.',
                style: TextStyle(fontSize: 12.5, color: cMute),
              ),
            ),
        ],
      ],
    );

    // Halaman 3 sekarang = Ads ROAS (dulu halaman 4), halaman 4 = rincian hasil. Laba sebelum iklan dibuat SAMA dengan laba
    // kalkulator: harga = harga setelah diskon seller, modal = modal + biaya lain
    // per pcs, biaya platform = total biaya dari sheet.
    final analysis = (modal != null && modal > 0 && sell > 0)
        ? AdsRoasPanel(
            modal: modal + extra,
            price: net,
            totalPlatformFee: total,
            brandColor: _kTtPink,
            landscape: false,
            persistKey: 'kalkulator_ads_roas_tiktok',
            followPrice: true,
          )
        : Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              modal == null
                  ? 'Isi harga modal dan harga jual untuk memakai Ads ROAS.'
                  : 'Isi harga jual untuk memakai Ads ROAS.',
              style: TextStyle(fontSize: 12.5, color: cMute),
            ),
          );

    // Simpan aksi terbaru untuk tombol Affiliasi di title bar.
    _affTap = () => _openAffiliate(sell, net, modal, extra, cfg);
    _ensureTitleBtn();
    _titleBack.ensure(this);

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
          const _CalcLogo(size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Kalkulator TikTok Shop',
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
          if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) ...[
            const AlatMenuButton(),
            const SizedBox(width: 4),
          ],
          if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS))
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Material(
                key: _affKey,
                color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => _openAffiliate(sell, net, modal, extra, cfg),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.heart_fill,
                          size: 14,
                          color: Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Affiliasi',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? const Color(0xFFFCA5A5)
                                : const Color(0xFFDC2626),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    Widget scroll(
      Widget child, {
      Color? bg,
      double pad = 16,
      bool lock = false,
    }) => _gate(
      Container(
        color: bg ?? cBg,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(pad),
          child: child,
        ),
      ),
      locked: lock && locked,
    );

    final Widget body;
    if (wide4) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 9, child: scroll(inputsAw)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(flex: 9, child: scroll(inputsBw)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(flex: 9, child: scroll(analysis, bg: cSurface2, lock: true)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(flex: 10, child: scroll(result, bg: cSurface2, lock: true)),
        ],
      );
    } else if (wide3) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 9, child: scroll(inputsAw)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(flex: 9, child: scroll(inputsBw)),
          VerticalDivider(width: 1, color: cLine),
          Expanded(
            flex: 10,
            child: scroll(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [analysis, const SizedBox(height: 16), result],
              ),
              bg: cSurface2,
              lock: true,
            ),
          ),
        ],
      );
    } else if (wide2) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 11,
            child: scroll(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  inputsA,
                  const SizedBox(height: 16),
                  _gate(inputsB, locked: locked),
                ],
              ),
            ),
          ),
          VerticalDivider(width: 1, color: cLine),
          Expanded(
            flex: 9,
            child: scroll(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [analysis, const SizedBox(height: 16), result],
              ),
              bg: cSurface2,
              lock: true,
            ),
          ),
        ],
      );
    } else {
      body = scroll(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            inputsA,
            const SizedBox(height: 16),
            _gate(inputsB, locked: locked),
            const SizedBox(height: 16),
            Divider(height: 1, color: cLine),
            const SizedBox(height: 16),
            _gate(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [analysis, const SizedBox(height: 16), result],
              ),
              locked: locked,
            ),
          ],
        ),
        pad: 16,
      );
    }

    return _iosTooltipTheme(
      child: Scaffold(
        backgroundColor: cBg,
        body: SafeArea(
          child: Column(
            children: [
              // Desktop: judul & logo dihilangkan (panah kembali, Alat dan
              // Affiliasi sudah ada di title bar) supaya isi halaman naik.
              if (!titleBackDesktop) ...[
                header,
                Divider(height: 1, color: cLine),
              ],
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tombol teks putih (tanpa ikon) untuk title bar, gaya sama dengan tombol
/// jendela lainnya (hover = latar putih transparan).
class _TitleTextButton extends StatefulWidget {
  const _TitleTextButton({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  State<_TitleTextButton> createState() => _TitleTextButtonState();
}

class _TitleTextButtonState extends State<_TitleTextButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            widget.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// LOGO KALKULATOR TIKTOK SHOP (aset: assets/marketplace/tiktok_shop.png)
// ============================================================================
class _CalcLogo extends StatelessWidget {
  const _CalcLogo({this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      'assets/marketplace/tiktok_shop.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, __, ___) => Container(
        width: size,
        height: size,
        color: _kTtPink,
        child: Icon(Icons.calculate, size: size * 0.62, color: Colors.white),
      ),
    ),
  );
}

// ============================================================================
// TOOLTIP GAYA iOS (popover dengan panah, kaca blur, bayangan dua lapis,
// tutup dengan ketuk di luar)
// ============================================================================
const double _kTipW = 300;
const double _kTipArrowW = 18;
const double _kTipArrowH = 9;
const double _kTipRadius = 14;

/// Tooltip bawaan Material (tahan lama / arahkan kursor) disamakan gayanya:
/// kaca putih/gelap, sudut membulat, dan bayangan lembut ala iOS.
Widget _iosTooltipTheme({required Widget child}) => TooltipTheme(
  data: TooltipThemeData(
    waitDuration: const Duration(milliseconds: 350),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    margin: const EdgeInsets.all(8),
    textStyle: TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      color: cText,
    ),
    decoration: BoxDecoration(
      color: isDark ? const Color(0xF52C2C2E) : const Color(0xF7FFFFFF),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: cLine, width: 0.5),
      boxShadow: [
        BoxShadow(
          color: Color(isDark ? 0x66000000 : 0x38000000),
          blurRadius: 22,
          offset: const Offset(0, 8),
        ),
        BoxShadow(
          color: Color(isDark ? 0x4D000000 : 0x1F000000),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ],
    ),
  ),
  child: child,
);

class _IosTip extends StatefulWidget {
  const _IosTip({
    required this.title,
    required this.message,
    this.icon = CupertinoIcons.info_circle,
    this.size = 16,
    this.pad = 6,
    this.color,
    this.subtitle,
    this.rows,
    this.rowsTitle = 'DATA AKTIF DARI DATABASE',
    this.sections,
    this.child,
    this.delay = const Duration(milliseconds: 120),
  });
  // [child] != null: popover menempel pada widget ini (hover / tekan lama), bukan ikon.
  final Widget? child;
  final Duration delay;
  final List<MapEntry<String, String>>?
  sections; // paragraf berlabel (Apa ini? / Pilih jika)
  final String title, message;
  // Mode kartu (gaya Rincian Penghasilan): bila [subtitle] / [rows] diisi, popover
  // tampil dengan header ikon + judul + subjudul, tabel data, dan catatan [message].
  final String? subtitle;
  final List<MapEntry<String, String>>? rows;
  final String rowsTitle;
  final IconData icon;
  final double size, pad;
  final Color? color;

  @override
  State<_IosTip> createState() => _IosTipState();
}

class _IosTipState extends State<_IosTip> {
  final _key = GlobalKey();
  OverlayEntry? _entry;
  Timer? _hoverTimer;
  bool _sticky = false; // dibuka lewat ketuk -> tetap terbuka sampai ketuk lagi

  void _hide() {
    _hoverTimer?.cancel();
    _sticky = false;
    _entry?.remove();
    _entry = null;
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  /// Isi popover mode kartu: header (ikon ?, judul, subjudul, tombol tutup),
  /// tabel "data aktif", lalu catatan kecil.
  Widget _richBody() {
    final tone = widget.color ?? accent;
    final rows = widget.rows ?? const <MapEntry<String, String>>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                CupertinoIcons.question,
                size: 16,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      height: 1.2,
                      color: cText,
                    ),
                  ),
                  if (widget.subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        widget.subtitle!,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.25,
                          color: cSub,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_sticky) ...[
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _hide,
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cLine.withValues(alpha: 0.8),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(CupertinoIcons.xmark, size: 11, color: cSub),
                ),
              ),
            ],
          ],
        ),
        if (widget.sections != null)
          for (final sec in widget.sections!) ...[
            const SizedBox(height: 12),
            Text(
              sec.key.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                letterSpacing: 0.6,
                fontWeight: FontWeight.w700,
                color: tone,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              sec.value,
              style: TextStyle(fontSize: 12, height: 1.4, color: cText),
            ),
          ],
        if (rows.isNotEmpty) ...[
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: cLine),
          const SizedBox(height: 10),
          Text(
            widget.rowsTitle,
            style: TextStyle(
              fontSize: 10.5,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
              color: cMute,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: cSurface2,
              border: Border.all(color: cLine, width: 0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 0.5, color: cLine),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rows[i].key,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.25,
                            color: cSub,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            rows[i].value,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: cText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (widget.message.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(CupertinoIcons.info_circle, size: 13, color: cMute),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.message.trim(),
                  style: TextStyle(fontSize: 11.5, height: 1.35, color: cSub),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  void _show({bool sticky = true}) {
    if (_entry != null) return _hide();
    _sticky = sticky;
    // Title bar ada di luar Navigator → tidak punya Overlay; pakai milik Navigator.
    final rootOv = Overlay.maybeOf(context, rootOverlay: true);
    final overlay = rootOv ?? appNavKey.currentState?.overlay;
    if (overlay == null) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    var o = box.localToGlobal(Offset.zero);
    var scr = MediaQuery.sizeOf(context);
    final ovBox = rootOv == null
        ? overlay.context.findRenderObject() as RenderBox?
        : null;
    if (ovBox != null && ovBox.hasSize) {
      o = box.localToGlobal(Offset.zero, ancestor: ovBox);
      scr = ovBox.size;
    }
    const w = _kTipW;
    final cx = o.dx + box.size.width / 2;
    final left = (cx - w / 2)
        .clamp(12.0, max(12.0, scr.width - w - 12))
        .toDouble();
    final arrowX = (cx - left).clamp(22.0, w - 22).toDouble();
    final rich =
        widget.subtitle != null ||
        widget.rows != null ||
        widget.sections != null;
    final below =
        scr.height - (o.dy + box.size.height) >
        (widget.sections != null ? 430 : (rich ? 340 : 260));
    final dark = isDark;
    final fill = (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
      alpha: 0.97,
    );

    _entry = OverlayEntry(
      builder: (_) => Stack(
        children: [
          // Latar penangkap ketuk hanya untuk mode ketuk (layar sentuh); saat hover
          // popover tidak boleh menghalangi mouse.
          if (_sticky)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _hide,
              ),
            ),
          Positioned(
            left: left,
            width: w,
            top: below ? o.dy + box.size.height + 6 : null,
            bottom: below ? null : scr.height - o.dy + 6,
            child: IgnorePointer(
              ignoring: !_sticky,
              child: Material(
                type: MaterialType.transparency,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, child) => Opacity(
                    opacity: v,
                    child: Transform.scale(
                      scale: 0.92 + 0.08 * v,
                      alignment: Alignment(
                        ((arrowX / w) * 2) - 1,
                        below ? -1 : 1,
                      ),
                      child: child,
                    ),
                  ),
                  // Urutan lukis: bayangan (paling belakang) → badan kaca → panah.
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _TipShadow(
                              arrowX: arrowX,
                              below: below,
                              dark: dark,
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(
                          top: below ? _kTipArrowH : 0,
                          bottom: below ? 0 : _kTipArrowH,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(_kTipRadius),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                            child: Container(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                14,
                                16,
                                rich ? 14 : 16,
                              ),
                              decoration: BoxDecoration(
                                color: fill,
                                border: Border.all(color: cLine, width: 0.5),
                                borderRadius: BorderRadius.circular(
                                  _kTipRadius,
                                ),
                              ),
                              child: rich
                                  ? _richBody()
                                  : Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          widget.title,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.2,
                                            color: cText,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          widget.message,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            height: 1.4,
                                            color: cSub,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: arrowX - _kTipArrowW / 2,
                        top: below ? 0.0 : null,
                        bottom: below ? null : 0.0,
                        child: CustomPaint(
                          size: const Size(_kTipArrowW, _kTipArrowH),
                          painter: _Arrow(fill, up: below),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    overlay.insert(_entry!);
  }

  void _onTap() {
    _hoverTimer?.cancel();
    if (_entry != null && !_sticky) {
      // sedang tampil karena hover -> klik menjadikannya tetap terbuka
      _sticky = true;
      _entry!.markNeedsBuild();
      return;
    }
    _show();
  }

  @override
  Widget build(BuildContext context) {
    final anchor = widget.child;
    return MouseRegion(
      // Arahkan mouse -> popover muncul; mouse menjauh -> hilang.
      // Ikon: ketuk (layar sentuh / klik) -> buka tetap, ketuk lagi untuk menutup.
      // Mode [child]: ketuk biasa tetap milik widget-nya; tekan lama -> buka tetap.
      onEnter: (_) {
        _hoverTimer?.cancel();
        if (_entry != null) return;
        _hoverTimer = Timer(widget.delay, () {
          if (!mounted || _entry != null) return;
          _show(sticky: false);
        });
      },
      onExit: (_) {
        _hoverTimer?.cancel();
        if (_entry != null && !_sticky) _hide();
      },
      child: anchor != null
          ? Listener(
              onPointerDown: (_) {
                _hoverTimer?.cancel();
                if (_entry != null && !_sticky) _hide();
              },
              child: GestureDetector(
                key: _key,
                behavior: HitTestBehavior.translucent,
                onLongPress: _onTap,
                child: anchor,
              ),
            )
          : GestureDetector(
              key: _key,
              behavior: HitTestBehavior.opaque,
              onTap: _onTap,
              child: Padding(
                padding: EdgeInsets.all(widget.pad),
                child: Icon(
                  widget.icon,
                  size: widget.size,
                  color: widget.color ?? accent,
                ),
              ),
            ),
    );
  }
}

class _Arrow extends CustomPainter {
  _Arrow(this.color, {required this.up});
  final Color color;
  final bool up;

  @override
  void paint(Canvas canvas, Size s) {
    final p = Path()
      ..moveTo(0, up ? s.height : 0)
      ..lineTo(s.width / 2, up ? 0 : s.height)
      ..lineTo(s.width, up ? s.height : 0)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Arrow o) => o.color != color || o.up != up;
}

/// Bayangan dua lapis untuk popover (badan + panah jadi satu bentuk): lapis lebar
/// & lembut memberi kedalaman, lapis rapat memberi kontur. Dilukis hanya DI LUAR
/// bentuk, supaya kaca blur di dalamnya tidak ikut menggelap (dan tidak terpotong
/// oleh ClipRRect seperti boxShadow biasa).
class _TipShadow extends CustomPainter {
  const _TipShadow({
    required this.arrowX,
    required this.below,
    required this.dark,
  });
  final double arrowX;
  final bool below;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final top = below ? _kTipArrowH : 0.0;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, top, size.width, size.height - _kTipArrowH),
      const Radius.circular(_kTipRadius),
    );
    final tri = Path();
    if (below) {
      tri
        ..moveTo(arrowX - _kTipArrowW / 2, top)
        ..lineTo(arrowX, 0)
        ..lineTo(arrowX + _kTipArrowW / 2, top)
        ..close();
    } else {
      final y = size.height - _kTipArrowH;
      tri
        ..moveTo(arrowX - _kTipArrowW / 2, y)
        ..lineTo(arrowX, size.height)
        ..lineTo(arrowX + _kTipArrowW / 2, y)
        ..close();
    }
    final shape = Path.combine(
      PathOperation.union,
      Path()..addRRect(body),
      tri,
    );
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Rect.fromLTWH(-120, -120, size.width + 240, size.height + 240))
      ..addPath(shape, Offset.zero);

    canvas.save();
    canvas.clipPath(outside);
    canvas.drawPath(
      shape.shift(const Offset(0, 12)),
      Paint()
        ..color = Color(dark ? 0x80000000 : 0x47000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 15),
    );
    canvas.drawPath(
      shape.shift(const Offset(0, 2)),
      Paint()
        ..color = Color(dark ? 0x66000000 : 0x30000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TipShadow o) =>
      o.arrowX != arrowX || o.below != below || o.dark != dark;
}

/// Kontrol segmen gaya iOS (2+ pilihan).
// ============================================================================
// HALAMAN TAMBAH / UBAH BIAYA KUSTOM (platform & seller dipisah)
// ============================================================================
/// Popup bergaya iOS (bukan layar penuh). Biaya platform dan biaya seller punya halaman
/// sendiri (warna, judul, dan penjelasan berbeda; tanpa pilihan "Kelompok")
/// supaya pengguna tidak salah memasukkan biaya ke kelompok yang keliru.
class _CustomFeePage extends StatefulWidget {
  const _CustomFeePage({required this.seller, required this.base, this.fee});
  final bool seller;

  /// Dasar hitung pratinjau: harga jual (seller) / harga setelah diskon (platform).
  final double base;
  final TtCustomFee? fee;

  @override
  State<_CustomFeePage> createState() => _CustomFeePageState();
}

class _CustomFeePageState extends State<_CustomFeePage> {
  late final TextEditingController _name, _val, _cap;
  late bool _pct;

  bool get _seller => widget.seller;
  bool get _editing => widget.fee != null;
  Color get _tone => _seller ? accent : _kPlatformOrange;
  Color get _toneText =>
      isDark ? (Color.lerp(_tone, Colors.white, 0.4) ?? _tone) : _tone;

  static String _numText(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  @override
  void initState() {
    super.initState();
    final f = widget.fee;
    _name = TextEditingController(text: f?.name ?? '');
    _val = TextEditingController(
      text: f == null
          ? ''
          : (f.pct ? _numText(f.value) : rpGroup('${f.value.round()}')),
    );
    _cap = TextEditingController(
      text: f?.cap == null ? '' : rpGroup('${f!.cap!.round()}'),
    );
    _pct = f?.pct ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _val.dispose();
    _cap.dispose();
    super.dispose();
  }

  double get _v => _pct
      ? (double.tryParse(_val.text.replaceAll(',', '.')) ?? 0)
      : (double.tryParse(rpDigits(_val.text)) ?? 0);
  double? get _capV {
    final c = int.tryParse(_cap.text.replaceAll(RegExp(r'[^0-9]'), ''));
    return (_pct && c != null && c > 0) ? c.toDouble() : null;
  }

  bool get _ok => _name.text.trim().isNotEmpty && _v > 0 && (!_pct || _v <= 100);

  TtCustomFee _build() => TtCustomFee(
    id: widget.fee?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
    name: _name.text.trim(),
    seller: _seller,
    pct: _pct,
    value: _v,
    cap: _capV,
    on: widget.fee?.on ?? true,
  );

  void _save() {
    if (!_ok) return;
    Navigator.pop(context, _build());
  }

  // ---------- potongan UI ----------
  Widget _caption(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
    child: Text(
      t.toUpperCase(),
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: cSub,
      ),
    ),
  );

  Widget _footnote(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
    child: Text(t, style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute)),
  );

  Widget _group(List<Widget> rows) => Container(
    decoration: BoxDecoration(
      color: cSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: cLine.withValues(alpha: 0.6)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(
              height: 0.5,
              thickness: 0.5,
              indent: 16,
              color: cLine.withValues(alpha: 0.9),
            ),
          rows[i],
        ],
      ],
    ),
  );

  Widget _fieldRow({
    required String label,
    required TextEditingController c,
    String? hint,
    String? prefix,
    String? suffix,
    bool text = false,
    bool dec = false,
    bool rp = false,
    bool autofocus = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: SizedBox(
      height: 48,
      child: Row(
        children: [
          SizedBox(
            width: 128,
            child: Text(
              label,
              style: TextStyle(fontSize: 14.5, color: cText),
            ),
          ),
          Expanded(
            child: TextField(
              controller: c,
              autofocus: autofocus,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.next,
              keyboardType: text
                  ? TextInputType.text
                  : TextInputType.numberWithOptions(decimal: dec),
              inputFormatters: text
                  ? null
                  : rp
                  ? const [RpFormatter()]
                  : [
                      FilteringTextInputFormatter.allow(
                        RegExp(dec ? r'[0-9.,]' : r'[0-9]'),
                      ),
                    ],
              cursorColor: _tone,
              style: TextStyle(fontSize: 15, color: cText),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                prefixText: prefix,
                suffixText: suffix,
                prefixStyle: TextStyle(fontSize: 15, color: cSub),
                suffixStyle: TextStyle(fontSize: 15, color: cSub),
                hintText: hint,
                hintStyle: TextStyle(fontSize: 15, color: cMute),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _previewRow(String l, String r, {Color? color, bool bold = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(l, style: TextStyle(fontSize: 13.5, color: cSub)),
            ),
            Text(
              r,
              style: TextStyle(
                fontSize: 14,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                color: color ?? cText,
              ),
            ),
          ],
        ),
      );

  Widget _preview() {
    final base = widget.base;
    final amt = (_ok && base > 0) ? min(_build().rate.of(base), base) : null;
    return _group([
      _previewRow(
        _seller ? 'Dihitung dari harga jual' : 'Dihitung dari harga setelah diskon',
        base > 0 ? _rp(base) : '-',
      ),
      _previewRow(
        'Biaya per pcs',
        amt == null ? '-' : '-${_rp(amt)}',
        color: amt == null ? cMute : _toneText,
        bold: true,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final kind = _seller ? 'seller' : 'platform';
    final canSave = _ok;

    final topBar = Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: _toneText,
                textStyle: const TextStyle(fontSize: 16),
              ),
              child: const Text('Batal'),
            ),
            const Expanded(child: SizedBox()),
            TextButton(
              onPressed: canSave ? _save : null,
              style: TextButton.styleFrom(
                foregroundColor: _toneText,
                disabledForegroundColor: cMute,
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    final hero = Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: _tone.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              _seller ? CupertinoIcons.tag_fill : CupertinoIcons.shopping_cart,
              size: 24,
              color: _toneText,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _editing ? 'Ubah biaya $kind' : 'Tambah biaya $kind',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: cText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _seller ? 'Ditanggung oleh seller' : 'Dipotong oleh platform',
                  style: TextStyle(fontSize: 13, color: _toneText),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final info = Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _tone.withValues(alpha: isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        _seller
            ? 'Cocok untuk voucher toko, subsidi, atau diskon dari seller. '
                  'Masuk ke "Voucher & Subsidi" dan mengurangi harga jual.'
            : 'Biaya dari platform di luar daftar biaya standar. Masuk ke '
                  '"Biaya Promosi" dan dihitung dari harga setelah diskon seller.',
        style: TextStyle(fontSize: 12.5, height: 1.4, color: cSub),
      ),
    );

    return Dialog(
      backgroundColor: cBg,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topBar,
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                children: [
                  hero,
                  info,
                  _caption('Nama biaya'),
                  _group([
                    _fieldRow(
                      label: 'Nama',
                      c: _name,
                      text: true,
                      autofocus: !_editing,
                      hint: _seller
                          ? 'mis. Voucher toko'
                          : 'mis. Biaya program platform',
                    ),
                  ]),
                  _caption('Nilai biaya'),
                  _group([
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: _SegControl(
                        labels: const ['Persen (%)', 'Rupiah (Rp)'],
                        index: _pct ? 0 : 1,
                        onChanged: (i) => setState(() {
                          _pct = i == 0;
                          // % boleh desimal; Rp bulat + titik ribuan.
                          _val.text = _pct
                              ? rpDigits(_val.text)
                              : rpGroup(_val.text.split(RegExp(r'[.,]')).first);
                        }),
                      ),
                    ),
                    _fieldRow(
                      label: _pct ? 'Nilai' : 'Nominal',
                      c: _val,
                      dec: _pct,
                      rp: !_pct,
                      hint: '0',
                      prefix: _pct ? null : 'Rp ',
                      suffix: _pct ? '%' : null,
                    ),
                    if (_pct)
                      _fieldRow(
                        label: 'Maksimal',
                        c: _cap,
                        hint: 'Tanpa batas',
                        prefix: 'Rp ',
                        rp: true,
                      ),
                  ]),
                  if (_pct)
                    _footnote(
                      'Batas maksimal membatasi potongan per pcs. '
                      'Kosongkan bila tanpa batas.',
                    ),
                  _caption('Pratinjau'),
                  _preview(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// POPUP PENGATURAN TARGET PROFIT (gaya iOS)
// ============================================================================
class _TpSettings {
  const _TpSettings(this.margin, this.maxPct, this.maxRp);
  final bool margin;
  final double maxPct, maxRp;
}

/// Popup iOS: basis persen (dari modal / margin harga jual) dan batas panjang
/// slider target profit (% dan Rp) yang bebas diatur, mis. 1000% atau lebih.
class _TpSettingsDialog extends StatefulWidget {
  const _TpSettingsDialog({
    required this.margin,
    required this.maxPct,
    required this.maxRp,
  });
  final bool margin;
  final double maxPct, maxRp;

  @override
  State<_TpSettingsDialog> createState() => _TpSettingsDialogState();
}

class _TpSettingsDialogState extends State<_TpSettingsDialog> {
  late bool _margin;
  late final TextEditingController _mp, _mr;

  static String _n(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  @override
  void initState() {
    super.initState();
    _margin = widget.margin;
    _mp = TextEditingController(text: _n(widget.maxPct));
    _mr = TextEditingController(text: rpGroup(_n(widget.maxRp)));
  }

  @override
  void dispose() {
    _mp.dispose();
    _mr.dispose();
    super.dispose();
  }

  double get _pctV => double.tryParse(_mp.text.replaceAll(',', '.')) ?? 0;
  double get _rpV =>
      (int.tryParse(_mr.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toDouble();
  bool get _ok => _pctV >= 1 && _rpV >= 100;

  void _save() {
    if (!_ok) return;
    Navigator.pop(context, _TpSettings(_margin, _pctV, _rpV));
  }

  void _reset() => setState(() {
    _margin = false;
    _mp.text = '500';
    _mr.text = '100000';
  });

  Widget _caption(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(
      t.toUpperCase(),
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
        color: cSub,
      ),
    ),
  );

  Widget _footnote(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
    child: Text(t, style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute)),
  );

  Widget _group(List<Widget> rows) => Container(
    decoration: BoxDecoration(
      color: cSurface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: cLine.withValues(alpha: 0.6)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(
              height: 0.5,
              thickness: 0.5,
              indent: 16,
              color: cLine.withValues(alpha: 0.9),
            ),
          rows[i],
        ],
      ],
    ),
  );

  Widget _fieldRow({
    required String label,
    required TextEditingController c,
    String? prefix,
    String? suffix,
    bool dec = false,
    bool rp = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: SizedBox(
      height: 48,
      child: Row(
        children: [
          SizedBox(
            width: 128,
            child: Text(label, style: TextStyle(fontSize: 14.5, color: cText)),
          ),
          Expanded(
            child: TextField(
              controller: c,
              onChanged: (_) => setState(() {}),
              keyboardType: TextInputType.numberWithOptions(decimal: dec),
              inputFormatters: rp
                  ? const [RpFormatter()]
                  : [
                      FilteringTextInputFormatter.allow(
                        RegExp(dec ? r'[0-9.,]' : r'[0-9]'),
                      ),
                    ],
              cursorColor: accent,
              style: TextStyle(fontSize: 15, color: cText),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                prefixText: prefix,
                suffixText: suffix,
                prefixStyle: TextStyle(fontSize: 15, color: cSub),
                suffixStyle: TextStyle(fontSize: 15, color: cSub),
                hintText: '0',
                hintStyle: TextStyle(fontSize: 15, color: cMute),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final topBar = Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: accent,
                textStyle: const TextStyle(fontSize: 16),
              ),
              child: const Text('Batal'),
            ),
            Expanded(
              child: Text(
                'Target profit',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: cText,
                ),
              ),
            ),
            TextButton(
              onPressed: _ok ? _save : null,
              style: TextButton.styleFrom(
                foregroundColor: accent,
                disabledForegroundColor: cMute,
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    return Dialog(
      backgroundColor: cBg,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topBar,
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                children: [
                  _caption('Arti persen (%)'),
                  _group([
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: _SegControl(
                        labels: const ['Dari modal', 'Margin harga jual'],
                        index: _margin ? 1 : 0,
                        onChanged: (i) => setState(() => _margin = i == 1),
                      ),
                    ),
                  ]),
                  _footnote(
                    _margin
                        ? 'Margin = profit ÷ harga jual, jadi selalu di bawah 100%. '
                              'Slider otomatis dibatasi 99%.'
                        : 'Profit sebagai persen dari modal + biaya lain. Contoh: '
                              'modal Rp10.000 dengan target 100% = profit Rp10.000 per pcs. '
                              'Boleh lebih dari 100%.',
                  ),
                  _caption('Batas slider'),
                  _group([
                    _fieldRow(
                      label: 'Maks persen',
                      c: _mp,
                      suffix: '%',
                      dec: true,
                    ),
                    _fieldRow(
                      label: 'Maks rupiah',
                      c: _mr,
                      prefix: 'Rp ',
                      rp: true,
                    ),
                  ]),
                  _footnote(
                    'Batas hanya mengatur panjang slider (mis. 1000% atau lebih). '
                    'Angka di kotak target tetap bisa diketik melebihi batas.',
                  ),
                  const SizedBox(height: 10),
                  Center(
                    child: TextButton(
                      onPressed: _reset,
                      style: TextButton.styleFrom(foregroundColor: cSub),
                      child: const Text('Kembalikan bawaan'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegControl extends StatelessWidget {
  const _SegControl({
    required this.labels,
    required this.index,
    required this.onChanged,
    this.colors,
  });
  final List<Color>? colors;
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      color: cLine.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i == index
                      ? (colors != null
                            ? colors![i].withValues(alpha: 0.14)
                            : cSurface)
                      : null,
                  border: i == index && colors != null
                      ? Border.all(color: colors![i].withValues(alpha: 0.55))
                      : null,
                  borderRadius: BorderRadius.circular(7),
                  boxShadow: i == index && colors == null
                      ? const [
                          BoxShadow(
                            color: Color(0x1F000000),
                            blurRadius: 3,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (colors != null) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: colors![i],
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: i == index
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: i == index
                            ? (colors != null ? colors![i] : cText)
                            : cSub,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

// ============================================================================
// SIMULASI AFFILIASI (komisi affiliator per tier vs profit)
// ============================================================================
class _AffiliateSheet extends StatefulWidget {
  const _AffiliateSheet({
    required this.sell,
    required this.net,
    required this.modal,
    required this.extra,
    required this.cfg,
    required this.initialPct,
    this.anchor,
  });
  final double sell, net, modal, extra, initialPct;
  final _Cfg cfg;
  final Rect? anchor; // posisi tombol Affiliasi di layar (null = tengah layar)

  @override
  State<_AffiliateSheet> createState() => _AffiliateSheetState();
}

class _AffiliateSheetState extends State<_AffiliateSheet> {
  static const _tiers = <double>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 20, 25, 30];
  static const _maxPct = 55.0;
  late final TextEditingController _custom;
  late double _slide;

  @override
  void initState() {
    super.initState();
    _custom = TextEditingController(text: _fmtNum(widget.initialPct));
    _slide = 20;
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  static String _fmtNum(double v) {
    final r =
        (v * 100).round() /
        100; // buang sisa desimal floating point (6.9999999 -> 7)
    return r == r.roundToDouble() ? '${r.toInt()}' : '$r';
  }

  double get _customPct =>
      (double.tryParse(_custom.text.replaceAll(',', '.')) ?? 0)
          .clamp(0, 99.9)
          .toDouble();

  double _komisi(double p) => _rnd(widget.net * p / 100);
  double _profit(double p) =>
      _profitAt(widget.sell, widget.modal, widget.extra, widget.cfg.withAff(p));

  /// komisi > profit -> Tipis; profit negatif -> Rugi.
  (String, Color) _status(double p) {
    final pf = _profit(p);
    if (pf < 0)
      return ('RUGI', isDark ? Colors.red.shade300 : Colors.red.shade600);
    if (_komisi(p) > pf)
      return (
        'TIPIS',
        isDark ? Colors.orange.shade300 : Colors.orange.shade800,
      );
    return ('AMAN', isDark ? Colors.green.shade300 : Colors.green.shade700);
  }

  @override
  Widget build(BuildContext context) {
    final good = isDark ? Colors.green.shade300 : Colors.green.shade700;
    final base = _profit(0); // profit sebelum komisi
    String sp(num v) => _rp(v).replaceFirst('Rp', 'Rp ');
    final custom = _customPct;
    final list = <double>{..._tiers, if (custom > 0) custom}.toList()..sort();

    // ---- lebar otomatis: ukur teks nominal terpanjang, lebarkan popup supaya
    // angka tidak turun baris / menumpuk. Bila layar tak cukup, angka diperkecil.
    final scr = MediaQuery.sizeOf(context);
    const tierW = 52.0, statusW = 64.0, colGap = 8.0, padTotal = 56.0;
    final mst = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    double tw(String t) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: mst),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      return tp.width;
    }

    double widest(Iterable<String> l) => l.fold(0.0, (m, t) => max(m, tw(t)));
    // nilai terbesar mungkin di 0% atau 99,9% -> lebar tidak melompat saat input
    final kwRaw =
        widest([sp(_komisi(99.9)), sp(_komisi(_maxPct)), sp(_komisi(custom))]) *
        1.06;
    final pwRaw =
        widest([
          sp(_profit(0)),
          sp(_profit(99.9)),
          sp(base),
          sp(_profit(custom)),
        ]) *
        1.06;
    const fixedW = padTotal + tierW + statusW + colGap * 2;
    final maxW = max(280.0, scr.width - 24);
    final popW = max(min(440.0, maxW), min(kwRaw + pwRaw + fixedW, maxW));
    final room = popW - fixedW;
    final shrink = (kwRaw + pwRaw) > room ? room / (kwRaw + pwRaw) : 1.0;
    final kwUse = kwRaw * shrink;

    Widget bigVal(String t, Color c) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        t,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c),
      ),
    );

    Widget pill(String t, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        t,
        style: TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.3,
          fontWeight: FontWeight.w800,
          color: c,
        ),
      ),
    );

    Widget cell(
      String t, {
      double? w,
      Color? c,
      bool bold = false,
      TextAlign? a,
    }) {
      final txt = Text(
        t,
        textAlign: a,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: c ?? cText,
        ),
      );
      final fitted = FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: txt,
      );
      return w == null
          ? Expanded(child: fitted)
          : SizedBox(width: w, child: fitted);
    }

    Widget hcell(String t, {double? w}) {
      final txt = Text(
        t,
        style: TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.5,
          fontWeight: FontWeight.w700,
          color: cMute,
        ),
      );
      return w == null ? Expanded(child: txt) : SizedBox(width: w, child: txt);
    }

    Widget row(double p, {bool hi = false}) {
      final st = _status(p);
      return InkWell(
        onTap: () => setState(() => _custom.text = _fmtNum(p)),
        child: Container(
          color: hi ? accent.withValues(alpha: 0.10) : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              cell(
                '${_fmtNum(p)}%',
                w: tierW,
                bold: true,
                c: hi ? accent : cText,
              ),
              cell(sp(_komisi(p)), w: kwUse),
              const SizedBox(width: colGap),
              cell(sp(_profit(p)), c: st.$2, bold: true),
              const SizedBox(width: colGap),
              SizedBox(
                width: statusW,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: pill(st.$1, st.$2),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final sp0 = _slide;
    final stS = _status(sp0);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  CupertinoIcons.heart_fill,
                  size: 22,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Affiliasi',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: cText,
                      ),
                    ),
                    Text(
                      'Simulasi komisi affiliator per tier',
                      style: TextStyle(fontSize: 12, color: cSub),
                    ),
                  ],
                ),
              ),
              _CloseDot(onTap: () => Navigator.pop(context)),
            ],
          ),
        ),
        Divider(height: 1, color: cLine),
        // komisi custom
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Komisi Custom',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: cText,
                          ),
                        ),
                        const _IosTip(
                          title: 'Komisi Custom',
                          message:
                              'Ketik persentase komisi sendiri. Barisnya ditandai di tabel '
                              'dan dihitung ulang terhadap profit produk ini.',
                          size: 14,
                          pad: 4,
                        ),
                      ],
                    ),
                    Text(
                      'Uji persentase komisi di luar tier standar',
                      style: TextStyle(fontSize: 11.5, color: cSub),
                    ),
                  ],
                ),
              ),
              Container(
                width: 82,
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: cSurface2,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: TextField(
                  controller: _custom,
                  onChanged: (_) => setState(() {}),
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: cText,
                  ),
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 9),
                    suffixText: ' %',
                    suffixStyle: TextStyle(fontSize: 12, color: cSub),
                  ),
                ),
              ),
            ],
          ),
        ),
        // ringkas
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: cSurface2,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'HARGA JUAL',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w700,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(height: 2),
                    bigVal(sp(widget.sell), cText),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PROFIT SEBELUM KOMISI',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 0.5,
                        fontWeight: FontWeight.w700,
                        color: cSub,
                      ),
                    ),
                    const SizedBox(height: 2),
                    bigVal(sp(base), base >= 0 ? good : Colors.red.shade600),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // header tabel
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              hcell('TIER', w: tierW),
              hcell('KOMISI', w: kwUse),
              const SizedBox(width: colGap),
              hcell('PROFIT'),
              const SizedBox(width: colGap),
              SizedBox(
                width: statusW,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'STATUS',
                    style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 0.5,
                      fontWeight: FontWeight.w700,
                      color: cMute,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Divider(height: 1, color: cLine),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              children: [
                for (final p in list) ...[
                  row(p, hi: custom > 0 && (p - custom).abs() < 0.0001),
                  Divider(height: 1, thickness: 0.5, color: cLine),
                ],
              ],
            ),
          ),
        ),
        // hasil geser
        Container(
          margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: stS.$2.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              cell('${_fmtNum(sp0)}%', w: tierW, bold: true),
              cell(sp(_komisi(sp0)), w: kwUse),
              const SizedBox(width: colGap),
              cell(sp(_profit(sp0)), c: stS.$2, bold: true),
              const SizedBox(width: colGap),
              SizedBox(
                width: statusW,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: pill(stS.$1, stS.$2),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Jelajahi persentase lain',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: cText,
                  ),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(
                  () => _slide = (1 + Random().nextInt(_maxPct.toInt()))
                      .toDouble(),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(CupertinoIcons.shuffle, size: 14, color: accent),
                      const SizedBox(width: 4),
                      Text(
                        'Acak',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
          child: Slider(
            value: _slide,
            min: 0,
            max: _maxPct,
            divisions: _maxPct.toInt(),
            onChanged: (v) => setState(() => _slide = v.roundToDouble()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('0%', style: TextStyle(fontSize: 11, color: cMute)),
              Text(
                '${_maxPct.toInt()}%',
                style: TextStyle(fontSize: 11, color: cMute),
              ),
            ],
          ),
        ),
      ],
    );
    return _popover(context, body, popW, scr);
  }

  /// Popover menempel di tombol Affiliasi (muncul di bawahnya, atau di atasnya
  /// bila ruang bawah kurang), dengan panah menunjuk ke tombol.
  Widget _popover(BuildContext context, Widget body, double w, Size scr) {
    final a = widget.anchor;
    if (a == null) {
      // tombol tidak ditemukan -> tengah layar
      return Material(
        type: MaterialType.transparency,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: w,
              maxHeight: scr.height * 0.92,
            ),
            child: Material(
              color: cSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              clipBehavior: Clip.antiAlias,
              child: body,
            ),
          ),
        ),
      );
    }
    const m = 12.0, gap = 6.0;
    final pad = MediaQuery.paddingOf(context);
    final spaceBelow =
        scr.height - a.bottom - pad.bottom - m - gap - _kTipArrowH;
    final spaceAbove = a.top - pad.top - m - gap - _kTipArrowH;
    final below = spaceBelow >= 460 || spaceBelow >= spaceAbove;
    final maxH = max(240.0, below ? spaceBelow : spaceAbove);
    final left = a.left.clamp(m, max(m, scr.width - w - m)).toDouble();
    final arrowX = (a.center.dx - left).clamp(24.0, w - 24).toDouble();
    final dark = isDark;
    final fill = cSurface;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(context),
            ),
          ),
          Positioned(
            left: left,
            width: w,
            top: below ? a.bottom + gap : null,
            bottom: below ? null : scr.height - a.top + gap,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (_, v, child) => Opacity(
                opacity: v,
                child: Transform.scale(
                  scale: 0.94 + 0.06 * v,
                  alignment: Alignment(((arrowX / w) * 2) - 1, below ? -1 : 1),
                  child: child,
                ),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _TipShadow(
                          arrowX: arrowX,
                          below: below,
                          dark: dark,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(
                      top: below ? _kTipArrowH : 0,
                      bottom: below ? 0 : _kTipArrowH,
                    ),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: fill,
                        border: Border.all(color: cLine, width: 0.5),
                        borderRadius: BorderRadius.circular(_kTipRadius + 4),
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: maxH),
                        child: body,
                      ),
                    ),
                  ),
                  Positioned(
                    left: arrowX - _kTipArrowW / 2,
                    top: below ? 0.0 : null,
                    bottom: below ? null : 0.0,
                    child: CustomPaint(
                      size: const Size(_kTipArrowW, _kTipArrowH),
                      painter: _Arrow(fill, up: below),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tombol tutup bulat: berubah merah saat disentuh / ditekan / di-hover mouse.
class _CloseDot extends StatefulWidget {
  const _CloseDot({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_CloseDot> createState() => _CloseDotState();
}

class _CloseDotState extends State<_CloseDot> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFEF4444);
    final on = _hover || _down;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTap: () async {
          // jeda singkat supaya warna merah sempat terlihat saat ketuk
          await Future<void>.delayed(const Duration(milliseconds: 90));
          if (mounted) widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on
                ? red.withValues(alpha: 0.14)
                : cLine.withValues(alpha: 0.8),
            shape: BoxShape.circle,
          ),
          child: Icon(CupertinoIcons.xmark, size: 14, color: on ? red : cSub),
        ),
      ),
    );
  }
}

// ============================================================================
// TEKS TOOLTIP PROGRAM & BIAYA (muncul saat tombol program disentuh / diarahkan)
// ============================================================================
class _TileTip {
  const _TileTip(this.group, this.what, this.when, this.rows);
  final String group, what, when;
  final List<MapEntry<String, String>> rows;
}

// key -> (Apa ini?, Pilih jika). Kunci program opsional = TtOpt.name.
const Map<String, (String, String)> _kTipTexts = {
  'gmv': (
    'Diskon yang mengurangi komisi platform kategori ini (Reguler atau Mall). Besarnya '
        'ditentukan oleh persentase pengeluaran GMV Max terhadap GMV, status bergabung '
        'Growth Xtra (GXP), dan jenis pesanan (GMV Max / non GMV Max). Nilainya berbeda '
        'untuk tiap kategori; komisi setelah diskon tidak kurang dari 0%.',
    'Toko Anda memakai iklan GMV Max dan kondisinya cocok dengan salah satu dari 5 mode. '
        'Hanya satu mode yang bisa aktif.',
  ),
  'gxp': (
    'Program opsional Growth Xtra (GXP). Seller membayar biaya layanan berupa persen dari '
        'harga produk (setelah diskon seller). Tarifnya mengikuti kategori.',
    'Toko Anda bergabung di Growth Xtra. Tidak bisa dipakai bersamaan dengan GXP Super '
        '(pilih salah satu).',
  ),
  'gxpSuper': (
    'Versi Super dari Growth Xtra. Biaya layanan berupa persen dari harga produk dengan '
        'batas maksimal per item. Tarif dan batasnya mengikuti kategori.',
    'Toko Anda bergabung di Growth Xtra Super. Tidak bisa dipakai bersamaan dengan GXP biasa.',
  ),
  'sap': (
    'Program akselerator SAP. Seller membayar biaya layanan SAP berupa persen dari harga '
        'produk (Basic, Tier 1, atau Tier 2 sesuai GMV toko 30 hari terakhir), dan komisi '
        'afiliasi untuk program ini harus berada di antara batas bawah dan batas atas kategori.',
    'Toko Anda ikut program SAP. Pilih tingkat sesuai GMV toko, lalu isi komisi afiliasi di '
        'kolom Affiliasi (kosong = batas bawah).',
  ),
  'live': (
    'Biaya Live Special: persen dari harga produk pada pesanan yang terjadi lewat program '
        'ini, dengan batas maksimal per item.',
    'Produk Anda dijual lewat program Live Special.',
  ),
  'preOrder': (
    'Biaya layanan untuk produk pre-order (waktu kirim lebih lama dari biasa), berupa persen '
        'dari harga produk.',
    'Produk yang Anda jual berstatus pre-order.',
  ),
  'retur': (
    'Biaya tetap per pesanan yang dikembalikan (retur) oleh pembeli.',
    'Ingin memperhitungkan biaya satu pengembalian ke dalam hitungan per pcs.',
  ),
  'ship': (
    'Ongkir yang ditanggung seller, dihitung per paket dari tabel tarif layanan Standard, '
        'Economy, Cargo, atau Instan / Same Day. Tarif tergantung asal pengiriman dan berat paket '
        '(Instan / Same Day berlaku untuk semua jarak).',
    'Anda memberi gratis ongkir atau menanggung ongkir pembeli. Pilih layanan, asal pengiriman, '
        'dan rentang berat paket.',
  ),
  'pph': (
    'Potongan pajak PPh 22 yang dipungut marketplace dari harga jual (persen kecil dari nilai '
        'transaksi).',
    'Toko Anda dikenai pemotongan PPh 22 oleh TikTok Shop sesuai status pajak toko.',
  ),
};

// ============================================================================
// PERBANDINGAN: brand ini di layar "Bandingkan" (perbandingan.dart).
// UI-nya adalah layar kalkulator ini sendiri dalam mode tertanam (embed):
// status toko, kategori, saran harga jual, program & biaya tambahan. Modal,
// harga jual, biaya lain dan affiliasi dipakai bersama; sisanya disimpan
// sendiri oleh Bandingkan (file bandingkan_tiktok.json).
// ============================================================================
class TikTokCompare extends BrandCompare {
  @override
  String get id => 'tiktok';
  @override
  String get nama => 'TikTok Shop';
  @override
  Color get warna => const Color(0xFF111111);

  @override
  Widget editor(BuildContext context) =>
      TikTokCalculatorScreen(key: ValueKey('cmp-$id'), embed: embed);
}

// ============================================================================
// HITUNG MASSAL: TikTok Shop di layar "Hitung Massal" (hitung_massal.dart).
// Memakai _computeFees / _sellerLines / _profitAt yang SAMA dengan kalkulator
// satuan. Semua biaya opsional kalkulator satuan ikut: diskon komisi GMV Max
// (5 mode, pilih satu), GXP / GXP Super, SAP, Live Special, pre-order,
// pengembalian, ongkir ditanggung seller, PPh 22, dan biaya tambahan sendiri.
// ============================================================================
class TikTokBulk extends BulkEngine {
  final TtFeeDb _db = TtFeeDb.instance;
  List<TtFeeCategory>? _src;
  List<BulkCat> _kat = const [];

  @override
  String get id => 'tiktokshop';
  @override
  String get nama => 'TikTok Shop';

  @override
  Future<void> ensureLoaded() => _db.ensureLoaded();
  @override
  bool get ready => _db.ready;
  @override
  String? get error => _db.error;

  static String _label(TtFeeCategory c) => c.path.join(' › ');

  @override
  List<BulkCat> get kategori {
    if (!identical(_src, _db.categories)) {
      _src = _db.categories;
      _kat = [
        for (final c in _db.categories) BulkCat(label: _label(c), nama: c.name),
      ];
    }
    return _kat;
  }

  @override
  List<String> get statusKode => const ['reguler', 'mall'];

  @override
  Map<String, String> get statusAlias => const {'tiktok_mall': 'mall'};


  @override
  List<BulkWajib> get wajib => const [
    BulkWajib('Komisi platform', 'Persen dari harga menurut kategori, tarif Reguler atau Mall sesuai status toko.'),
    BulkWajib('Komisi dinamis', 'Biaya tambahan bila kategori memilikinya di data tarif.'),
    BulkWajib('Biaya layanan Mall', 'Hanya untuk toko Mall.'),
    BulkWajib('Biaya proses pesanan', 'Biaya tetap per pesanan, mengikuti data tarif TikTok Shop.'),
  ];

  /// Mode diskon komisi GMV Max (sama dengan _kGmvModes di kalkulator satuan).
  static const List<String> _gmvLabel = [
    'GMV Max <3% · Belum GXP',
    'GMV Max <3% · Non GMV Max · GXP',
    'GMV Max <3% · Pesanan GMV Max · GXP',
    'GMV Max ≥3% · Belum GXP',
    'GMV Max ≥3% · Sudah GXP',
  ];
  static const List<String> _gmvKet = [
    'Diskon komisi GMV Max <3%, pesanan GMV Max, toko belum bergabung GXP.',
    'Diskon komisi GMV Max <3%, pesanan non GMV Max, toko sudah bergabung GXP (GXP ikut diaktifkan otomatis).',
    'Diskon komisi GMV Max <3%, pesanan GMV Max, toko sudah bergabung GXP (GXP ikut diaktifkan otomatis).',
    'Diskon komisi GMV Max ≥3%, semua pesanan, toko belum bergabung GXP.',
    'Diskon komisi GMV Max ≥3%, semua pesanan, toko sudah bergabung GXP (GXP ikut diaktifkan otomatis).',
  ];

  @override
  List<BulkProgram> get program => [
    for (var n = 0; n < _gmvLabel.length; n++)
      BulkProgram(
        'gmv_max_${n + 1}',
        '${_gmvKet[n]} Pilih salah satu mode.',
        grup: 'gmv',
        label: _gmvLabel[n],
      ),
    const BulkProgram('gxp', 'Growth Xtra (GXP). Tidak bisa bersamaan dengan GXP Super.', grup: 'gxp', label: 'Growth Xtra (GXP)'),
    const BulkProgram('gxp_super', 'Growth Xtra Super. Tidak bisa bersamaan dengan GXP.', grup: 'gxp', label: 'Growth Xtra Super'),
    const BulkProgram('sap', 'Program SAP, tingkat Basic.', grup: 'sap', label: 'SAP Basic'),
    const BulkProgram('sap_tier1', 'Program SAP, tingkat 1.', grup: 'sap', label: 'SAP Tier 1'),
    const BulkProgram('sap_tier2', 'Program SAP, tingkat 2.', grup: 'sap', label: 'SAP Tier 2'),
    const BulkProgram('live_special', 'Live Special.', label: 'Live Special'),
    const BulkProgram('preorder', 'Produk pre-order.', label: 'Pre-order'),
    const BulkProgram('retur', 'Biaya pengembalian.', label: 'Biaya pengembalian'),
    const BulkProgram('ongkir_seller', 'Ongkir ditanggung seller: tarif tetap per paket menurut layanan, asal, dan berat produk.', label: 'Ongkir ditanggung seller'),
    const BulkProgram('pph22', 'PPh 22.', label: 'PPh 22'),
  ];

  @override
  List<BulkOpsi> opsi(BulkSetting s) {
    if (!s.program.contains('ongkir_seller') || _db.ship.isEmpty) return const [];
    final t = _db.ship.firstWhere(
      (x) => x.title == s.pilih['ongkir_layanan'],
      orElse: () => _db.ship.first,
    );
    return [
      BulkOpsi('ongkir_layanan', 'Ongkir: layanan pengiriman', [for (final x in _db.ship) x.title], hanyaJika: 'ongkir_seller'),
      BulkOpsi('ongkir_asal', 'Ongkir: asal pengiriman', t.origins, hanyaJika: 'ongkir_seller'),
    ];
  }

  @override
  String? get catatanProgram =>
      'Ongkir ditanggung seller: kolom berat di tabel tarif dipilih otomatis dari berat_gram '
      'tiap produk. Berat kosong = ongkir tidak dihitung (baris diberi peringatan).';

  /// Biaya tambahan dari pengaturan Hitung Massal (platform / seller).
  List<TtCustomFee> _biaya(BulkInput i, bool seller) => [
    for (var n = 0; n < i.biaya.length; n++)
      if (i.biaya[n].seller == seller)
        TtCustomFee(
          id: 'massal_$n',
          name: i.biaya[n].nama,
          seller: seller,
          pct: i.biaya[n].persen,
          value: i.biaya[n].nilai,
          cap: i.biaya[n].cap,
        ),
  ];

  @override
  BulkCalc hitung(BulkInput i) {
    final p = i.program;
    cekProgram(p, awalan: const ['sap_']);
    if (p.contains('gxp') && p.contains('gxp_super')) {
      throw BulkError('gxp dan gxp_super tidak bisa dipakai bersamaan.');
    }
    final cat = _db.categories[cariKategori(i.kategori, id: i.idKategori)];
    final warn = <String>[];

    final mall = i.status == 'mall';

    // SAP: sap / sap_basic / sap_tier1 / sap_tier2 -> tingkat 0 / 0 / 1 / 2.
    final sp = [
      for (final k in p)
        if (k == 'sap' || k.startsWith('sap_')) k,
    ];
    if (sp.length > 1) {
      throw BulkError('pilih satu tingkat SAP saja (${sp.join(', ')}).');
    }
    var sapTier = 0;
    if (sp.isNotEmpty) {
      switch (sp.first) {
        case 'sap':
        case 'sap_basic':
          sapTier = 0;
        case 'sap_tier1':
          sapTier = 1;
        case 'sap_tier2':
          sapTier = 2;
        default:
          throw BulkError(
            'tingkat SAP "${sp.first}" tidak dikenal. Pilihan: sap, sap_tier1, sap_tier2.',
          );
      }
    }

    // Diskon komisi GMV Max: pilih satu mode (gmv_max_1 .. gmv_max_5).
    final gm = [
      for (final k in p)
        if (k.startsWith('gmv_max_')) k,
    ];
    if (gm.length > 1) {
      throw BulkError('pilih satu mode GMV Max saja (${gm.join(', ')}).');
    }
    var gmvMode = -1;
    if (gm.isNotEmpty) {
      final n = int.tryParse(gm.first.substring('gmv_max_'.length));
      if (n == null || n < 1 || n > _kGmvModes.length) {
        throw BulkError(
          'mode GMV Max "${gm.first}" tidak dikenal. Pilihan: gmv_max_1 sampai gmv_max_${_kGmvModes.length}.',
        );
      }
      gmvMode = n - 1;
    }

    final opts = <TtOpt>{
      if (p.contains('gxp')) TtOpt.gxp,
      if (p.contains('gxp_super')) TtOpt.gxpSuper,
      if (sp.isNotEmpty) TtOpt.sap,
      if (p.contains('live_special')) TtOpt.live,
      if (p.contains('preorder')) TtOpt.preOrder,
      if (p.contains('retur')) TtOpt.retur,
    };
    // Mode GMV Max "sudah bergabung GXP": GXP ikut menyala (sama dengan kalkulator
    // satuan); kategori tanpa GXP / GXP Super tidak bisa memakai mode ini.
    if (gmvMode >= 0 && _kGmvModes[gmvMode].needsGxp) {
      if (cat.gxp == null && cat.gxpSuper == null) {
        warn.add('Mode GMV Max "sudah bergabung GXP" tidak berlaku: kategori ini tidak ikut GXP (diskon GMV Max diabaikan).');
        gmvMode = -1;
      } else if (!opts.contains(TtOpt.gxp) && !opts.contains(TtOpt.gxpSuper)) {
        final o = cat.gxp != null ? TtOpt.gxp : TtOpt.gxpSuper;
        opts.add(o);
        warn.add('Mode GMV Max "sudah bergabung GXP": ${o.title} diaktifkan otomatis.');
      }
    }
    for (final o in opts) {
      if (_optRate(o, cat, sapTier) == null) {
        warn.add('${o.title} tidak tersedia untuk kategori ini (diabaikan).');
      }
    }
    final pph = p.contains('pph22');
    if (pph && _db.opt.pph22 == null) {
      warn.add('PPh 22 tidak ada di data tarif (diabaikan).');
    }

    // Komisi affiliasi: bila SAP aktif, dibatasi ke rentang SAP kategori
    // (kosong = batas bawah), sama dengan _effAff di kalkulator satuan.
    var aff = i.aff ?? 0;
    final s = cat.sap;
    if (opts.contains(TtOpt.sap) && s != null) {
      final v = i.aff ?? s.low;
      final c = v.clamp(s.low, s.high).toDouble();
      if (c != v) {
        warn.add('Affiliasi disesuaikan ke rentang SAP kategori (${s.low}–${s.high}%).');
      }
      aff = c;
    }

    // Ongkir ditanggung seller: tarif dari layanan x asal x berat produk.
    TtFeeRate? ship;
    var shipNote = '';
    if (p.contains('ongkir_seller')) {
      final tabel = _db.ship;
      if (tabel.isEmpty) {
        warn.add('Tarif ongkir tidak ada di data biaya (diabaikan).');
      } else if (i.berat == null) {
        warn.add('berat_gram kosong: ongkir ditanggung seller tidak dihitung.');
      } else {
        final t = tabel.firstWhere(
          (x) => x.title == i.pilih['ongkir_layanan'],
          orElse: () => tabel.first,
        );
        final pa = i.pilih['ongkir_asal'];
        final asal = (pa != null && t.rows.containsKey(pa)) ? pa : t.origins.first;
        final k = t.weights.length == 1 ? 0 : _bucketBeratGram(t.weights, i.berat!);
        final v = k == null ? null : t.rows[asal]![k];
        if (k == null || v == null) {
          warn.add(
            'Tarif ongkir ${t.title} dari $asal untuk berat ${i.berat!.round()} g '
            'tidak tersedia (diabaikan).',
          );
        } else {
          ship = TtFeeRate(0, flat: v);
          shipNote = '${t.title} · dari $asal · ${t.weights[k]} · tarif tetap per paket';
        }
      }
    }

    final cfg = _Cfg(
      ship: ship,
      shipNote: shipNote,
      platform: _biaya(i, false),
      seller: _biaya(i, true),
      cat: cat,
      procRate: _db.opt.proses,
      affPct: aff,
      mall: mall,
      gmv: gmvMode,
      opts: opts,
      sapTier: sapTier,
      pph: pph,
    );

    final sell = i.sell, modal = i.modal, extra = i.extra;
    final seller = _sellerLines(sell, cfg);
    final net = max(sell - _sumFees(seller), 0.0);
    final lines = [...seller, ..._computeFees(net, cfg)];
    final profit = _profitAt(sell, modal, extra, cfg);
    return BulkCalc(
      kategori: _label(cat),
      sell: sell,
      modal: modal,
      extra: extra,
      laba: profit,
      rincian: [
        for (final l in lines)
          (label: l.label, amount: l.amount, grup: l.group, note: l.note),
      ],
      peringatan: warn,
    );
  }
}

/// Pilih kolom berat tabel ongkir dari berat produk (gram). Label kolom dibaca
/// longgar: "0-1 kg", "1,01 - 2 kg", "> 5 kg", "500 gr". null = label tak
/// terbaca atau berat di luar rentang.
int? _bucketBeratGram(List<String> labels, double gram) {
  int? terbaik, terbuka;
  var hiTerbaik = double.infinity;
  for (var k = 0; k < labels.length; k++) {
    final t = labels[k].toLowerCase();
    final gramSatuan = !t.contains('kg') && (t.contains('gr') || RegExp(r'\dg\b|\d\s+g\b').hasMatch(t));
    final skala = gramSatuan ? 1.0 : 1000.0;
    final angka = <double>[];
    for (final m in RegExp(r'\d+(?:[.,]\d+)?').allMatches(t)) {
      var x = m.group(0)!;
      if (gramSatuan && RegExp(r'^\d{1,3}\.\d{3}$').hasMatch(x)) x = x.replaceAll('.', '');
      final v = double.tryParse(x.replaceAll(',', '.'));
      if (v != null) angka.add(v);
    }
    if (angka.isEmpty) continue;
    final terbukaLabel = RegExp(r'[>≥+]|lebih|di ?atas').hasMatch(t) && angka.length == 1;
    if (terbukaLabel) {
      if (gram > angka.first * skala) terbuka = k;
      continue;
    }
    final hi = angka.last * skala;
    if (gram <= hi + 1e-9 && hi < hiTerbaik) {
      hiTerbaik = hi;
      terbaik = k;
    }
  }
  return terbaik ?? terbuka;
}
