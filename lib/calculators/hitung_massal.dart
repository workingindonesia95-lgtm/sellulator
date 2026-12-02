// hitung_massal.dart — layar "Hitung Massal" Sellulator.
//
// Letak file: lib/calculators/hitung_massal.dart
//
// Alur: unduh template Excel -> isi -> unggah .xlsx / .csv -> pra-cek otomatis
// (baris salah ditandai sebelum dihitung) -> hitung serentak -> pratinjau ->
// unduh Excel hasil (+ sheet Baris_Bermasalah).
//
// Rumusnya BUKAN rumus kedua: tiap platform dihitung oleh BulkEngine di file
// kalkulatornya (ShopeeBulk, LazadaBulk, ...) yang memanggil fungsi hitung yang
// sama dengan kalkulator satuan (cap maksimal per biaya + pembulatan rupiah).
//
// Kolom file (sheet "Input" / CSV). URUTAN BEBAS, dibaca dari nama judulnya; kolom
// lain (nama produk, warna, dll.) diabaikan:
//   nama_produk | platform | kategori | id_kategori | berat_gram | modal |
//   harga_jual | afiliasi_persen | biaya_tambahan_sku
// Wajib: modal, harga_jual, dan kategori atau id_kategori.
// Status toko, program / biaya opsional, affiliasi bawaan, dan biaya tambahan
// (platform / voucher) ditentukan di aplikasi per platform (kartu "Pengaturan
// platform"), disimpan di perangkat, bukan di Excel.
// Kolom hasil yang ditambahkan di sebelah kanan saat diunduh:
//   kategori_dipakai | total_potongan | estimasi_dana_diterima | laba_bersih |
//   margin_persen | [satu kolom per biaya opsional terpilih, mis.
//   "Promo XTRA 7% maks Rp6.000" berisi nominalnya] | rincian_potongan | peringatan | status_baris | keterangan_error
// Semua angka dihitung PER PCS (sama dengan kalkulator satuan).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show FontFeature, PointerDeviceKind;

import 'package:archive/archive.dart';
import 'package:excel/excel.dart' as xl;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoActivityIndicator,
        CupertinoAlertDialog,
        CupertinoDialogAction,
        CupertinoSlidingSegmentedControl,
        CupertinoSwitch,
        CupertinoTextField,
        showCupertinoDialog,
        showCupertinoModalPopup;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../app/palette.dart'
    show accent, cBg, cLine, cMute, cSub, cSurface, cSurface2, cText, syncPalette;
import '../widgets/ios_toast.dart';
import '../widgets/title_back_button.dart' show TitleBackSlot, titleBackDesktop;
import 'akulaku_calculator.dart' show AkulakuBulk;
import 'blibli_calculator.dart' show BlibliBulk;
import 'compare_brand.dart' show cmpRp;
import 'lazada_calculator.dart' show LazadaBulk;
import 'massal_engine.dart';
import 'shopee_calculator.dart' show ShopeeBulk;
import 'tiktokshop_calculator.dart' show TikTokBulk;

/// Batas aman baris per unggahan (supaya aplikasi tidak hang).
const int kMaksBarisMassal = 1000;

/// Jumlah baris platform yang diisi otomatis di template per-platform.
const int _kBarisIsiOtomatis = 200;

// ============================================================================
// DAFTAR PLATFORM
// ============================================================================
class _Platform {
  const _Platform(this.id, this.nama, this.alias, this.warna);
  final String id;
  final String nama;
  final List<String> alias; // sudah dalam bentuk bulkNorm
  final Color warna; // warna brand (header template, pilihan brand)
}

const List<_Platform> _kPlatform = [
  _Platform('shopee', 'Shopee', ['shopee'], Color(0xFFEE4D2D)),
  _Platform('lazada', 'Lazada', ['lazada'], Color(0xFF0F146D)),
  _Platform('tiktokshop', 'TikTok Shop', ['tiktokshop', 'tiktok', 'tt'], Color(0xFFFE2C55)),
  _Platform('blibli', 'Blibli', ['blibli', 'bli'], Color(0xFF0095DA)),
  _Platform('akulaku', 'Akulaku', ['akulaku', 'aku'], Color(0xFFE5242B)),
];

// ============================================================================
// LOGO PLATFORM (dari asset) & TOMBOL TUTUP
// ============================================================================

/// Logo platform dari folder asset (assets/marketplace/ atau assets/images/).
/// File dicari otomatis lewat AssetManifest: nama file yang memuat nama /
/// id platform (mis. "tiktokshop.png", "logo_shopee.webp"). Bila tidak ada
/// yang cocok, tampil huruf pertama seperti sebelumnya.
class _LogoPlatform extends StatelessWidget {
  const _LogoPlatform(this.p, {this.ukuran = 46});
  final _Platform p;
  final double ukuran;

  static Future<List<String>>? _daftar;

  static Future<List<String>> _muatDaftar() async {
    final m = await AssetManifest.loadFromAssetBundle(rootBundle);
    return m.listAssets();
  }

  static String _norm(String t) => t.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String? _cari(List<String> semua, _Platform p) {
    final kunci = <String>{
      _norm(p.id),
      _norm(p.nama),
      for (final a in p.alias)
        if (a.length >= 4) _norm(a),
    };
    String? terbaik;
    var skorTerbaik = -1;
    for (final a in semua) {
      final lo = a.toLowerCase();
      if (!(lo.startsWith('assets/marketplace/') || lo.startsWith('assets/images/'))) continue;
      if (!RegExp(r'\.(png|webp|jpe?g)$').hasMatch(lo)) continue;
      final nama = _norm(pth.basenameWithoutExtension(lo));
      if (!kunci.any(nama.contains)) continue;
      var skor = 0;
      if (lo.startsWith('assets/marketplace/')) skor += 2;
      if (nama.contains('logo')) skor += 2;
      if (nama.contains('icon') || nama.contains('ikon')) skor += 1;
      if (nama == _norm(p.id)) skor += 1;
      if (skor > skorTerbaik) {
        skorTerbaik = skor;
        terbaik = a;
      }
    }
    return terbaik;
  }

  @override
  Widget build(BuildContext context) {
    final huruf = Container(
      width: ukuran,
      height: ukuran,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: p.warna, borderRadius: BorderRadius.circular(ukuran * 0.28)),
      child: Text(
        p.nama.substring(0, 1),
        style: TextStyle(fontSize: ukuran * 0.48, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
    return FutureBuilder<List<String>>(
      future: _daftar ??= _muatDaftar(),
      builder: (context, snap) {
        final path = snap.hasData ? _cari(snap.data!, p) : null;
        if (path == null) return huruf;
        return ClipRRect(
          borderRadius: BorderRadius.circular(ukuran * 0.28),
          child: Image.asset(
            path,
            width: ukuran,
            height: ukuran,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) => huruf,
          ),
        );
      },
    );
  }
}

/// Tombol X di pojok kartu: abu-abu, berubah merah saat disentuh / disorot
/// mouse.
class _TombolTutup extends StatefulWidget {
  const _TombolTutup({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_TombolTutup> createState() => _TombolTutupState();
}

class _TombolTutupState extends State<_TombolTutup> {
  bool _aktif = false;

  @override
  Widget build(BuildContext context) {
    const merah = Color(0xFFFF3B30);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _aktif = true),
      onExit: (_) => setState(() => _aktif = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _aktif = true),
        onTapCancel: () => setState(() => _aktif = false),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _aktif ? merah.withValues(alpha: 0.14) : cSurface2,
            ),
            child: Icon(Icons.close_rounded, size: 19, color: _aktif ? merah : cMute),
          ),
        ),
      ),
    );
  }
}

String? _idPlatform(String raw) {
  final q = bulkNorm(raw);
  if (q.isEmpty) return null;
  for (final p in _kPlatform) {
    if (p.alias.contains(q)) return p.id;
  }
  return null;
}

// ============================================================================
// PEMBACA FILE (xlsx via archive+xml, csv manual)
// ============================================================================

/// Satu sel. [num] = sel angka asli Excel (nilai memakai titik desimal).
class _C {
  const _C(this.t, {this.num = false});
  final String t;
  final bool num;
}

typedef _BarisMentah = ({int no, List<_C> sel});

class _Lembar {
  _Lembar(this.nama, this.baris);
  final String nama;
  final List<_BarisMentah> baris;
}

String _angkaStr(double d) {
  final r = double.parse(d.toStringAsFixed(8));
  if (r == r.roundToDouble() && r.abs() < 1e15) return r.toInt().toString();
  return r.toStringAsFixed(8).replaceFirst(RegExp(r'0+$'), '');
}

int _kolomIdx(String huruf) {
  var n = 0;
  for (final u in huruf.codeUnits) {
    n = n * 26 + (u - 64);
  }
  return n - 1;
}

List<_Lembar> _bacaXlsx(List<int> bytes) {
  final zip = ZipDecoder().decodeBytes(bytes);
  final files = {
    for (final f in zip.files)
      if (f.isFile) f.name: f,
  };
  XmlDocument xml(String p) =>
      XmlDocument.parse(utf8.decode(files[p]!.content as List<int>));
  Iterable<XmlElement> lokal(XmlNode n, String l) =>
      n.descendants.whereType<XmlElement>().where((e) => e.name.local == l);

  if (!files.containsKey('xl/workbook.xml')) {
    throw const FormatException('Bukan file .xlsx yang valid.');
  }

  // string bersama
  final shared = <String>[];
  if (files.containsKey('xl/sharedStrings.xml')) {
    for (final si in lokal(xml('xl/sharedStrings.xml'), 'si')) {
      shared.add(
        lokal(si, 't')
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

  // gaya persen: sel berformat % disimpan Excel sebagai pecahan (5% = 0.05)
  final pctXf = <bool>[];
  if (files.containsKey('xl/styles.xml')) {
    final st = xml('xl/styles.xml');
    final custom = <int, String>{};
    for (final nf in lokal(st, 'numFmt')) {
      final id = int.tryParse(nf.getAttribute('numFmtId') ?? '');
      if (id != null) custom[id] = nf.getAttribute('formatCode') ?? '';
    }
    final xfs = lokal(st, 'cellXfs').firstOrNull;
    if (xfs != null) {
      for (final xf in xfs.children.whereType<XmlElement>()) {
        final id = int.tryParse(xf.getAttribute('numFmtId') ?? '') ?? 0;
        pctXf.add(id == 9 || id == 10 || (custom[id] ?? '').contains('%'));
      }
    }
  }

  // relasi workbook: id -> file sheet
  final rels = <String, String>{};
  const relPath = 'xl/_rels/workbook.xml.rels';
  if (files.containsKey(relPath)) {
    for (final r in lokal(xml(relPath), 'Relationship')) {
      final id = r.getAttribute('Id');
      final target = r.getAttribute('Target');
      if (id != null && target != null) {
        rels[id] = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      }
    }
  }

  final out = <_Lembar>[];
  final semua = lokal(xml('xl/workbook.xml'), 'sheet').toList();
  // Hanya baca sheet "Input" (template juga punya Petunjuk & Daftar_Kategori
  // yang besar). Tanpa sheet Input, pakai sheet pertama.
  final adaInput = semua.any(
    (s) => bulkKode(s.getAttribute('name') ?? '') == 'input',
  );
  for (final s in semua) {
    final nama = s.getAttribute('name') ?? '';
    if (adaInput && bulkKode(nama) != 'input') continue;
    if (!adaInput && out.isNotEmpty) break;
    final rid = s.attributes
        .where((a) => a.name.local == 'id')
        .map((a) => a.value)
        .firstOrNull;
    final path = rid == null ? null : rels[rid];
    if (path == null || !files.containsKey(path)) continue;

    final baris = <_BarisMentah>[];
    final ref = RegExp(r'^([A-Z]+)(\d+)$');
    var urut = 0;
    for (final row in lokal(xml(path), 'row')) {
      urut++;
      final no = int.tryParse(row.getAttribute('r') ?? '') ?? urut;
      final sel = <_C>[];
      for (final c in row.children.whereType<XmlElement>()) {
        if (c.name.local != 'c') continue;
        final m = ref.firstMatch(c.getAttribute('r') ?? '');
        final idx = m == null ? sel.length : _kolomIdx(m.group(1)!);
        while (sel.length < idx) {
          sel.add(const _C(''));
        }
        final t = c.getAttribute('t') ?? 'n';
        final v = lokal(c, 'v').map((e) => e.innerText).firstOrNull ?? '';
        _C isi;
        switch (t) {
          case 's':
            final k = int.tryParse(v);
            isi = _C(k != null && k < shared.length ? shared[k] : '');
          case 'inlineStr':
            isi = _C(lokal(c, 't').map((e) => e.innerText).join());
          case 'str':
            isi = _C(v);
          case 'b':
            isi = _C(v == '1' ? 'TRUE' : 'FALSE');
          case 'e':
            isi = const _C('');
          default:
            final d = double.tryParse(v);
            final sx = int.tryParse(c.getAttribute('s') ?? '');
            if (d == null) {
              isi = _C(v);
            } else if (sx != null && sx < pctXf.length && pctXf[sx]) {
              isi = _C('${_angkaStr(d * 100)}%');
            } else {
              isi = _C(v, num: true);
            }
        }
        if (sel.length == idx) {
          sel.add(isi);
        } else if (idx < sel.length) {
          sel[idx] = isi;
        }
      }
      baris.add((no: no, sel: sel));
    }
    out.add(_Lembar(nama, baris));
  }
  if (out.isEmpty) throw const FormatException('File tidak punya lembar (sheet).');
  return out;
}

List<_BarisMentah> _bacaCsv(List<int> bytes) {
  var teks = utf8.decode(bytes, allowMalformed: true);
  if (teks.startsWith('\uFEFF')) teks = teks.substring(1);
  // pemisah: yang paling sering muncul di baris pertama (Excel Indonesia: ;)
  final first = teks.split('\n').first;
  final pem = {
    ',': ','.allMatches(first).length,
    ';': ';'.allMatches(first).length,
    '\t': '\t'.allMatches(first).length,
  }.entries.reduce((a, b) => b.value > a.value ? b : a).key;

  final rows = <List<String>>[];
  var row = <String>[];
  final sb = StringBuffer();
  var kutip = false;
  void akhirSel() {
    row.add(sb.toString());
    sb.clear();
  }

  void akhirBaris() {
    akhirSel();
    rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < teks.length; i++) {
    final ch = teks[i];
    if (kutip) {
      if (ch == '"') {
        if (i + 1 < teks.length && teks[i + 1] == '"') {
          sb.write('"');
          i++;
        } else {
          kutip = false;
        }
      } else {
        sb.write(ch);
      }
    } else if (ch == '"') {
      kutip = true;
    } else if (ch == pem) {
      akhirSel();
    } else if (ch == '\n') {
      akhirBaris();
    } else if (ch == '\r') {
      // abaikan; \n yang menutup baris
    } else {
      sb.write(ch);
    }
  }
  if (sb.isNotEmpty || row.isNotEmpty) akhirBaris();

  return [
    for (var i = 0; i < rows.length; i++)
      (no: i + 1, sel: [for (final s in rows[i]) _C(s)]),
  ];
}

// ============================================================================
// PARSE ANGKA
// ============================================================================

/// kosong = sel kosong; nilai null padahal tidak kosong = format salah.
({bool kosong, double? nilai}) _angka(_C c, {bool persen = false}) {
  var s = c.t.trim();
  if (s.isEmpty) return (kosong: true, nilai: null);
  if (c.num) return (kosong: false, nilai: double.tryParse(s));
  s = s.replaceAll(RegExp(r'rp\.?', caseSensitive: false), '');
  if (persen) s = s.replaceAll('%', '');
  s = s.replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty) return (kosong: true, nilai: null);
  final neg = s.startsWith('-');
  if (neg) s = s.substring(1);
  if (!RegExp(r'^[0-9.,]+$').hasMatch(s)) return (kosong: false, nilai: null);
  if (s.contains('.') && s.contains(',')) {
    // pemisah terakhir = desimal
    if (s.lastIndexOf(',') > s.lastIndexOf('.')) {
      s = s.replaceAll('.', '').replaceAll(',', '.');
    } else {
      s = s.replaceAll(',', '');
    }
  } else if (RegExp(r'^\d{1,3}([.,]\d{3})+$').hasMatch(s)) {
    s = s.replaceAll(RegExp(r'[.,]'), ''); // 125.000 / 125,000 = ribuan
  } else {
    s = s.replaceAll(',', '.');
    if ('.'.allMatches(s).length > 1) return (kosong: false, nilai: null);
  }
  final v = double.tryParse(s);
  return (kosong: false, nilai: v == null ? null : (neg ? -v : v));
}

// ============================================================================
// BERAT -> gram. Terima "500", "500 g", "500 gr", "0,5 kg", "2 kilo".
// Angka tanpa satuan dianggap gram, kecuali judul kolomnya berat_kg / berat_kilo
// ([satuanKg] true) maka dianggap kilogram.
// ============================================================================
final RegExp _reSatuanBerat = RegExp(r'^(.*?)\s*(kilogram|kilo|kgs|kg|grams|gram|gr|g)\.?$');

({bool kosong, double? nilai}) _berat(_C c, {bool satuanKg = false}) {
  var t = c.t.trim().toLowerCase();
  if (t.isEmpty) return (kosong: true, nilai: null);
  var kali = satuanKg ? 1000.0 : 1.0;
  if (!c.num) {
    final m = _reSatuanBerat.firstMatch(t);
    if (m != null) {
      t = m.group(1)!.trim();
      kali = m.group(2)!.startsWith('k') ? 1000.0 : 1.0;
    }
  }
  final r = _angka(_C(t, num: c.num));
  if (r.kosong) return (kosong: true, nilai: null);
  return (kosong: false, nilai: r.nilai == null ? null : r.nilai! * kali);
}

// ============================================================================
// MODEL BARIS
// ============================================================================
/// Garis bawah di antara huruf (nama kolom) diganti spasi biasa: "harga_jual" -> "harga jual".
String _rapiTeks(String t) =>
    t.replaceAllMapped(RegExp(r'(?<=[A-Za-z0-9])_(?=[A-Za-z0-9])'), (_) => ' ');

class _Baris {
  _Baris(this.no);

  final int no; // nomor baris di file (1 = header)
  String nama = '';
  String platformTeks = '';
  String platformId = '';
  String kategori = '';
  String idKategori = '';
  double? sell, modal, extra, aff, berat;
  String rawSell = '', rawModal = '', rawExtra = '', rawAff = '', rawBerat = '';

  /// Program per produk dari Excel. null = kosong (ikut pengaturan aplikasi).
  bool? po; // pre-order: true = ya, false = tidak
  int? spay; // SPayLater: 0 = tidak dipakai, N = tenor N bulan
  String rawPo = '', rawSpay = '';

  final List<String> pra = []; // masalah hasil pra-cek
  String? errorHitung;
  BulkCalc? hasil;
  List<String> catatan = const []; // catatan pemilihan kategori dari mesin

  bool get error => pra.isNotEmpty || errorHitung != null;
  /// Peringatan mesin + catatan pemilihan kategori.
  List<String> get semuaPeringatan => [
    for (final t in [...catatan, ...(hasil?.peringatan ?? const <String>[])]) _rapiTeks(t),
  ];

  /// Untung / Rugi / Impas (null bila belum dihitung).
  String? get hasilLabel {
    final h = hasil;
    if (h == null) return null;
    final l = h.laba.round();
    return l > 0 ? 'Untung' : (l < 0 ? 'Rugi' : 'Impas');
  }
  /// Batas margin (laba / harga jual, %) untuk status untung.
  static const double batasTipis = 5, batasTinggi = 15;

  /// Rugi / Impas / Untung tipis / Untung sedang / Untung tinggi
  /// (null bila belum dihitung). Dipakai untuk badge, warna, dan filter.
  String? get statusLabel {
    final h = hasil;
    if (h == null) return null;
    final l = h.laba.round();
    if (l < 0) return 'Rugi';
    if (l == 0) return 'Impas';
    if (h.margin < batasTipis) return 'Untung tipis';
    if (h.margin < batasTinggi) return 'Untung sedang';
    return 'Untung tinggi';
  }
  bool get rugi => hasilLabel == 'Rugi';
  bool get perhatian => !error && semuaPeringatan.isNotEmpty;
  bool get ok => !error && !perhatian && hasil != null;
  bool get layakHitung => pra.isEmpty;

  String get label => nama.isEmpty ? 'Baris $no' : nama;
  String get keteranganError => _rapiTeks(pra.isNotEmpty ? pra.join(' · ') : (errorHitung ?? ''));
}

/// Nama kolom yang dikenali (setelah bulkKode). Urutan kolom di file BEBAS,
/// kolom lain (mis. nama produk, warna, stok) boleh ada dan diabaikan.
const Map<String, List<String>> _kAliasKolom = {
  'nama': ['nama_produk', 'nama', 'produk', 'sku', 'nama_sku', 'nama_barang', 'judul', 'title'],
  'platform': ['platform', 'marketplace'],
  'harga': ['harga_jual', 'harga', 'harga_jual_per_pcs', 'harga_jual_per_unit'],
  'hpp': ['modal', 'hpp', 'harga_modal', 'harga_pokok', 'harga_pokok_penjualan'],
  'kategori': ['kategori', 'nama_kategori', 'kategori_produk', 'kategori_atau_tier', 'category'],
  'idkat': ['id_kategori', 'kategori_id', 'kode_kategori', 'category_id', 'id_category'],
  'berat': ['berat_gram', 'berat', 'berat_produk', 'berat_gr', 'berat_g', 'berat_kg', 'berat_kilo', 'berat_kilogram', 'weight'],
  'extra': ['biaya_tambahan_sku', 'biaya_tambahan', 'biaya_lain', 'biaya_lain_per_pcs'],
  'aff': ['afiliasi_persen', 'affiliasi_persen', 'afiliasi', 'affiliasi', 'komisi_afiliasi'],
  // Program per produk: terisi = menimpa pengaturan aplikasi, kosong = ikut aplikasi.
  'po': ['pre_order', 'preorder', 'po', 'produk_pre_order', 'status_pre_order', 'pre_order_ya_tidak'],
  'spay': [
    'spaylater', 'spay_later', 'tenor_spaylater', 'spaylater_tenor', 'tenor_spay',
    'cicilan_spaylater', 'spaylater_bulan', 'spaylater_xtra',
  ],
};

/// Kode program pre-order milik mesin brand ini (null = brand tidak punya).
String? _kodePreOrder(BulkEngine m) {
  for (final p in m.program) {
    if (bulkNorm(p.kode).contains('preorder')) return p.kode;
  }
  return null;
}

/// Tenor SPayLater (bulan) yang tersedia di mesin brand ini, urut kecil ke besar.
List<int> _tenorSpayMesin(BulkEngine m) {
  final t = <int>{};
  for (final p in m.program) {
    if (!p.kode.startsWith('spaylater_')) continue;
    final n = int.tryParse(p.kode.substring('spaylater_'.length));
    if (n != null && n > 0) t.add(n);
  }
  return t.toList()..sort();
}

/// Sel ya / tidak. kosong = ikut aplikasi; nilai null = teks tidak dikenali.
({bool kosong, bool? nilai}) _yaTidak(String t) {
  final s = t.trim().toLowerCase();
  if (s.isEmpty) return (kosong: true, nilai: null);
  if (s == '-') return (kosong: false, nilai: false);
  final n = bulkNorm(s);
  if (const {'ya', 'y', 'iya', 'yes', 'true', '1', 'aktif', 'on', 'ada', 'pakai', 'po'}.contains(n)) {
    return (kosong: false, nilai: true);
  }
  if (const {'tidak', 'tdk', 'no', 'n', 'false', '0', 'nonaktif', 'off', 'tanpa', 'bukan', 'non'}.contains(n)) {
    return (kosong: false, nilai: false);
  }
  return (kosong: false, nilai: null);
}

/// Sel tenor SPayLater: kosong = ikut aplikasi, 0 = tidak dipakai, N = N bulan.
/// nilai null = teks tidak dikenali. Menerima 6, "6 bulan", "6x", "spaylater_6".
({bool kosong, int? nilai}) _tenorSpay(String t) {
  var s = t.trim().toLowerCase();
  if (s.isEmpty) return (kosong: true, nilai: null);
  if (s == '-') return (kosong: false, nilai: 0);
  if (const {'tidak', 'tdk', 'no', 'false', 'off', 'nonaktif', 'tanpa', 'non'}.contains(bulkNorm(s))) {
    return (kosong: false, nilai: 0);
  }
  s = s.replaceFirst(RegExp(r'^spay\s*later[\s_\-]*'), '');
  final m = RegExp(r'^(\d{1,2})(?:[.,]0+)?\s*(?:bulan|bln|x|b)?$').firstMatch(s);
  if (m == null) return (kosong: false, nilai: null);
  return (kosong: false, nilai: int.parse(m.group(1)!));
}

/// Kolom lama yang sekarang diatur di aplikasi. Kalau masih ada di file,
/// diabaikan (dan user diberi tahu).
const List<String> _kKolomPindah = [
  'status_toko', 'status', 'tipe_toko', 'tier', 'opsi_program', 'program', 'opsi',
];

class _HasilBaca {
  _HasilBaca(this.baris, this.dilewati, this.diabaikan);
  final List<_Baris> baris;
  final int dilewati; // baris kosong yang diabaikan
  final List<String> diabaikan; // kolom status/program yang tidak dipakai
}

/// Baca baris mentah -> daftar baris + pra-cek. [platformBawaan] dipakai bila
/// file tidak punya kolom platform atau selnya kosong. Lempar FormatException
/// untuk masalah tingkat file.
_HasilBaca _siapkan(List<_BarisMentah> mentah, String brandId) {
  final tak = [
    for (final b in mentah)
      if (b.sel.any((c) => c.t.trim().isNotEmpty)) b,
  ];
  // Baris yang ada selnya berawalan "#" = keterangan / contoh di template: dilewati.
  final data = [
    for (var n = 0; n < tak.length; n++)
      if (n == 0 || !tak[n].sel.any((c) => c.t.trim().startsWith('#'))) tak[n],
  ];
  if (data.isEmpty) throw const FormatException('File kosong.');

  final head = data.first.sel;
  final idx = <String, int>{};
  final diabaikan = <String>[];
  for (var i = 0; i < head.length; i++) {
    final k = bulkKode(head[i].t);
    if (_kKolomPindah.contains(k)) diabaikan.add(head[i].t.trim());
    for (final e in _kAliasKolom.entries) {
      if (e.value.contains(k) && !idx.containsKey(e.key)) idx[e.key] = i;
    }
  }
  final iBerat = idx['berat'];
  final kodeBerat = iBerat == null ? '' : bulkKode(head[iBerat].t);
  final beratKg = kodeBerat.endsWith('kg') || kodeBerat.contains('kilo');
  final hilang = <String>[
    if (!idx.containsKey('harga')) 'harga_jual',
    if (!idx.containsKey('hpp')) 'modal',
    if (!idx.containsKey('kategori') && !idx.containsKey('idkat')) 'kategori atau id_kategori',
  ];
  if (hilang.isNotEmpty) {
    throw FormatException(
      'Kolom penting tidak ditemukan di baris judul: ${hilang.join(', ')}. '
      'Urutan kolom bebas, tapi nama kolomnya harus sesuai (lihat template).',
    );
  }

  _C sel(List<_C> r, String k) {
    final i = idx[k];
    return (i != null && i < r.length) ? r[i] : const _C('');
  }

  final namaBrand = _kPlatform.firstWhere((p) => p.id == brandId).nama;
  final out = <_Baris>[];
  var lewat = 0;
  for (final m in data.skip(1)) {
    final r = m.sel;
    // baris yang hanya berisi platform (isi otomatis template) = kosong
    final adaIsi = [
      for (final k in idx.keys)
        if (k != 'platform' && k != 'po' && k != 'spay') sel(r, k).t.trim(),
    ].any((t) => t.isNotEmpty);
    if (!adaIsi) {
      lewat++;
      continue;
    }

    final b = _Baris(m.no);
    b.nama = sel(r, 'nama').t.trim();
    b.kategori = sel(r, 'kategori').t.trim();
    b.idKategori = sel(r, 'idkat').t.trim();
    b.rawSell = sel(r, 'harga').t.trim();
    b.rawModal = sel(r, 'hpp').t.trim();
    b.rawExtra = sel(r, 'extra').t.trim();
    b.rawAff = sel(r, 'aff').t.trim();
    b.rawBerat = sel(r, 'berat').t.trim();

    // brand ditentukan halaman yang dibuka (kecocokan file sudah dicek saat unggah)
    b.platformTeks = namaBrand;
    b.platformId = brandId;

    final hs = _angka(sel(r, 'harga'));
    if (hs.kosong) {
      b.pra.add('Harga jual kosong');
    } else if (hs.nilai == null) {
      b.pra.add('Harga jual "${b.rawSell}" bukan angka');
    } else if (hs.nilai! <= 0) {
      b.pra.add('Harga jual harus lebih dari 0');
    } else {
      b.sell = hs.nilai;
    }

    final hp = _angka(sel(r, 'hpp'));
    if (hp.kosong) {
      b.pra.add('Modal kosong');
    } else if (hp.nilai == null) {
      b.pra.add('Modal "${b.rawModal}" bukan angka');
    } else if (hp.nilai! < 0) {
      b.pra.add('Modal tidak boleh negatif');
    } else {
      b.modal = hp.nilai;
    }

    final ex = _angka(sel(r, 'extra'));
    if (ex.kosong) {
      b.extra = 0;
    } else if (ex.nilai == null) {
      b.pra.add('Biaya tambahan SKU "${b.rawExtra}" bukan angka');
    } else if (ex.nilai! < 0) {
      b.pra.add('Biaya tambahan SKU tidak boleh negatif');
    } else {
      b.extra = ex.nilai;
    }

    final af = _angka(sel(r, 'aff'), persen: true);
    if (!af.kosong) {
      if (af.nilai == null) {
        b.pra.add('Afiliasi "${b.rawAff}" bukan angka');
      } else if (af.nilai! < 0 || af.nilai! > 100) {
        b.pra.add('Afiliasi harus 0–100%');
      } else {
        b.aff = af.nilai;
      }
    }

    final bt = _berat(sel(r, 'berat'), satuanKg: beratKg);
    if (!bt.kosong) {
      if (bt.nilai == null) {
        b.pra.add('Berat "${b.rawBerat}" bukan angka');
      } else if (bt.nilai! < 0) {
        b.pra.add('Berat tidak boleh negatif');
      } else {
        b.berat = bt.nilai;
      }
    }

    b.rawPo = sel(r, 'po').t.trim();
    final yp = _yaTidak(b.rawPo);
    if (!yp.kosong) {
      if (yp.nilai == null) {
        b.pra.add('Pre-order \"${b.rawPo}\" tidak dikenali (isi ya atau tidak)');
      } else {
        b.po = yp.nilai;
      }
    }
    b.rawSpay = sel(r, 'spay').t.trim();
    final tn = _tenorSpay(b.rawSpay);
    if (!tn.kosong) {
      if (tn.nilai == null) {
        b.pra.add('SPayLater \"${b.rawSpay}\" tidak dikenali (isi 3, 6, atau tidak)');
      } else {
        b.spay = tn.nilai;
      }
    }

    if (b.kategori.isEmpty && b.idKategori.isEmpty) {
      b.pra.add('Kategori dan ID kategori kosong');
    }

    out.add(b);
  }

  if (out.isEmpty) {
    throw const FormatException('Tidak ada baris data (hanya judul / baris kosong).');
  }
  if (out.length > kMaksBarisMassal) {
    throw FormatException(
      'File berisi ${out.length} baris data; maksimal $kMaksBarisMassal baris per '
      'unggahan. Pecah file menjadi beberapa bagian.',
    );
  }
  return _HasilBaca(out, lewat, diabaikan);
}

// ============================================================================
// LAYAR
// ============================================================================
/// Satu kolom template.
class _Kol {
  const _Kol(this.nama, this.wajib, this.ket, this.contoh, this.lebar, {this.program = false});
  final String nama;
  final bool wajib;
  final String ket;
  final String contoh;
  final double lebar;

  /// true = kolom program per produk (pre_order, spaylater): berwarna lain di
  /// template, dan kalau terisi menimpa pengaturan di aplikasi.
  final bool program;
}

/// Label status toko yang ramah baca.
String _labelStatus(String k) => switch (k) {
  'non_star' => 'Non-Star',
  'star' => 'Star / Star+',
  'mall' => 'Mall',
  'reguler' => 'Reguler',
  'flagship' => 'Flagship Store',
  'instore' => 'Instore',
  _ => _labelKode(k),
};

enum _Saring { semua, ok, perhatian, rugi, error }

/// "gratis_ongkir" -> "Gratis ongkir" (untuk label chip).
String _labelKode(String k) {
  final s = k.replaceAll('_', ' ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

class HitungMassalScreen extends StatefulWidget {
  const HitungMassalScreen({super.key, this.brand});

  /// Id brand ('shopee', 'lazada', 'tiktokshop', 'blibli', 'akulaku'). Bila
  /// diisi (mis. dibuka dari halaman brand), pilihan brand dikunci.
  final String? brand;

  @override
  State<HitungMassalScreen> createState() => _HitungMassalScreenState();
}

class _HitungMassalScreenState extends State<HitungMassalScreen> {
  static final bool _desktop = titleBackDesktop;
  final TitleBackSlot _titleBack = TitleBackSlot();

  final Map<String, BulkEngine> _mesin = {
    'shopee': ShopeeBulk(),
    'lazada': LazadaBulk(),
    'tiktokshop': TikTokBulk(),
    'blibli': BlibliBulk(),
    'akulaku': AkulakuBulk(),
  };

  /// Pengaturan tiap brand (status toko, program, affiliasi, biaya tambahan).
  /// Ditentukan di aplikasi, bukan di Excel, dan disimpan di perangkat.
  final Map<String, BulkSetting> _set = {
    for (final p in _kPlatform) p.id: BulkSetting(),
  };

  /// Brand yang sedang dibuka. Pengaturan, template, dan unggah file semuanya
  /// hanya untuk brand ini.
  late String _brand = (widget.brand != null && _mesin.containsKey(widget.brand))
      ? widget.brand!
      : 'shopee';
  _Platform get _plat => _kPlatform.firstWhere((p) => p.id == _brand);
  BulkEngine get _m => _mesin[_brand]!;

  bool _sibukTemplate = false;

  /// Sesi tersimpan otomatis per brand (file yang diunggah + status hitung).
  final Map<String, Map<String, dynamic>> _sesi = {};
  bool _siapSesi = false; // jangan menulis sesi sebelum sesi lama selesai dimuat
  final Map<String, TextEditingController> _affC = {};

  String? _namaFile;
  List<_BarisMentah>? _mentah;
  List<_Baris> _baris = const [];
  int _dilewati = 0;
  List<String> _diabaikan = const [];
  String? _fatal;
  bool _membaca = false;
  bool _menghitung = false;
  double _progress = 0;
  bool _sudahHitung = false;
  _Saring _saring = _Saring.semua;

  @override
  void initState() {
    super.initState();
    _muatMesin();
    _mulai();
  }

  Future<void> _mulai() async {
    await _muatSet();
    await _muatSesi();
    _siapSesi = true;
    if (mounted) _muatMesin();
  }

  @override
  void dispose() {
    _titleBack.release();
    for (final c in _affC.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Muat data tarif brand yang dibuka (dibutuhkan untuk opsi seperti ongkir
  /// TikTok dan daftar kategori template).
  Future<void> _muatMesin() async {
    try {
      await _m.ensureLoaded();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  /// Kosongkan file, hasil, dan pra-cek yang sedang tampil (bukan pengaturan).
  void _kosongkanFile() {
    _namaFile = null;
    _mentah = null;
    _baris = const [];
    _diabaikan = const [];
    _dilewati = 0;
    _fatal = null;
    _sudahHitung = false;
    _saring = _Saring.semua;
  }

  /// Ganti brand: sesi brand sekarang disimpan, sesi brand tujuan dipulihkan.
  Future<void> _gantiBrand(String id) async {
    if (id == _brand || _menghitung || _membaca) return;
    await _simpanSesi();
    if (!mounted) return;
    setState(() {
      _brand = id;
      _kosongkanFile();
    });
    _muatMesin();
    await _terapkanSesi();
    await _simpanSesi();
  }

  /// Peringatan penolakan gaya iOS. Data yang sudah ada tidak diubah.
  /// Penjelasan urutan pemakaian affiliasi: Excel vs aplikasi.
  String _teksAffiliasi(BulkEngine m) {
    final sap = m.program.any((x) => x.kode == 'sap');
    return 'Affiliasi bisa diisi di dua tempat. Hitungan utama memakai urutan ini:\n\n'
        '1. Kolom Afiliasi (%) di Excel TERISI → itu yang dipakai untuk produk tersebut. '
        'Angka di aplikasi diabaikan. Isi 0 bila produk itu tanpa affiliasi.\n\n'
        '2. Kolom Excel KOSONG → dipakai angka di Pengaturan aplikasi ini.\n\n'
        '3. Dua-duanya kosong → tanpa affiliasi (0%).\n\n'
        '${sap ? 'Bila Program SAP aktif, hasilnya dibatasi ke rentang SAP kategori; '
            'dua-duanya kosong = batas bawah rentang.\n\n' : ''}'
        'Rincian tiap produk dan sheet Hasil di Excel menunjukkan angka yang dipakai beserta sumbernya.';
  }

  /// Angka affiliasi yang benar-benar dipakai hitungan satu baris (setelah
  /// aturan Excel > aplikasi dan batas SAP).
  double? _affDipakai(_Baris b) {
    final h = b.hasil;
    if (h != null) {
      for (final r in h.rincian) {
        final l = bulkNorm(r.label);
        if (!l.contains('affiliasi') && !l.contains('afiliasi')) continue;
        final mt = RegExp(r'(\d+(?:[.,]\d+)?)\s*%').firstMatch(r.note ?? '');
        final v = mt == null ? null : double.tryParse(mt.group(1)!.replaceAll(',', '.'));
        if (v != null) return v;
      }
    }
    return b.aff ?? _set[_brand]?.aff;
  }

  /// Sumber angka affiliasi satu baris.
  String _sumberAff(_Baris b) {
    if (b.aff != null) return 'Excel';
    if (_set[_brand]?.aff != null) return 'Aplikasi';
    final v = _affDipakai(b);
    return (v != null && v > 0) ? 'Otomatis (rentang SAP)' : 'Tidak ada';
  }

  Future<void> _tolak(String judul, String pesan) async {
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(judul),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(pesan),
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Mengerti'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------ simpan sesi otomatis
  Future<File> _fileSesi() async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return File(pth.join(d.path, 'massal_sesi.json'));
  }

  List<Map<String, dynamic>> _keJson(List<_BarisMentah> mentah) => [
    for (final b in mentah)
      if (b.sel.any((c) => c.t.trim().isNotEmpty))
        {
          'n': b.no,
          's': [
            for (final c in b.sel) [c.t, c.num ? 1 : 0],
          ],
        },
  ];

  List<_BarisMentah> _dariJson(List<dynamic> j) => [
    for (final e in j)
      if (e is Map)
        (
          no: (e['n'] as num).toInt(),
          sel: [
            for (final c in (e['s'] as List))
              _C('${(c as List)[0]}', num: c[1] == 1),
          ],
        ),
  ];

  Future<void> _simpanSesi() async {
    if (!_siapSesi) return;
    try {
      final m = _mentah;
      if (m == null) {
        _sesi.remove(_brand);
      } else {
        _sesi[_brand] = {
          'nama': _namaFile,
          'hitung': _sudahHitung,
          'baris': _keJson(m),
        };
      }
      final f = await _fileSesi();
      await f.writeAsString(jsonEncode({'brand': _brand, 'sesi': _sesi}));
    } catch (_) {}
  }

  Future<void> _muatSesi() async {
    try {
      final f = await _fileSesi();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !mounted) return;
      final ss = j['sesi'];
      if (ss is Map) {
        for (final e in ss.entries) {
          if (_mesin.containsKey('${e.key}') && e.value is Map) {
            _sesi['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
          }
        }
      }
      final terakhir = j['brand'];
      if (widget.brand == null && terakhir is String && _mesin.containsKey(terakhir)) {
        setState(() => _brand = terakhir);
        _muatMesin();
      }
    } catch (_) {
      // sesi rusak / belum ada: mulai kosong
    }
    await _terapkanSesi();
  }

  /// Pulihkan file brand yang sedang dibuka dari sesi tersimpan. Bila dulu
  /// sudah dihitung, hitung ulang otomatis (cepat, rumusnya sama).
  Future<void> _terapkanSesi() async {
    final e = _sesi[_brand];
    if (e == null) return;
    try {
      final mentah = _dariJson(e['baris'] as List);
      final h = _siapkan(mentah, _brand);
      if (!mounted) return;
      setState(() {
        _namaFile = e['nama'] as String?;
        _mentah = mentah;
        _baris = h.baris;
        _dilewati = h.dilewati;
        _diabaikan = h.diabaikan;
        _fatal = null;
        _sudahHitung = false;
      });
      if (e['hitung'] == true) await _hitung();
    } catch (_) {
      _sesi.remove(_brand);
    }
  }

  /// Notifikasi gaya iOS (banner kaca di atas), pengganti SnackBar.
  void _info(
    String judul, {
    String? detail,
    IosToastJenis jenis = IosToastJenis.sukses,
  }) {
    if (!mounted) return;
    showIosToast(context, judul, detail: detail, jenis: jenis);
  }

  // ------------------------------------------------------ simpan pengaturan
  Future<File> _fileSet() async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return File(pth.join(d.path, 'massal_pengaturan.json'));
  }

  Future<void> _muatSet() async {
    try {
      final f = await _fileSet();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !mounted) return;
      setState(() {
        for (final e in j.entries) {
          final id = '${e.key}';
          if (_mesin.containsKey(id) && e.value is Map) {
            _set[id] = _bersihkan(
              _mesin[id]!,
              BulkSetting.fromJson(Map<String, dynamic>.from(e.value as Map)),
            );
          }
        }
      });
    } catch (_) {
      // pengaturan rusak / belum ada: pakai bawaan
    }
  }

  /// Buang kode program yang sudah tidak ada di brand (mis. "spaylater" lama)
  /// dan pastikan program satu grup (Xtra / Xtra+, SPayLater 3 / 4) hanya satu.
  BulkSetting _bersihkan(BulkEngine m, BulkSetting s) {
    final sah = {for (final p in m.program) p.kode: p};
    s.program.removeWhere((k) => !sah.containsKey(k));
    final grupTerpakai = <String>{};
    for (final p in m.program) {
      if (p.grup == null || !s.program.contains(p.kode)) continue;
      if (!grupTerpakai.add(p.grup!)) s.program.remove(p.kode);
    }
    return s;
  }

  Future<void> _simpanSet() async {
    try {
      final f = await _fileSet();
      await f.writeAsString(
        jsonEncode({for (final e in _set.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  /// Ubah pengaturan: hasil lama dibuang (sudah tidak sesuai) dan disimpan.
  void _ubahSet(VoidCallback fn) {
    setState(() {
      fn();
      _sudahHitung = false;
      for (final b in _baris) {
        b.hasil = null;
        b.errorHitung = null;
      }
    });
    _simpanSet();
    _simpanSesi();
  }

  // ---------------------------------------------------------------- simpan
  Future<String?> _simpan(String namaFile, List<int> bytes) async {
    final mobile = Platform.isAndroid || Platform.isIOS;
    final p = await FilePicker.platform.saveFile(
      dialogTitle: 'Simpan file',
      fileName: namaFile,
      type: FileType.custom,
      allowedExtensions: const ['xlsx'],
      bytes: mobile ? Uint8List.fromList(bytes) : null,
    );
    if (p == null) return null;
    if (mobile) return p;
    final path = p.toLowerCase().endsWith('.xlsx') ? p : '$p.xlsx';
    await File(path).writeAsBytes(bytes);
    return path;
  }

  // -------------------------------------------------------------- template
  Future<void> _unduhTemplate() async {
    if (_sibukTemplate) return;
    setState(() => _sibukTemplate = true);
    try {
      final m = _m;
      await m.ensureLoaded();
      if (!m.ready) {
        throw StateError(
          'Data tarif ${m.nama} belum terbaca: ${m.error ?? 'tidak diketahui'}',
        );
      }
      final bytes = _buatTemplate(_brand);
      final path = await _simpan('template_massal_$_brand.xlsx', bytes);
      if (path != null) _info('Template ${m.nama} tersimpan', detail: path);
    } catch (e) {
      _info('Gagal membuat template', detail: '$e', jenis: IosToastJenis.galat);
    } finally {
      if (mounted) setState(() => _sibukTemplate = false);
    }
  }

  /// Kolom file untuk brand ini. Urutan bebas saat mengisi.
  /// wajib = harus diisi (id_kategori boleh menggantikan kategori).
  List<_Kol> _kolom(String id) {
    final m = _mesin[id]!;
    final shopee = id == 'shopee';
    final berat = switch (id) {
      'shopee' =>
        'Menentukan ukuran Gratis Ongkir XTRA otomatis: 5 kg atau lebih = khusus, di bawahnya = biasa. '
            'Boleh 500, 500 g, 0,5 kg, atau 2 kilo.',
      'tiktokshop' =>
        'Menentukan tarif Ongkir ditanggung seller (bila program itu aktif). '
            'Boleh 500, 500 g, 0,5 kg, atau 2 kilo.',
      _ => 'Opsional. Belum memengaruhi biaya ${m.nama}. Boleh 500, 500 g, 0,5 kg, atau 2 kilo.',
    };
    final kat = m.kategori.isEmpty ? null : m.kategori.first;
    final kodePo = _kodePreOrder(m);
    final tenor = _tenorSpayMesin(m);
    return [
      _Kol('nama_produk', false, 'Nama / SKU produk. Hanya untuk memudahkan membaca hasil.',
          '# Kaos Polos Hitam', 30),
      _Kol('platform', false, 'Sudah terisi "$id". Biarkan; file brand lain akan ditolak.', id, 12),
      _Kol(
        'kategori',
        !shopee,
        shopee
            ? 'Boleh diisi "ID - nama" (mis. 101479 - Motorcycles/Motorcycle Accessories/Locks & Security): ID di depan yang dipakai untuk menentukan kategori. Tanpa ID, nama dari sheet Daftar_Kategori dipakai.'
            : 'Salin nama lengkap dari sheet Daftar_Kategori.',
        kat?.label ?? '',
        44,
      ),
      if (shopee)
        _Kol('id_kategori', false,
            'ID kategori Shopee (utama). Bila kosong, ID di awal kolom kategori dipakai; bila tak ada juga, nama kategori.',
            kat == null || kat.alias.isEmpty ? '' : kat.alias.first, 14),
      _Kol('berat_gram', false, berat, '450', 14),
      _Kol('modal', true, 'Modal / harga pokok per pcs (Rp).', '45000', 14),
      _Kol('harga_jual', true, 'Harga jual per pcs (Rp), lebih dari 0.', '89000', 14),
      if (m.punyaAff)
        _Kol('afiliasi_persen', false,
            'Komisi affiliasi (%), mis. 5. Terisi = dipakai untuk produk ini (mengalahkan angka di aplikasi). Kosong = pakai angka affiliasi di Pengaturan aplikasi. Isi 0 = tanpa affiliasi.', '5', 16),
      if (kodePo != null)
        _Kol(
          'pre_order',
          false,
          'ya = produk ini pre-order (biaya pre-order dipotong), tidak = bukan pre-order. '
              'Kosong = ikut pengaturan Pre-order di aplikasi.'
              '${id == 'shopee' ? ' Jenis produk yang dikecualikan Shopee tetap tidak dipotong (otomatis).' : ''}',
          'ya',
          12,
          program: true,
        ),
      if (tenor.isNotEmpty)
        _Kol(
          'spaylater',
          false,
          'Tenor SPayLater XTRA 0% produk ini: ${tenor.join(' atau ')} (bulan), atau tidak. '
              'Kosong = ikut pengaturan SPayLater di aplikasi.',
          '${tenor.last}',
          12,
          program: true,
        ),
      _Kol('biaya_tambahan_sku', false,
          'Biaya lain per pcs khusus produk ini (mis. packing). Kosong = 0.', '500', 20),
    ];
  }

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  List<int> _buatTemplate(String id) {
    final m = _mesin[id]!;
    final pl = _kPlatform.firstWhere((p) => p.id == id);
    final kolom = _kolom(id);
    final warna = _hex(pl.warna);
    final lembut = _hex(Color.lerp(pl.warna, Colors.white, 0.84)!);
    const putih = '#FFFFFF';
    xl.ExcelColor c(String h) => xl.ExcelColor.fromHexString(h);

    final stWajib = xl.CellStyle(
      bold: true,
      fontColorHex: c(putih),
      backgroundColorHex: c(warna),
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
    );
    final stOpsi = xl.CellStyle(
      bold: true,
      fontColorHex: c(warna),
      backgroundColorHex: c(lembut),
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
    );
    // Kolom program per produk (pre_order, spaylater): warna teal, beda dari kolom lain.
    const tealTua = '#0F766E';
    const tealMuda = '#CCFBF1';
    const tealPucat = '#F0FDFA';
    final stProg = xl.CellStyle(
      bold: true,
      fontColorHex: c(putih),
      backgroundColorHex: c(tealTua),
      horizontalAlign: xl.HorizontalAlign.Center,
      verticalAlign: xl.VerticalAlign.Center,
    );
    final stKetProg = xl.CellStyle(
      italic: true,
      fontColorHex: c('#115E59'),
      backgroundColorHex: c(tealMuda),
      textWrapping: xl.TextWrapping.WrapText,
      verticalAlign: xl.VerticalAlign.Top,
    );
    final stContohProg = xl.CellStyle(
      bold: true,
      fontColorHex: c(tealTua),
      backgroundColorHex: c(tealPucat),
      horizontalAlign: xl.HorizontalAlign.Center,
    );
    final stIsiProg = xl.CellStyle(
      backgroundColorHex: c(tealPucat),
      horizontalAlign: xl.HorizontalAlign.Center,
    );
    final stKet = xl.CellStyle(
      italic: true,
      fontColorHex: c('#6B7280'),
      backgroundColorHex: c('#F3F4F6'),
      textWrapping: xl.TextWrapping.WrapText,
      verticalAlign: xl.VerticalAlign.Top,
    );
    final stContoh = xl.CellStyle(
      fontColorHex: c('#9CA3AF'),
      italic: true,
    );
    final stJudul = xl.CellStyle(
      bold: true,
      fontSize: 15,
      fontColorHex: c(putih),
      backgroundColorHex: c(warna),
    );
    final stSub = xl.CellStyle(
      fontColorHex: c(warna),
      backgroundColorHex: c(lembut),
    );
    final stBagian = xl.CellStyle(
      bold: true,
      fontColorHex: c(warna),
      backgroundColorHex: c(lembut),
    );
    final stBold = xl.CellStyle(bold: true);
    final stWrap = xl.CellStyle(textWrapping: xl.TextWrapping.WrapText, verticalAlign: xl.VerticalAlign.Top);

    final ex = xl.Excel.createExcel();
    ex.rename('Sheet1', 'Input');
    final input = ex['Input'];

    // ---- Input: judul berwarna, baris keterangan (#), baris contoh (#), lalu data
    input.appendRow([for (final k in kolom) xl.TextCellValue(k.nama)]);
    input.appendRow([
      for (final k in kolom)
        xl.TextCellValue('# ${k.wajib ? 'WAJIB. ' : (k.nama == 'kategori' || k.nama == 'id_kategori' ? 'Salah satu wajib. ' : (k.program ? 'PER PRODUK (opsional). ' : 'Opsional. '))}${k.ket}'),
    ]);
    input.appendRow([
      for (final k in kolom)
        k.nama == 'nama_produk' || k.nama == 'platform' || k.nama == 'kategori' || k.nama == 'id_kategori'
            ? xl.TextCellValue(k.contoh)
            : (double.tryParse(k.contoh) != null
                ? xl.DoubleCellValue(double.parse(k.contoh))
                : xl.TextCellValue(k.contoh)),
    ]);
    // Contoh ke-2: program dimatikan per produk (menimpa pengaturan aplikasi).
    final adaProg = kolom.any((k) => k.program);
    if (adaProg) {
      input.appendRow([
        for (final k in kolom)
          xl.TextCellValue(
            k.nama == 'nama_produk'
                ? '# Contoh 2: produk biasa (bukan pre-order, tanpa SPayLater)'
                : (k.program ? 'tidak' : ''),
          ),
      ]);
    }
    for (var cI = 0; cI < kolom.length; cI++) {
      final k = kolom[cI];
      final penting = k.wajib || k.nama == 'kategori' || k.nama == 'id_kategori';
      input.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: 0)).cellStyle =
          penting ? stWajib : (k.program ? stProg : stOpsi);
      input.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: 1)).cellStyle =
          k.program ? stKetProg : stKet;
      input.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: 2)).cellStyle =
          k.program ? stContohProg : stContoh;
      if (adaProg) {
        input.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: 3)).cellStyle =
            k.program ? stContohProg : stContoh;
      }
      input.setColumnWidth(cI, k.lebar);
    }
    input.setRowHeight(0, 26);
    input.setRowHeight(1, adaProg ? 118 : 92);
    final iPlat = kolom.indexWhere((k) => k.nama == 'platform');
    final barisAwalIsi = adaProg ? 4 : 3;
    for (var r = 0; r < _kBarisIsiOtomatis; r++) {
      input.appendRow([
        for (var cI = 0; cI < kolom.length; cI++)
          cI == iPlat ? xl.TextCellValue(id) : xl.TextCellValue(''),
      ]);
      // Sel program per produk diberi warna teal pucat supaya jelas tempat mengisinya.
      for (var cI = 0; cI < kolom.length; cI++) {
        if (!kolom[cI].program) continue;
        input.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: barisAwalIsi + r)).cellStyle =
            stIsiProg;
      }
    }

    // ---- Petunjuk: judul brand, kolom, pengaturan di aplikasi, cara pakai
    final pet = ex['Petunjuk'];
    pet.setColumnWidth(0, 26);
    pet.setColumnWidth(1, 14);
    pet.setColumnWidth(2, 110);
    var row = 0;
    void sel(int col, String t, xl.CellStyle? st) {
      final cell = pet.cell(xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
      cell.value = xl.TextCellValue(t);
      if (st != null) cell.cellStyle = st;
    }

    void baris(String a, String b2, String c2, {xl.CellStyle? st, xl.CellStyle? st3, xl.CellStyle? st0}) {
      sel(0, a, st0 ?? st);
      sel(1, b2, st);
      sel(2, c2, st3 ?? st);
      row++;
    }

    // Penanda brand (dibaca saat unggah): "TEMPLATE HITUNG MASSAL · <Brand>"
    baris('TEMPLATE HITUNG MASSAL · ${pl.nama}', '', '', st: stJudul);
    pet.setRowHeight(0, 30);
    baris('Satu baris = satu produk. Semua angka dalam Rupiah per pcs. '
        'Maksimal $kMaksBarisMassal baris per unggahan.', '', '', st: stSub);
    row++;

    baris('A. KOLOM DI SHEET INPUT', '', '', st: stBagian);
    baris('Kolom', 'Wajib?', 'Isi / penjelasan', st: stWajib);
    for (final k in kolom) {
      final wj = k.wajib
          ? 'Ya'
          : (k.nama == 'kategori' || k.nama == 'id_kategori'
              ? 'Salah satu'
              : (k.program ? 'Per produk' : 'Tidak'));
      // Nama kolom diberi warna sama dengan judulnya di sheet Input.
      final penting = k.wajib || k.nama == 'kategori' || k.nama == 'id_kategori';
      baris(k.nama, wj, k.ket,
          st: stWrap, st3: stWrap, st0: penting ? stWajib : (k.program ? stProg : stOpsi));
    }
    baris('Warna judul kolom', '', 'Warna brand tua = wajib / salah satu wajib. Warna brand muda = opsional. '
        'Teal = program per produk (pre_order, spaylater): kalau terisi menimpa pengaturan di aplikasi.');
    baris('', '', 'Urutan kolom bebas. Kolom lain (warna, stok, link, dll.) boleh ditambah dan akan diabaikan. '
        'Baris yang sel-nya berawalan "#" adalah keterangan / contoh dan dilewati.');
    row++;

    baris('B. BIAYA & PROGRAM ${pl.nama.toUpperCase()}', '', '', st: stBagian);
    for (var n = 0; n < m.wajib.length; n++) {
      baris(n == 0 ? 'Biaya wajib (otomatis)' : '', '', '${m.wajib[n].judul}: ${m.wajib[n].keterangan}');
    }
    baris('Status toko', '', m.statusKode.isEmpty
        ? '${m.nama} tidak punya status toko.'
        : m.statusKode.map(_labelStatus).join(' / '));
    if (m.program.isEmpty) {
      baris('Program & biaya opsional', '', '${m.nama} tidak punya program opsional.');
    } else {
      for (var n = 0; n < m.program.length; n++) {
        final pr = m.program[n];
        baris(n == 0 ? 'Program & biaya opsional' : '', '', '${pr.label ?? _labelKode(pr.kode)}: ${pr.keterangan}');
      }
    }
    if (m.punyaAff) baris('Komisi affiliasi bawaan', '', 'Dipakai bila kolom Afiliasi (%) di Excel kosong. Kolom Excel yang terisi menimpa nilai ini per produk.');
    if (m.punyaBiaya) baris('Biaya tambahan', '', 'Biaya platform atau voucher / subsidi seller buatan sendiri.');
    final cat = m.catatanProgram;
    if (cat != null) baris('Catatan ${pl.nama}', '', cat);
    row++;

    if (adaProg) {
      final adaPo = kolom.any((k) => k.nama == 'pre_order');
      final adaSp = kolom.any((k) => k.nama == 'spaylater');
      final stPH = xl.CellStyle(
        bold: true,
        fontColorHex: c(putih),
        backgroundColorHex: c(tealTua),
        verticalAlign: xl.VerticalAlign.Center,
      );
      final stPB = xl.CellStyle(
        fontColorHex: c('#134E4A'),
        backgroundColorHex: c(tealPucat),
        textWrapping: xl.TextWrapping.WrapText,
        verticalAlign: xl.VerticalAlign.Top,
      );
      final stPK = xl.CellStyle(
        bold: true,
        fontColorHex: c(tealTua),
        backgroundColorHex: c(tealMuda),
        verticalAlign: xl.VerticalAlign.Top,
      );
      baris('C. ATUR PER PRODUK: ${[if (adaPo) 'PRE-ORDER', if (adaSp) 'SPAYLATER'].join(' & ')}', '', '', st: stBagian);
      baris('Cara kerja', '',
          'Pengaturan di aplikasi berlaku untuk semua produk. Bila sebagian produk berbeda '
          '(mis. ada yang pre-order, atau tenor SPayLater berbeda), isi kolomnya di Excel: '
          'sel TERISI = dipakai untuk produk itu (mengalahkan aplikasi), sel KOSONG = ikut aplikasi.',
          st: stWrap);
      baris('Kolom', 'Isi', 'Artinya', st: stPH);
      void po(String k, String isi, String arti) => baris(k, isi, arti, st: stPB, st0: stPK);
      if (adaPo) {
        po('pre_order', 'ya', 'Produk ini pre-order: biaya pre-order dipotong. Bisa juga ditulis iya / y / 1.');
        po('pre_order', 'tidak', 'Bukan pre-order, walau Pre-order di aplikasi menyala. Bisa juga tdk / n / 0 / -.');
        po('pre_order', '(kosong)', 'Ikut pengaturan Pre-order di aplikasi.');
        if (id == 'shopee') {
          po('', '', 'Jenis produk yang dikecualikan Shopee dari biaya pre-order (mis. handuk, jersey) tetap Rp0 '
              'walau diisi ya, dan barisnya diberi peringatan. Aturannya sama dengan kalkulator satuan.');
        }
      }
      if (adaSp) {
        final tn = _tenorSpayMesin(m);
        po('spaylater', tn.join(' / '), 'Tenor cicilan SPayLater XTRA 0% dalam bulan. Boleh ditulis 6, 6 bulan, atau 6x.');
        po('spaylater', 'tidak', 'Produk ini tanpa SPayLater, walau SPayLater di aplikasi menyala.');
        po('spaylater', '(kosong)', 'Ikut pengaturan SPayLater di aplikasi. Satu produk hanya satu tenor.');
      }
      row++;
    }

    baris('${adaProg ? 'D' : 'C'}. CARA PAKAI', '', '', st: stBagian);
    baris('1', '', 'Atur status toko, program, dan biaya di layar Hitung Massal (pilih brand ${pl.nama}). '
        'Itu nilai bawaan untuk semua produk.');
    baris('2', '', adaProg
        ? 'Isi sheet Input, salin nama kategori dari sheet Daftar_Kategori. Untuk produk yang berbeda dari '
            'pengaturan aplikasi, isi kolom berwarna teal (${[for (final k in kolom) if (k.program) k.nama].join(', ')}).'
        : 'Isi sheet Input, salin nama kategori dari sheet Daftar_Kategori.');
    baris('3', '', 'Unggah file ini di layar Hitung Massal brand ${pl.nama}, lalu tekan Hitung Sekarang.');
    baris('4', '', 'File brand lain akan ditolak. Unduh template di brand masing-masing.');

    // ---- Daftar kategori
    final dk = ex['Daftar_Kategori'];
    final adaId = m.kategori.any((k) => k.alias.isNotEmpty);
    dk.appendRow([
      if (adaId) xl.TextCellValue('id_kategori'),
      xl.TextCellValue('kategori'),
    ]);
    for (var cI = 0; cI < (adaId ? 2 : 1); cI++) {
      dk.cell(xl.CellIndex.indexByColumnRow(columnIndex: cI, rowIndex: 0)).cellStyle = stWajib;
    }
    if (adaId) {
      dk.setColumnWidth(0, 16);
      dk.setColumnWidth(1, 100);
    } else {
      dk.setColumnWidth(0, 100);
    }
    for (final k in m.kategori) {
      dk.appendRow([
        if (adaId) xl.TextCellValue(k.alias.isEmpty ? '' : k.alias.first),
        xl.TextCellValue(k.label),
      ]);
    }
    // urutan sheet: Input, Petunjuk, Daftar_Kategori
    final out = ex.encode();
    if (out == null) throw StateError('Gagal menyusun file Excel.');
    return out;
  }

  /// Cek apakah file milik brand yang dibuka. Mengembalikan pesan penolakan
  /// atau null bila cocok. [penanda] = brand dari judul sheet Petunjuk template.
  String? _cekBrand(List<_BarisMentah> mentah, String? penanda) {
    final nama = _plat.nama;
    if (penanda != null && penanda != _brand) {
      final lain = _kPlatform.firstWhere((p) => p.id == penanda).nama;
      return 'File ini adalah template $lain, sedangkan halaman yang terbuka '
          'adalah $nama. Buka halaman $lain untuk menghitungnya, atau unduh '
          'template $nama di halaman ini.';
    }
    final tak = [
      for (final b in mentah)
        if (b.sel.any((c) => c.t.trim().isNotEmpty)) b,
    ];
    if (tak.isEmpty) return null;
    final head = tak.first.sel;
    final iPlat = [
      for (var i = 0; i < head.length; i++)
        if (_kAliasKolom['platform']!.contains(bulkKode(head[i].t))) i,
    ];
    if (iPlat.isEmpty) return null;
    final salah = <String>{};
    for (final b in tak.skip(1)) {
      if (b.sel.any((c) => c.t.trim().startsWith('#'))) continue;
      final i = iPlat.first;
      final v = i < b.sel.length ? b.sel[i].t.trim() : '';
      if (v.isEmpty) continue;
      if (_idPlatform(v) != _brand) salah.add(v);
    }
    if (salah.isEmpty) return null;
    return 'Kolom platform di file berisi ${salah.take(3).map((e) => '"$e"').join(', ')}'
        '${salah.length > 3 ? ' dan lainnya' : ''}, bukan $nama. Gunakan file '
        'untuk $nama, atau buka halaman brand yang sesuai.';
  }

  // ---------------------------------------------------------------- unggah
  Future<void> _pilihFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['xlsx', 'csv'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    final bytes = f.bytes ?? (f.path == null ? null : await File(f.path!).readAsBytes());
    if (bytes == null) {
      _info('File tidak bisa dibaca', jenis: IosToastJenis.galat);
      return;
    }
    setState(() => _membaca = true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    String? tolakJudul, tolakPesan;
    try {
      List<_BarisMentah> mentah;
      String? penanda;
      if (f.name.toLowerCase().endsWith('.csv')) {
        mentah = _bacaCsv(bytes);
      } else {
        final lembar = _bacaXlsx(bytes);
        final pilih = lembar.firstWhere(
          (s) => bulkKode(s.nama) == 'input',
          orElse: () => lembar.first,
        );
        mentah = pilih.baris;
        for (final l in lembar) {
          if (bulkKode(l.nama) != 'petunjuk') continue;
          for (final b in l.baris) {
            for (final c in b.sel) {
              final n = bulkNorm(c.t);
              if (!n.startsWith('templatehitungmassal')) continue;
              for (final p in _kPlatform) {
                if (n.endsWith(bulkNorm(p.nama))) penanda = p.id;
              }
            }
          }
        }
      }
      final salah = _cekBrand(mentah, penanda);
      if (salah != null) {
        tolakJudul = 'Brand tidak cocok';
        tolakPesan = salah;
      } else {
        final h = _siapkan(mentah, _brand);
        if (mounted) {
          setState(() {
            _namaFile = f.name;
            _mentah = mentah;
            _baris = h.baris;
            _dilewati = h.dilewati;
            _diabaikan = h.diabaikan;
            _fatal = null;
            _sudahHitung = false;
            _saring = _Saring.semua;
          });
        }
        await _simpanSesi();
      }
    } on FormatException catch (e) {
      tolakJudul = 'File ditolak';
      tolakPesan = e.message;
    } catch (e) {
      tolakJudul = 'File ditolak';
      tolakPesan = 'Gagal membaca file (${e.runtimeType}). Pastikan formatnya .xlsx atau .csv.';
    } finally {
      if (mounted) setState(() => _membaca = false);
    }
    // File salah brand / rusak ditolak; file yang sebelumnya dimuat tetap utuh.
    if (tolakPesan != null) await _tolak(tolakJudul ?? 'File ditolak', tolakPesan);
  }

  // ---------------------------------------------------------------- hitung
  Future<void> _hitung() async {
    if (_menghitung || _baris.isEmpty) return;
    setState(() {
      _menghitung = true;
      _progress = 0;
      _sudahHitung = false;
    });
    // Popup hitung ala iOS: cincin + angka 0 → 100.
    final tampil = ValueNotifier<double>(0);
    var popup = false;
    if (mounted) {
      popup = true;
      final warnaPopup = _plat.warna;
      final totalBaris = _baris.length;
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black38,
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (c, a1, a2) => PopScope(
          canPop: false,
          child: _HitungPopup(nilai: tampil, total: totalBaris, warna: warnaPopup),
        ),
        transitionBuilder: (c, a1, a2, child) => FadeTransition(
          opacity: a1,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.9, end: 1).animate(CurvedAnimation(parent: a1, curve: Curves.easeOutBack)),
            child: child,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    try {
      final dipakai = <String>{
        for (final b in _baris)
          if (b.layakHitung) b.platformId,
      };
      final gagal = <String, String>{};
      for (final id in dipakai) {
        final m = _mesin[id]!;
        try {
          await m.ensureLoaded();
        } catch (_) {}
        if (!m.ready) gagal[id] = m.error ?? 'data tarif belum terbaca';
      }

      for (var n = 0; n < _baris.length; n++) {
        final b = _baris[n];
        b.hasil = null;
        b.errorHitung = null;
        if (b.layakHitung) {
          final m = _mesin[b.platformId]!;
          final s = _set[b.platformId]!;
          if (gagal.containsKey(b.platformId)) {
            b.errorHitung = 'Data tarif ${m.nama} gagal dimuat: ${gagal[b.platformId]}';
          } else {
            try {
              m.catatanKategori = null;
              b.catatan = const [];
              b.hasil = m.hitung(
                BulkInput(
                  sell: b.sell!,
                  modal: b.modal!,
                  extra: b.extra ?? 0,
                  aff: b.aff ?? (m.punyaAff ? s.aff : null),
                  berat: b.berat,
                  kategori: b.kategori,
                  idKategori: b.idKategori,
                  status: m.normalStatus(s.status),
                  program: _programBaris(m, s, b),
                  biaya: m.punyaBiaya ? List.of(s.biaya) : const [],
                  pilih: {...s.pilih},
                ),
              );
              final cat = m.catatanKategori;
              b.catatan = cat == null ? const [] : [cat];
            } on BulkError catch (e) {
              b.errorHitung = e.pesan;
            } catch (e) {
              b.errorHitung = 'Galat tak terduga saat menghitung (${e.runtimeType}).';
            }
          }
        }
        if (n % 40 == 39) {
          if (!mounted) return;
          setState(() => _progress = (n + 1) / _baris.length);
          final nyata = (n + 1) / _baris.length * 0.7;
          if (nyata > tampil.value) tampil.value = nyata;
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (!mounted) return;
      // Angka naik halus sampai 100 (minimal sekitar 1 detik agar terlihat).
      final sw = Stopwatch()..start();
      final dari = tampil.value;
      final durasi = (_baris.length * 2).clamp(1000, 2400);
      while (sw.elapsedMilliseconds < durasi && mounted) {
        final t = sw.elapsedMilliseconds / durasi;
        tampil.value = dari + (1 - dari) * Curves.easeInOut.transform(t);
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      tampil.value = 1;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      setState(() => _sudahHitung = true);
      _simpanSesi();
    } finally {
      if (popup && mounted) Navigator.of(context, rootNavigator: true).pop();
      if (mounted) setState(() => _menghitung = false);
    }
  }

  /// Program aktif untuk satu baris: pengaturan aplikasi, ditimpa kolom
  /// pre_order / spaylater di Excel bila terisi (kosong = ikut aplikasi).
  Set<String> _programBaris(BulkEngine m, BulkSetting s, _Baris b) {
    final p = {...s.program};
    final kodePo = _kodePreOrder(m);
    if (b.po != null && kodePo != null) {
      b.po! ? p.add(kodePo) : p.remove(kodePo);
    }
    final tenor = _tenorSpayMesin(m);
    if (b.spay != null && tenor.isNotEmpty) {
      if (b.spay! > 0 && !tenor.contains(b.spay)) {
        throw BulkError(
          'SPayLater ${b.spay} bulan tidak tersedia di ${m.nama}. '
          'Pilihan: ${tenor.join(' / ')} bulan.',
        );
      }
      p.removeWhere((k) => k.startsWith('spaylater_'));
      if (b.spay! > 0) p.add('spaylater_${b.spay}');
    }
    return p;
  }

  // ---------------------------------------------------------------- ekspor
  /// Ringkasan pengaturan satu brand (untuk sheet Pengaturan di hasil).
  String _ringkasSet(String id) {
    final m = _mesin[id]!;
    final s = _set[id]!;
    final bagian = <String>[
      if (m.statusKode.isNotEmpty)
        'status: ${s.status.isEmpty ? '${m.statusKode.first} (bawaan)' : s.status}',
      'program: ${s.program.isEmpty ? '-' : s.program.map((k) => _labelProg(m, k)).join('; ')}',
      if (m.punyaAff) 'affiliasi bawaan: ${s.aff == null ? '-' : '${_angkaStr(s.aff!)}%'}',
      if (m.punyaBiaya)
        'biaya tambahan: ${s.biaya.isEmpty ? '-' : s.biaya.map(_ringkasBiaya).join('; ')}',
    ];
    return bagian.join(' | ');
  }

  String _ringkasBiaya(BulkBiaya b) {
    final nilai = b.persen
        ? '${_angkaStr(b.nilai)}%${b.cap == null ? '' : ' maks ${cmpRp(b.cap!)}'}'
        : cmpRp(b.nilai);
    return '${b.nama} (${b.seller ? 'seller' : 'platform'}, $nilai)';
  }

  static String _hurufKol(int i) {
    var n = i + 1;
    var out = '';
    while (n > 0) {
      final m = (n - 1) % 26;
      out = String.fromCharCode(65 + m) + out;
      n = (n - m - 1) ~/ 26;
    }
    return out;
  }

  bool _barisUkuran(String label) => bulkNorm(label).startsWith('ukuran');

  Color _warnaHasil(String? l) => switch (l) {
    'Untung tipis' => _oranye,
    'Untung' || 'Untung sedang' => _hijau,
    'Untung tinggi' => const Color(0xFF0E9F6E),
    'Rugi' => _merah,
    _ => cMute,
  };

  /// Detail Gratis Ongkir / Promo Iklan satu baris (null bila tidak ada).
  ({String program, String ukuran, bool iklan, String tarif, double nominal})? _ongkirBaris(_Baris b) {
    final h = b.hasil;
    if (h == null) return null;
    final uk = [for (final r in h.rincian) if (_barisUkuran(r.label)) r];
    if (uk.isEmpty) return null;
    final r = uk.first;
    final prog = r.grup.replaceFirst(RegExp(r'^Biaya\s+'), '').trim();
    final ukr = r.label.replaceFirst(RegExp(r'^Ukuran\s*', caseSensitive: false), '').trim();
    return (
      program: prog.isEmpty ? 'Gratis Ongkir' : prog,
      ukuran: ukr.isEmpty ? r.label : ukr[0].toUpperCase() + ukr.substring(1),
      iklan: (r.note ?? '').startsWith('Promo Iklan'),
      tarif: _tarifCatatan(r.note),
      nominal: uk.fold<double>(0, (a, x) => a + x.amount),
    );
  }

  String _dasarUkuran(_Baris b, String ukuran) {
    final bg = b.berat;
    final shopee = _brand == 'shopee';
    if (bg == null) return shopee ? 'Berat kosong → ukuran biasa (bawaan)' : 'Berat kosong';
    final t = '${_angkaStr(bg)} g';
    final u = ukuran.toLowerCase();
    if (shopee && u == 'khusus' && bg >= 5000) return 'Berat $t (≥ 5 kg) → ukuran khusus';
    if (shopee && u == 'biasa' && bg < 5000) return 'Berat $t (< 5 kg) → ukuran biasa';
    return 'Berat $t';
  }

  /// Tarif ringkas dari catatan tarif: "6,5% maks Rp80.000", "Rp350", atau ''.
  String _tarifCatatan(String? note) {
    final n = note ?? '';
    // Biaya yang dikecualikan (mis. pre-order Shopee): nominal Rp0, tarifnya bukan angka persen.
    if (n.toLowerCase().contains('dikecualikan')) return 'Dikecualikan';
    final pct = RegExp(r'(\d+(?:[.,]\d+)?)\s*%').firstMatch(n)?.group(1);
    final cap = RegExp(r'maks\s+(Rp\s?[\d.,]+)').firstMatch(n)?.group(1);
    final flat = RegExp(r'Biaya tetap\s+(Rp\s?[\d.,]+)').firstMatch(n)?.group(1);
    if (pct != null) return cap == null ? '$pct%' : '$pct% maks $cap';
    if (flat != null) return flat;
    return '';
  }

  Future<void> _unduhHasil() async {
    try {
      final ex = xl.Excel.createExcel();
      ex.rename('Sheet1', 'Hasil');
      final sh = ex['Hasil'];
      xl.ExcelColor c(String h) => xl.ExcelColor.fromHexString(h);
      final warnaBrand = _hex(_plat.warna);
      final lembutBrand = _hex(Color.lerp(_plat.warna, Colors.white, 0.86)!);

      // ---- fabrik gaya sel (di-cache)
      final cache = <String, xl.CellStyle>{};
      xl.CellStyle gaya({
        String fg = '#111827',
        String bg = '#FFFFFF',
        bool bold = false,
        bool italic = false,
        int size = 10,
        xl.HorizontalAlign ha = xl.HorizontalAlign.Left,
        xl.VerticalAlign va = xl.VerticalAlign.Center,
        bool wrap = false,
        String nf = '',
      }) {
        final key = '$fg|$bg|$bold|$italic|$size|${ha.index}|${va.index}|$wrap|$nf';
        return cache.putIfAbsent(key, () {
          final bd = xl.Border(
            borderStyle: xl.BorderStyle.Thin,
            borderColorHex: c('#D1D5DB'),
          );
          final bungkus = wrap ? xl.TextWrapping.WrapText : null;
          if (nf.isEmpty) {
            return xl.CellStyle(
              fontColorHex: c(fg),
              backgroundColorHex: c(bg),
              bold: bold,
              italic: italic,
              fontSize: size,
              horizontalAlign: ha,
              verticalAlign: va,
              textWrapping: bungkus,
              leftBorder: bd,
              rightBorder: bd,
              topBorder: bd,
              bottomBorder: bd,
            );
          }
          // CATATAN: numberFormat butuh paket excel >= 4.0. Bila versi paketnya
          // lebih lama, hapus dua baris numberFormat ini (angka tetap benar,
          // hanya tanpa pemisah ribuan).
          return xl.CellStyle(
            fontColorHex: c(fg),
            backgroundColorHex: c(bg),
            bold: bold,
            italic: italic,
            fontSize: size,
            horizontalAlign: ha,
            verticalAlign: va,
            textWrapping: bungkus,
            leftBorder: bd,
            rightBorder: bd,
            topBorder: bd,
            bottomBorder: bd,
            numberFormat: nf == 'int' ? xl.NumFormat.standard_3 : xl.NumFormat.standard_2,
          );
        });
      }

      void taruh(xl.Sheet s0, int col, int row, xl.CellValue? v, xl.CellStyle st) {
        final cell = s0.cell(xl.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
        if (v != null) cell.value = v;
        cell.cellStyle = st;
      }

      void gabung(xl.Sheet s0, int c1, int c2, int row, String teks, xl.CellStyle st) {
        if (c2 > c1) {
          s0.merge(
            xl.CellIndex.indexByColumnRow(columnIndex: c1, rowIndex: row),
            xl.CellIndex.indexByColumnRow(columnIndex: c2, rowIndex: row),
            customValue: xl.TextCellValue(teks),
          );
        }
        for (var k = c1; k <= c2; k++) {
          taruh(s0, k, row, k == c1 ? xl.TextCellValue(teks) : null, st);
        }
      }

      xl.CellValue? n(double? x) =>
          x == null ? null : xl.DoubleCellValue(double.parse(x.toStringAsFixed(2)));
      xl.CellValue? angkaAtauTeks(double? v, String raw) =>
          v != null ? n(v) : (raw.isEmpty ? null : xl.TextCellValue(raw));

      // ---- kumpulkan biaya: SATU kolom per jenis biaya (tarif tidak menggandakan kolom)
      final wajibKol = <String>[];
      final opsKol = <String>[];
      final wajibTarif = <String, Set<String>>{};
      final opsTarif = <String, Set<String>>{};
      final nWajib = <_Baris, Map<String, double>>{};
      final nOps = <_Baris, Map<String, double>>{};
      final ongkir = <_Baris, ({String program, String ukuran, bool iklan, String tarif, double nominal})>{};
      for (final b in _baris) {
        final h = b.hasil;
        if (h == null) continue;
        final w = <String, double>{};
        final o = <String, double>{};
        for (final r in h.rincian) {
          if (_barisUkuran(r.label)) continue;
          final wajib = !_lineOpsional(r.grup);
          final daftar = wajib ? wajibKol : opsKol;
          final tarifMap = wajib ? wajibTarif : opsTarif;
          final nilai = wajib ? w : o;
          if (!daftar.contains(r.label)) daftar.add(r.label);
          final t = _tarifCatatan(r.note);
          if (t.isNotEmpty) (tarifMap[r.label] ??= <String>{}).add(t);
          nilai[r.label] = (nilai[r.label] ?? 0) + r.amount;
        }
        nWajib[b] = w;
        nOps[b] = o;
        final og = _ongkirBaris(b);
        if (og != null) ongkir[b] = og;
      }
      String subTarif(Map<String, Set<String>> m, String k) {
        final t = m[k];
        if (t == null || t.isEmpty) return 'sesuai kategori';
        return t.length == 1 ? t.first : 'bervariasi per produk';
      }

      String statusTeks(_Baris b) =>
          b.error ? 'ERROR' : (b.perhatian ? 'PERHATIAN' : (b.hasil != null ? 'OK' : 'BELUM DIHITUNG'));

      // ---- susunan kolom per seksi
      final secs = <_SeksiXls>[
        _SeksiXls('DATA PRODUK', '#374151', '#E5E7EB', [
          _KolXls('Baris di file', 'no. baris Excel', 10, (b) => xl.IntCellValue(b.no)),
          _KolXls('Nama produk', '', 32, (b) => xl.TextCellValue(b.nama)),
          _KolXls('Status', 'OK / perhatian / error', 15, (b) => xl.TextCellValue(statusTeks(b)), gaya: 1),
          _KolXls('Kategori dipakai', 'hasil pencarian kategori', 46,
              (b) => xl.TextCellValue(b.hasil?.kategori ?? b.kategori)),
          _KolXls('Berat (gram)', '', 12, (b) => angkaAtauTeks(b.berat, b.rawBerat), angka: true),
          _KolXls('Modal (Rp)', 'per pcs', 14, (b) => angkaAtauTeks(b.modal, b.rawModal), angka: true),
          _KolXls('Harga jual / omset kotor (Rp)', 'per pcs', 18, (b) => angkaAtauTeks(b.sell, b.rawSell), angka: true),
          if (_mesin[_brand]?.punyaAff ?? false) ...[
            _KolXls('Afiliasi dipakai (%)', 'Excel bila terisi, jika kosong angka aplikasi', 20,
                (b) => n(_affDipakai(b)), angka: true, nf: ''),
            _KolXls('Sumber afiliasi', 'Excel / Aplikasi', 16, (b) => b.hasil == null ? null : xl.TextCellValue(_sumberAff(b))),
          ],
          _KolXls('Biaya tambahan SKU (Rp)', 'dari kolom Excel', 16,
              (b) => b.rawExtra.isEmpty ? null : angkaAtauTeks(b.extra, b.rawExtra), angka: true),
        ]),
        _SeksiXls('HASIL AKHIR PER PCS', '#15803D', '#DCFCE7', [
          _KolXls('Total potongan (Rp)', 'semua biaya platform', 16, (b) => n(b.hasil?.potongan), angka: true),
          _KolXls('Dana diterima (Rp)', 'estimasi dana cair', 16, (b) => n(b.hasil?.dana), angka: true),
          _KolXls('Laba bersih (Rp)', 'setelah modal', 16, (b) => n(b.hasil?.laba), angka: true, gaya: 2),
          _KolXls('Keterangan', 'rugi / tipis / sedang / tinggi', 17,
              (b) => b.statusLabel == null ? null : xl.TextCellValue(b.statusLabel!), gaya: 4),
          _KolXls('Margin (%)', 'laba / harga jual', 11, (b) => n(b.hasil?.margin), angka: true, nf: 'dec'),
        ]),
        if (wajibKol.isNotEmpty)
          _SeksiXls('BIAYA WAJIB PLATFORM', '#1D4ED8', '#DBEAFE', [
            for (final k in wajibKol)
              _KolXls(k, subTarif(wajibTarif, k), 17, (b) => n(nWajib[b]?[k]), angka: true),
          ]),
        if (ongkir.isNotEmpty)
          _SeksiXls('GRATIS ONGKIR · PROMO IKLAN', '#0F766E', '#CCFBF1', [
            _KolXls('Program', '', 22, (b) => ongkir[b] == null ? null : xl.TextCellValue(ongkir[b]!.program)),
            _KolXls('Ukuran dipakai', 'biasa / khusus', 14, (b) => ongkir[b] == null ? null : xl.TextCellValue(ongkir[b]!.ukuran)),
            _KolXls('Dasar penentuan ukuran', 'dari berat produk', 34, (b) {
              final o = ongkir[b];
              return o == null ? null : xl.TextCellValue(_dasarUkuran(b, o.ukuran));
            }),
            _KolXls('Promo Iklan', 'Ya = tarif diganti', 12, (b) {
              final o = ongkir[b];
              return o == null ? null : xl.TextCellValue(o.iklan ? 'Ya' : 'Tidak');
            }),
            _KolXls('Tarif dipakai', 'sudah termasuk promo iklan', 24, (b) {
              final o = ongkir[b];
              return o == null || o.tarif.isEmpty ? null : xl.TextCellValue(o.tarif);
            }),
            _KolXls('Nominal setelah Promo Iklan (Rp)', 'per pcs', 20, (b) => n(ongkir[b]?.nominal), angka: true),
          ]),
        if (opsKol.isNotEmpty)
          _SeksiXls('BIAYA OPSIONAL · PROGRAM AKTIF', '#7E22CE', '#F3E8FF', [
            for (final k in opsKol)
              _KolXls(k, subTarif(opsTarif, k), 19, (b) => n(nOps[b]?[k]), angka: true),
          ]),
        _SeksiXls('CATATAN', '#B45309', '#FEF3C7', [
          _KolXls('Peringatan / perhatian', '', 60, (b) {
            final t = b.semuaPeringatan.join(' | ');
            return t.isEmpty ? null : xl.TextCellValue(t);
          }, gaya: 3),
          _KolXls('Keterangan error', '', 40, (b) {
            final t = b.keteranganError;
            return t.isEmpty ? null : xl.TextCellValue(t);
          }, gaya: 3),
        ]),
      ];
      final kolom = <_KolXls>[for (final x in secs) ...x.kol];
      final total = kolom.length;

      // ---- baris 1: judul, baris 2: info, baris 3: pita seksi, 4: judul kolom, 5: tarif
      final d = DateTime.now();
      String dua(int v) => v.toString().padLeft(2, '0');
      final tgl = '${dua(d.day)}/${dua(d.month)}/${d.year} ${dua(d.hour)}:${dua(d.minute)}';
      gabung(
        sh,
        0,
        total - 1,
        0,
        'HASIL HITUNG MASSAL · ${_plat.nama.toUpperCase()}',
        gaya(fg: '#FFFFFF', bg: warnaBrand, bold: true, size: 15),
      );
      gabung(
        sh,
        0,
        total - 1,
        1,
        'File: ${_namaFile ?? '-'}   ·   Dibuat: $tgl   ·   Semua angka Rupiah per pcs   ·   Pengaturan: ${_ringkasSet(_brand)}',
        gaya(fg: '#374151', bg: lembutBrand, size: 10, wrap: true),
      );
      sh.setRowHeight(0, 32);
      sh.setRowHeight(1, 34);

      var col = 0;
      for (final x in secs) {
        final c1 = col;
        final c2 = col + x.kol.length - 1;
        final rentang = c2 > c1 ? 'kolom ${_hurufKol(c1)}–${_hurufKol(c2)}' : 'kolom ${_hurufKol(c1)}';
        gabung(
          sh,
          c1,
          c2,
          2,
          '${x.nama}  ($rentang)',
          gaya(fg: '#FFFFFF', bg: x.band, bold: true, size: 10, ha: xl.HorizontalAlign.Center),
        );
        for (var k = 0; k < x.kol.length; k++) {
          final kl = x.kol[k];
          taruh(sh, col + k, 3, xl.TextCellValue(kl.judul),
              gaya(fg: '#111827', bg: x.head, bold: true, ha: xl.HorizontalAlign.Center, wrap: true));
          taruh(sh, col + k, 4, xl.TextCellValue(kl.sub),
              gaya(fg: '#4B5563', bg: x.head, italic: true, size: 9, ha: xl.HorizontalAlign.Center, wrap: true));
          sh.setColumnWidth(col + k, kl.lebar);
        }
        col += x.kol.length;
      }
      sh.setRowHeight(2, 24);
      sh.setRowHeight(3, 44);
      sh.setRowHeight(4, 30);

      // ---- data
      const warnaStatus = {
        'OK': ('#166534', '#DCFCE7'),
        'PERHATIAN': ('#92400E', '#FEF3C7'),
        'ERROR': ('#991B1B', '#FEE2E2'),
        'BELUM DIHITUNG': ('#4B5563', '#F3F4F6'),
      };
      for (var r = 0; r < _baris.length; r++) {
        final b = _baris[r];
        final bg = r.isOdd ? '#F8FAFC' : '#FFFFFF';
        for (var k = 0; k < kolom.length; k++) {
          final kl = kolom[k];
          final v = kl.isi(b);
          xl.CellStyle st;
          if (kl.gaya == 1) {
            final w = warnaStatus[statusTeks(b)]!;
            st = gaya(fg: w.$1, bg: w.$2, bold: true, ha: xl.HorizontalAlign.Center);
          } else if (kl.gaya == 2) {
            final lb = b.hasil?.laba;
            st = gaya(
              fg: lb == null ? '#111827' : (lb < 0 ? '#B91C1C' : '#15803D'),
              bg: bg,
              bold: true,
              ha: xl.HorizontalAlign.Right,
              nf: 'int',
            );
          } else if (kl.gaya == 4) {
            final l = b.statusLabel;
            final w = switch (l) {
              'Untung tinggi' => ('#065F46', '#D1FAE5'),
              'Untung sedang' => ('#166534', '#DCFCE7'),
              'Untung tipis' => ('#92400E', '#FEF3C7'),
              'Rugi' => ('#991B1B', '#FEE2E2'),
              _ => ('#4B5563', '#F3F4F6'),
            };
            st = l == null
                ? gaya(bg: bg)
                : gaya(fg: w.$1, bg: w.$2, bold: true, ha: xl.HorizontalAlign.Center);
          } else if (kl.gaya == 3) {
            st = gaya(bg: bg, wrap: true, va: xl.VerticalAlign.Top, size: 9);
          } else if (kl.angka) {
            st = gaya(bg: bg, ha: xl.HorizontalAlign.Right, nf: kl.nf);
          } else {
            st = gaya(bg: bg);
          }
          taruh(sh, k, 5 + r, v, st);
        }
      }

      // ---- Baris_Bermasalah
      final bm = ex['Baris_Bermasalah'];
      const headBm = ['Baris di file', 'Nama produk', 'Platform', 'Jenis', 'Keterangan'];
      for (var k = 0; k < headBm.length; k++) {
        taruh(bm, k, 0, xl.TextCellValue(headBm[k]),
            gaya(fg: '#FFFFFF', bg: '#374151', bold: true, ha: xl.HorizontalAlign.Center));
      }
      bm.setColumnWidth(0, 13);
      bm.setColumnWidth(1, 34);
      bm.setColumnWidth(2, 14);
      bm.setColumnWidth(3, 14);
      bm.setColumnWidth(4, 110);
      var rb = 1;
      for (final b in _baris) {
        if (!b.error && !b.perhatian) continue;
        final w = warnaStatus[b.error ? 'ERROR' : 'PERHATIAN']!;
        taruh(bm, 0, rb, xl.IntCellValue(b.no), gaya(ha: xl.HorizontalAlign.Center));
        taruh(bm, 1, rb, xl.TextCellValue(b.nama), gaya());
        taruh(bm, 2, rb, xl.TextCellValue(b.platformTeks), gaya());
        taruh(bm, 3, rb, xl.TextCellValue(b.error ? 'ERROR' : 'PERHATIAN'),
            gaya(fg: w.$1, bg: w.$2, bold: true, ha: xl.HorizontalAlign.Center));
        taruh(bm, 4, rb, xl.TextCellValue(b.error ? b.keteranganError : b.semuaPeringatan.join(' | ')),
            gaya(wrap: true, va: xl.VerticalAlign.Top));
        rb++;
      }

      // ---- Rincian penghasilan per produk (format panjang, mudah difilter)
      final rc = ex['Rincian_Penghasilan'];
      const headRc = ['Baris di file', 'Nama produk', 'Komponen', 'Jenis', 'Rp', 'Keterangan'];
      for (var k = 0; k < headRc.length; k++) {
        taruh(rc, k, 0, xl.TextCellValue(headRc[k]),
            gaya(fg: '#FFFFFF', bg: warnaBrand, bold: true, ha: xl.HorizontalAlign.Center));
      }
      rc.setColumnWidth(0, 13);
      rc.setColumnWidth(1, 34);
      rc.setColumnWidth(2, 36);
      rc.setColumnWidth(3, 22);
      rc.setColumnWidth(4, 16);
      rc.setColumnWidth(5, 60);
      var rr = 1;
      for (final b in _baris) {
        for (final e in _susunPenghasilan(b)) {
          final jenis = switch (e.jenis) {
            0 => 'Harga jual (omset kotor)',
            1 => 'Pengurang',
            2 => 'Dana diterima',
            _ => 'Laba bersih',
          };
          final tebal = e.jenis != 1;
          final bg = e.jenis == 2 ? '#DCFCE7' : (e.jenis == 3 ? '#E0F2FE' : (e.jenis == 0 ? '#F3F4F6' : '#FFFFFF'));
          taruh(rc, 0, rr, xl.IntCellValue(b.no), gaya(bg: bg, ha: xl.HorizontalAlign.Center));
          taruh(rc, 1, rr, xl.TextCellValue(b.nama), gaya(bg: bg));
          taruh(rc, 2, rr, xl.TextCellValue(e.label), gaya(bg: bg, bold: tebal));
          taruh(rc, 3, rr, xl.TextCellValue(jenis), gaya(bg: bg));
          taruh(rc, 4, rr, n(e.amount), gaya(bg: bg, bold: tebal, ha: xl.HorizontalAlign.Right, nf: 'int'));
          taruh(rc, 5, rr, xl.TextCellValue(e.sub ?? ''), gaya(bg: bg, size: 9));
          rr++;
        }
      }

      // ---- Pengaturan yang dipakai (supaya hasil bisa dilacak ulang)
      final pg = ex['Pengaturan'];
      taruh(pg, 0, 0, xl.TextCellValue('Platform'), gaya(fg: '#FFFFFF', bg: '#374151', bold: true, ha: xl.HorizontalAlign.Center));
      taruh(pg, 1, 0, xl.TextCellValue('Pengaturan'), gaya(fg: '#FFFFFF', bg: '#374151', bold: true, ha: xl.HorizontalAlign.Center));
      pg.setColumnWidth(0, 16);
      pg.setColumnWidth(1, 130);
      var rp = 1;
      for (final id in {for (final b in _baris) if (b.platformId.isNotEmpty) b.platformId}) {
        taruh(pg, 0, rp, xl.TextCellValue(id), gaya());
        taruh(pg, 1, rp, xl.TextCellValue(_ringkasSet(id)), gaya(wrap: true));
        rp++;
      }

      final out = ex.encode();
      if (out == null) throw StateError('Gagal menyusun file Excel.');
      final dasar = (_namaFile ?? 'data').replaceAll(RegExp(r'\.(xlsx|csv)$', caseSensitive: false), '');
      final path = await _simpan('hasil_massal_$dasar.xlsx', out);
      if (path != null) _info('Hasil tersimpan', detail: path);
    } catch (e) {
      _info('Gagal membuat file hasil', detail: '$e', jenis: IosToastJenis.galat);
    }
  }

  // ------------------------------------------------------------------ UI
  int get _nOk => _baris.where((b) => b.ok).length;
  int get _nPerhatian => _baris.where((b) => b.perhatian).length;
  int get _nError => _baris.where((b) => b.error).length;
  int get _nRugi => _baris.where((b) => b.rugi).length;

  static const Color _merah = Color(0xFFFF3B30);
  static const Color _hijau = Color(0xFF34C759);
  static const Color _oranye = Color(0xFFFF9500);
  static const Color _abu = Color(0xFF8E8E93);

  // ---- komponen gaya iOS: daftar berkelompok (grouped inset list)
  Widget _garis() => Padding(
    padding: const EdgeInsets.only(left: 16),
    child: Container(height: 0.5, color: cLine),
  );

  Widget _grup(
    List<Widget> rows, {
    String? judul,
    Widget? trailing,
    String? footer,
  }) {
    final isi = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) isi.add(_garis());
      isi.add(rows[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (judul != null || trailing != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      (judul ?? '').toUpperCase(),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.3,
                        color: cMute,
                      ),
                    ),
                  ),
                  if (trailing != null) trailing,
                ],
              ),
            ),
          Container(
            decoration: BoxDecoration(
              color: cSurface,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(children: isi),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer, style: TextStyle(fontSize: 12, height: 1.35, color: cMute)),
            ),
        ],
      ),
    );
  }

  Widget _row({
    IconData? ikon,
    Color? warnaIkon,
    required String judul,
    String? sub,
    Widget? trailing,
    VoidCallback? onTap,
    Color? warnaJudul,
    bool aktif = false,
  }) {
    final isi = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (ikon != null) ...[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: warnaIkon ?? _plat.warna,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(ikon, size: 18, color: Colors.white),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  judul,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: aktif ? FontWeight.w700 : FontWeight.w500,
                    color: warnaJudul ?? cText,
                  ),
                ),
                if (sub != null && sub.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub, style: TextStyle(fontSize: 12.5, height: 1.3, color: cMute)),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing],
        ],
      ),
    );
    final konten = onTap == null ? isi : InkWell(onTap: onTap, child: isi);
    if (!aktif) return konten;
    // Baris yang sedang aktif: latar tipis + garis aksen di kiri, jelas sekilas.
    final w = _plat.warna;
    return Container(
      decoration: BoxDecoration(
        color: w.withValues(alpha: 0.07),
        border: Border(left: BorderSide(color: w, width: 3)),
      ),
      child: konten,
    );
  }

  Widget _nilaiKanan(String t, {bool tebal = false}) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 260),
    child: Text(
      t,
      textAlign: TextAlign.right,
      style: TextStyle(fontSize: 14.5, fontWeight: tebal ? FontWeight.w800 : FontWeight.w600, color: cText),
    ),
  );

  Widget _panah() => Icon(Icons.chevron_right_rounded, size: 22, color: cMute);

  Widget _hero() {
    final p = _plat;
    return Row(
      children: [
        _LogoPlatform(p),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.nama,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.6,
                  height: 1.1,
                  color: cText,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Hitung potongan dan laba banyak produk dari Excel.',
                style: TextStyle(fontSize: 13, color: cMute),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Pilihan brand. Hilang bila layar dibuka dari halaman brand.
  Widget _pemilihBrand() {
    final kunci = widget.brand != null && _mesin.containsKey(widget.brand);
    if (kunci) return const SizedBox.shrink();
    // Semua brand selalu muat satu baris: lebar dibagi sesuai panjang nama,
    // teks mengecil otomatis bila ruang sempit (tidak ada yang terpotong).
    return Row(
      children: [
        for (var i = 0; i < _kPlatform.length; i++)
          Expanded(
            flex: _kPlatform[i].nama.length + 4,
            child: Padding(
              padding: EdgeInsets.only(right: i == _kPlatform.length - 1 ? 0 : 4),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _gantiBrand(_kPlatform[i].id),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                  decoration: BoxDecoration(
                    color: _kPlatform[i].id == _brand ? cSurface : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _kPlatform[i].nama,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: _kPlatform[i].id == _brand ? FontWeight.w600 : FontWeight.w500,
                        color: _kPlatform[i].id == _brand ? _kPlatform[i].warna : cMute,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    _titleBack.ensure(this);
    final lebar = MediaQuery.of(context).size.width;
    final dua = lebar >= 1000;
    final kiri = _bagianPengaturan();
    final kanan = _bagianKanan();
    return Scaffold(
      backgroundColor: cBg,
      appBar: _desktop
          ? null
          : AppBar(
              title: const Text('Hitung Massal', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
              centerTitle: true,
              backgroundColor: cBg,
              elevation: 0,
              scrolledUnderElevation: 0,
            ),
      body: SafeArea(
        top: false,
        child: dua
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 440,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(28, 22, 14, 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _hero(),
                          if (widget.brand == null) const SizedBox(height: 12),
                          _pemilihBrand(),
                          const SizedBox(height: 22),
                          kiri,
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(14, 22, 28, 40),
                      child: kanan,
                    ),
                  ),
                ],
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 40),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _hero(),
                    if (widget.brand == null) const SizedBox(height: 12),
                    _pemilihBrand(),
                    const SizedBox(height: 20),
                    kiri,
                    kanan,
                  ],
                ),
              ),
      ),
    );
  }

  // ------------------------------------------------------ sheet & dialog iOS
  Future<T?> _sheet<T>(Widget Function(BuildContext) isi) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (ctx) {
        final mq = MediaQuery.of(ctx);
        // Ketuk di mana saja di luar kartu = tutup. Kartu sendiri menyerap
        // ketukan supaya tidak ikut menutup.
        return Material(
          color: Colors.transparent,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(ctx).maybePop(),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 580, maxHeight: mq.size.height * 0.9),
                child: Padding(
                  padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {},
                    child: Container(
                      decoration: BoxDecoration(
                        color: cBg,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: isi(ctx),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _grabber() => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 2),
    child: Center(
      child: Container(
        width: 38,
        height: 5,
        decoration: BoxDecoration(color: cLine, borderRadius: BorderRadius.circular(3)),
      ),
    ),
  );

  Future<bool> _konfirmasi(String judul, String pesan, String tombol) async {
    final r = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(judul),
        content: Padding(padding: const EdgeInsets.only(top: 8), child: Text(pesan)),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tombol),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _menuReset() async {
    final pilih = await showCupertinoModalPopup<String>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text('Reset ${_plat.nama}'),
        message: const Text('Data tersimpan otomatis. Pilih bagian yang ingin dihapus.'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(ctx).pop('file'),
            child: const Text('Hapus file & hasil'),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(ctx).pop('set'),
            child: const Text('Reset pengaturan'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(ctx).pop('semua'),
            child: const Text('Reset semua (file + pengaturan)'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Batal'),
        ),
      ),
    );
    if (pilih == null) return;
    final pesan = switch (pilih) {
      'file' => 'File yang diunggah dan hasil hitungnya akan dihapus. Pengaturan tetap.',
      'set' => 'Status toko, program, affiliasi, dan biaya tambahan ${_plat.nama} kembali ke bawaan.',
      _ => 'File, hasil, dan semua pengaturan ${_plat.nama} akan dihapus.',
    };
    if (!await _konfirmasi('Reset ${_plat.nama}?', pesan, 'Hapus')) return;
    setState(() {
      if (pilih == 'file' || pilih == 'semua') _kosongkanFile();
      if (pilih == 'set' || pilih == 'semua') {
        _set[_brand] = BulkSetting();
        _affC[_brand]?.text = '';
        _sudahHitung = false;
        for (final b in _baris) {
          b.hasil = null;
          b.errorHitung = null;
        }
      }
    });
    await _simpanSet();
    await _simpanSesi();
    _info('Reset ${_plat.nama} selesai', jenis: IosToastJenis.info);
  }

  // ------------------------------------------------- pengaturan per platform
  static const Map<String, String> _judulGrup = {
    'xtra': 'Promo XTRA (pilih salah satu)',
    'spaylater': 'SPayLater 0% (pilih tenor)',
    'gxp': 'Growth Xtra (pilih salah satu)',
    'sap': 'Program SAP (pilih tingkat)',
    'fbb': 'Biaya FBB (pilih ukuran)',
  };

  String _labelProg(BulkEngine m, String k) {
    for (final p in m.program) {
      if (p.kode == k) return p.label ?? _labelKode(k);
    }
    return _labelKode(k);
  }

  String _subBiaya(BulkBiaya b) {
    final nilai = b.persen
        ? '${_angkaStr(b.nilai)}%${b.cap == null ? '' : ' maks ${cmpRp(b.cap!)}'}'
        : cmpRp(b.nilai);
    return '${b.seller ? 'Voucher / subsidi seller' : 'Biaya platform'} · $nilai';
  }

  Widget _bagianPengaturan() {
    final m = _m;
    final s = _set[_brand]!;
    final warna = _plat.warna;
    final statusAktif = s.status.isEmpty
        ? (m.statusKode.isEmpty ? '' : m.statusKode.first)
        : s.status;
    final programs = m.program;
    final out = <Widget>[];

    // ---- judul + reset
    out.add(
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 0, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Pengaturan',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: cText,
                    ),
                  ),
                  Text(
                    'Langkah 1 · berlaku untuk semua produk di file · tersimpan otomatis',
                    style: TextStyle(fontSize: 12, height: 1.3, color: cMute),
                  ),
                ],
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: _merah),
              onPressed: (_menghitung || _membaca) ? null : _menuReset,
              child: const Text('Reset', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );

    // ---- status toko
    if (m.statusKode.length >= 2) {
      out.add(
        _grup(
          [
            Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<String>(
                  groupValue: statusAktif,
                  backgroundColor: cSurface2,
                  thumbColor: Colors.white,
                  children: {
                    for (final k in m.statusKode)
                      k: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                        child: Text(
                          _labelStatus(k),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: statusAktif == k ? Colors.black : cText,
                          ),
                        ),
                      ),
                  },
                  onValueChanged: (v) {
                    if (v != null) _ubahSet(() => s.status = v);
                  },
                ),
              ),
            ),
          ],
          judul: 'Status toko',
        ),
      );
    }

    // Biaya wajib sengaja tidak ditampilkan di sini (tidak bisa diubah, hanya
    // memenuhi layar). Tetap ada di sheet Petunjuk template dan tetap dihitung.

    // ---- program & biaya opsional
    Widget barisProgram(BulkProgram p) {
      final on = s.program.contains(p.kode);
      void ketuk() => _ubahSet(() {
        if (on) {
          s.program.remove(p.kode);
        } else {
          if (p.grup != null) {
            for (final q in programs) {
              if (q.grup == p.grup) s.program.remove(q.kode);
            }
          }
          s.program.add(p.kode);
        }
      });
      return _row(
        judul: p.label ?? _labelKode(p.kode),
        sub: p.keterangan,
        aktif: on,
        onTap: ketuk,
        trailing: CupertinoSwitch(
          value: on,
          // ignore: deprecated_member_use
          activeColor: warna,
          onChanged: (_) => ketuk(),
        ),
      );
    }

    // Grup "pilih salah satu": daftar pilihan bertanda centang (bukan sakelar),
    // supaya jelas hanya satu yang bisa aktif. Ada pilihan "Tidak dipakai".
    Widget barisPilih(BulkProgram p, List<BulkProgram> anggota) {
      final on = s.program.contains(p.kode);
      return _row(
        judul: p.label ?? _labelKode(p.kode),
        sub: p.keterangan,
        aktif: on,
        onTap: () => _ubahSet(() {
          for (final q in anggota) {
            s.program.remove(q.kode);
          }
          s.program.add(p.kode);
        }),
        trailing: SizedBox(
          width: 24,
          child: on ? Icon(Icons.check_rounded, size: 24, color: warna) : null,
        ),
      );
    }

    Widget barisTidakDipakai(List<BulkProgram> anggota) {
      final kosong = !anggota.any((q) => s.program.contains(q.kode));
      return _row(
        judul: 'Tidak dipakai',
        warnaJudul: kosong ? null : cMute,
        onTap: () => _ubahSet(() {
          for (final q in anggota) {
            s.program.remove(q.kode);
          }
        }),
        trailing: SizedBox(
          width: 24,
          child: kosong ? Icon(Icons.check_rounded, size: 24, color: warna) : null,
        ),
      );
    }

    if (programs.isEmpty) {
      out.add(
        _grup(
          [_row(judul: '${m.nama} tidak punya program opsional.')],
          judul: 'Program & biaya opsional',
        ),
      );
    } else {
      // Kepala bagian: judul + jumlah yang aktif + tombol matikan semua.
      final nAktif = programs.where((q) => s.program.contains(q.kode)).length;
      out.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 0, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Program & biaya opsional',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: cText,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: nAktif > 0 ? warna.withValues(alpha: 0.14) : cSurface2,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  nAktif > 0 ? '$nAktif aktif' : 'Tidak ada yang aktif',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: nAktif > 0 ? warna : cMute,
                  ),
                ),
              ),
              if (nAktif > 0)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: _merah,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _ubahSet(() {
                    for (final q in programs) {
                      s.program.remove(q.kode);
                    }
                  }),
                  child: const Text(
                    'Matikan semua',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      );
      var umum = <Widget>[];
      var umumPertama = true;
      void tutupUmum() {
        if (umum.isEmpty) return;
        out.add(
          _grup(
            umum,
            footer: umumPertama ? 'Berlaku untuk semua produk ${m.nama} di file.' : null,
          ),
        );
        umumPertama = false;
        umum = <Widget>[];
      }

      var i = 0;
      while (i < programs.length) {
        final p = programs[i];
        if (p.grup == null) {
          umum.add(barisProgram(p));
          i++;
        } else {
          tutupUmum();
          final g = p.grup!;
          final anggota = <BulkProgram>[];
          while (i < programs.length && programs[i].grup == g) {
            anggota.add(programs[i]);
            i++;
          }
          out.add(
            _grup(
              [
                barisTidakDipakai(anggota),
                for (final a in anggota) barisPilih(a, anggota),
              ],
              judul: _judulGrup[g] ?? _labelKode(g),
              footer: 'Pilih salah satu.',
            ),
          );
        }
      }
      tutupUmum();
    }

    final catatan = m.catatanProgram;
    if (catatan != null) {
      out.add(
        _grup([
          _row(
            ikon: Icons.info_outline_rounded,
            warnaIkon: _abu,
            judul: 'Catatan ${m.nama}',
            sub: 'Ketuk untuk membaca',
            onTap: () => _tolak('Catatan ${m.nama}', catatan),
            trailing: _panah(),
          ),
        ]),
      );
    }

    // ---- pilihan tambahan bergantung program (mis. ongkir TikTok)
    final daftar = m.opsi(s);
    final opsiRows = <Widget>[];
    for (var n = 0; n < daftar.length; n++) {
      final o = daftar[n];
      if (o.pilihan.isEmpty) continue;
      if (o.hanyaJika != null && !s.program.contains(o.hanyaJika)) continue;
      final aktif = s.pilih[o.kode] != null && o.pilihan.contains(s.pilih[o.kode])
          ? s.pilih[o.kode]!
          : o.pilihan.first;
      opsiRows.add(
        _row(
          judul: o.judul,
          onTap: () async {
            final v = await showCupertinoModalPopup<String>(
              context: context,
              builder: (ctx) => CupertinoActionSheet(
                title: Text(o.judul),
                actions: [
                  for (final x in o.pilihan)
                    CupertinoActionSheetAction(
                      isDefaultAction: x == aktif,
                      onPressed: () => Navigator.of(ctx).pop(x),
                      child: Text(x),
                    ),
                ],
                cancelButton: CupertinoActionSheetAction(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Batal'),
                ),
              ),
            );
            if (v == null) return;
            _ubahSet(() {
              s.pilih[o.kode] = v;
              for (var k = n + 1; k < daftar.length; k++) {
                s.pilih.remove(daftar[k].kode);
              }
            });
          },
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: Text(
                  aktif,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: cMute),
                ),
              ),
              _panah(),
            ],
          ),
        ),
      );
    }
    if (opsiRows.isNotEmpty) out.add(_grup(opsiRows, judul: 'Pilihan tambahan'));

    // ---- affiliasi bawaan
    if (m.punyaAff) {
      final ctl = _affC.putIfAbsent(
        _brand,
        () => TextEditingController(text: s.aff == null ? '' : _angkaStr(s.aff!)),
      );
      out.add(
        _grup(
          [
            _row(
              judul: 'Komisi affiliasi',
              sub: 'Dipakai bila kolom Afiliasi (%) di Excel kosong.',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Tooltip(
                    message: 'Excel terisi → dipakai Excel.\n'
                        'Excel kosong → dipakai angka ini.\n'
                        'Dua-duanya kosong → 0%.\n'
                        'Ketuk untuk penjelasan lengkap.',
                    preferBelow: false,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _tolak('Cara affiliasi dihitung', _teksAffiliasi(m)),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(Icons.info_outline_rounded, size: 20, color: cMute),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                width: 84,
                child: CupertinoTextField(
                  controller: ctl,
                  placeholder: '0',
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: BoxDecoration(
                    color: cSurface2,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  style: TextStyle(fontSize: 14, color: cText),
                  suffix: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text('%', style: TextStyle(fontSize: 14, color: cMute)),
                  ),
                  onChanged: (t) {
                    final a = _angka(_C(t), persen: true);
                    _ubahSet(() {
                      s.aff = (!a.kosong && a.nilai != null && a.nilai! >= 0 && a.nilai! <= 100)
                          ? a.nilai
                          : null;
                    });
                  },
                ),
              ),
                ],
              ),
            ),
          ],
          judul: 'Affiliasi bawaan',
          footer: 'Urutan pakai: kolom Excel yang terisi → angka ini → 0%.',
        ),
      );
    }

    // ---- biaya tambahan kustom
    if (m.punyaBiaya) {
      out.add(
        _grup(
          [
            for (var n = 0; n < s.biaya.length; n++)
              _row(
                ikon: s.biaya[n].seller ? Icons.sell_rounded : Icons.payments_rounded,
                warnaIkon: s.biaya[n].seller ? _oranye : warna,
                judul: s.biaya[n].nama,
                sub: _subBiaya(s.biaya[n]),
                onTap: () => _editBiaya(lama: s.biaya[n], idx: n),
                trailing: GestureDetector(
                  onTap: () => _ubahSet(() => s.biaya.removeAt(n)),
                  child: const Icon(Icons.remove_circle_rounded, size: 22, color: _merah),
                ),
              ),
            _row(
              ikon: Icons.add_rounded,
              warnaIkon: _hijau,
              judul: 'Tambah biaya',
              warnaJudul: warna,
              onTap: () => _editBiaya(),
            ),
          ],
          judul: 'Biaya tambahan',
          footer: 'Biaya platform masuk potongan; voucher / subsidi seller mengurangi harga jual. '
              'Berlaku untuk semua produk ${m.nama}.',
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }

  Future<void> _editBiaya({BulkBiaya? lama, int? idx}) async {
    final nama = TextEditingController(text: lama?.nama ?? '');
    final nilai = TextEditingController(text: lama == null ? '' : _angkaStr(lama.nilai));
    final cap = TextEditingController(text: lama?.cap == null ? '' : _angkaStr(lama!.cap!));
    var seller = lama?.seller ?? false;
    var persen = lama?.persen ?? true;
    String? err;
    final warna = _plat.warna;

    Widget kolom(String label, TextEditingController c, {String? hint, bool angka = false, String? suffix}) {
      return _row(
        judul: label,
        trailing: SizedBox(
          width: 170,
          child: CupertinoTextField(
            controller: c,
            placeholder: hint,
            textAlign: TextAlign.right,
            keyboardType: angka ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
            decoration: const BoxDecoration(),
            padding: const EdgeInsets.symmetric(vertical: 4),
            style: TextStyle(fontSize: 15, color: cText),
            suffix: suffix == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(suffix, style: TextStyle(fontSize: 15, color: cMute)),
                  ),
          ),
        ),
      );
    }

    final res = await _sheet<BulkBiaya>(
      (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _grabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: Row(
                children: [
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text('Batal', style: TextStyle(color: warna))),
                  Expanded(
                    child: Center(
                      child: Text(
                        lama == null ? 'Tambah biaya' : 'Ubah biaya',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: cText),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final v = _angka(_C(nilai.text), persen: persen);
                      final c = _angka(_C(cap.text));
                      if (nama.text.trim().isEmpty) {
                        setD(() => err = 'Nama biaya wajib diisi.');
                      } else if (v.kosong || v.nilai == null || v.nilai! < 0) {
                        setD(() => err = 'Nilai harus berupa angka, tidak negatif.');
                      } else if (persen && v.nilai! > 100) {
                        setD(() => err = 'Persen maksimal 100.');
                      } else if (persen && !c.kosong && (c.nilai == null || c.nilai! < 0)) {
                        setD(() => err = 'Batas maksimal harus berupa angka.');
                      } else {
                        Navigator.of(ctx).pop(
                          BulkBiaya(
                            nama: nama.text.trim(),
                            seller: seller,
                            persen: persen,
                            nilai: v.nilai!,
                            cap: (persen && !c.kosong) ? c.nilai : null,
                          ),
                        );
                      }
                    },
                    child: Text('Simpan', style: TextStyle(color: warna, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _grup([kolom('Nama', nama, hint: 'mis. Packing')]),
                    _grup([
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: SizedBox(
                          width: double.infinity,
                          child: CupertinoSlidingSegmentedControl<bool>(
                            groupValue: seller,
                            backgroundColor: cSurface2,
                            thumbColor: Colors.white,
                            children: const {
                              false: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Biaya platform', style: TextStyle(fontSize: 13, color: Colors.black))),
                              true: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Voucher / subsidi', style: TextStyle(fontSize: 13, color: Colors.black))),
                            },
                            onValueChanged: (v) {
                              if (v != null) setD(() => seller = v);
                            },
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: SizedBox(
                          width: double.infinity,
                          child: CupertinoSlidingSegmentedControl<bool>(
                            groupValue: persen,
                            backgroundColor: cSurface2,
                            thumbColor: Colors.white,
                            children: const {
                              true: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Persen (%)', style: TextStyle(fontSize: 13, color: Colors.black))),
                              false: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Rupiah tetap', style: TextStyle(fontSize: 13, color: Colors.black))),
                            },
                            onValueChanged: (v) {
                              if (v != null) setD(() => persen = v);
                            },
                          ),
                        ),
                      ),
                    ]),
                    _grup([
                      kolom(persen ? 'Persen dari harga' : 'Jumlah (Rp)', nilai,
                          hint: '0', angka: true, suffix: persen ? '%' : null),
                      if (persen) kolom('Batas maksimal (Rp)', cap, hint: 'opsional', angka: true),
                    ]),
                    if (err != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(err!, style: const TextStyle(color: _merah, fontSize: 12.5)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (res == null) return;
    final s = _set[_brand]!;
    _ubahSet(() {
      if (idx != null && idx < s.biaya.length) {
        s.biaya[idx] = res;
      } else {
        s.biaya.add(res);
      }
    });
  }

  // ------------------------------------------- kolom kanan: langkah -> hasil
  /// Tombol utama (terisi warna brand) dan tombol teks, dipakai kartu langkah.
  Widget _tombolUtama(String teks, VoidCallback? onTap, {bool sibuk = false}) => SizedBox(
    width: double.infinity,
    height: 46,
    child: FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: _plat.warna,
        foregroundColor: Colors.white,
        disabledBackgroundColor: _plat.warna.withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: onTap,
      child: sibuk
          ? const CupertinoActivityIndicator(color: Colors.white)
          : Text(teks, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
    ),
  );

  Widget _tombolTeks(String teks, VoidCallback? onTap, {Color? warna}) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: warna ?? _plat.warna,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: onTap,
    child: Text(teks, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
  );

  /// Satu langkah: nomor di kiri (centang bila selesai), judul + penjelasan, lalu isinya.
  Widget _langkah(int no, String judul, String sub, {Widget? isi, bool selesai = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: selesai ? _hijau : _plat.warna, shape: BoxShape.circle),
            child: selesai
                ? const Icon(Icons.check_rounded, size: 17, color: Colors.white)
                : Text('$no', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(judul, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: cText)),
                ),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 12.5, height: 1.35, color: cMute)),
                if (isi != null) ...[const SizedBox(height: 12), isi],
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _bagianKanan() {
    final adaFile = _namaFile != null || _baris.isNotEmpty || _fatal != null;
    final sibukApa = _membaca || _menghitung;
    final nProgram = _set[_brand]?.program.length ?? 0;
    final lebarLayar = MediaQuery.of(context).size.width;
    final letakPengaturan = lebarLayar >= 1000 ? 'di panel Pengaturan sebelah kiri' : 'di bagian Pengaturan di atas';

    final catatan = Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 18),
      child: Text(
        _diabaikan.isEmpty
            ? 'File dan hasil tersimpan otomatis. File brand lain akan ditolak.'
            : 'Kolom ${_diabaikan.map((e) => '"$e"').join(', ')} diabaikan: status toko dan program diatur di Pengaturan.',
        style: TextStyle(fontSize: 12, height: 1.35, color: cMute),
      ),
    );

    // Belum ada file: tiga langkah berurutan, tiap langkah punya satu tombol utama.
    // Sudah ada file: satu kartu berkas yang ringkas supaya hasil langsung terlihat.
    final langkah = adaFile
        ? Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Berkas', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cMute)),
                  const SizedBox(height: 4),
                  Text(
                    _namaFile ?? 'File belum dipilih',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: cText),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 0,
                    children: [
                      _tombolTeks('Ganti file', sibukApa ? null : _pilihFile),
                      _tombolTeks('Hapus', (sibukApa || _namaFile == null) ? null : _hapusFile, warna: _merah),
                      _tombolTeks('Unduh template', _sibukTemplate ? null : _unduhTemplate),
                      _tombolTeks('Daftar kolom', _bukaKolom),
                    ],
                  ),
                ],
              ),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _langkah(
                1,
                'Atur status toko & program',
                '$letakPengaturan. $nProgram program aktif, berlaku untuk semua produk di file.',
              ),
              _langkah(
                2,
                'Unduh template, lalu isi',
                'Isi kategori, modal, dan harga jual tiap produk di Excel.',
                isi: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _tombolUtama('Unduh template', _sibukTemplate ? null : _unduhTemplate, sibuk: _sibukTemplate),
                    const SizedBox(height: 4),
                    _tombolTeks('Lihat daftar kolom (wajib & opsional)', _bukaKolom),
                  ],
                ),
              ),
              _langkah(
                3,
                'Unggah file yang sudah diisi',
                '.xlsx atau .csv, maksimal $kMaksBarisMassal baris. Potongan, dana cair, dan laba muncul di sini.',
                isi: _tombolUtama('Pilih file', sibukApa ? null : _pilihFile, sibuk: _membaca),
              ),
            ],
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        langkah,
        catatan,
        if (_baris.isNotEmpty || _fatal != null) _bagianHasil(),
      ],
    );
  }

  Future<void> _hapusFile() async {
    if (!await _konfirmasi('Hapus file?', 'File dan hasil hitungnya dihapus. Pengaturan tetap.', 'Hapus')) return;
    setState(_kosongkanFile);
    await _simpanSesi();
  }

  /// Kartu aksi untuk grid Berkas (2 x 2).
  /// Satu jalur kategori ("A › B › C") dalam kotak kecil; segmen terakhir tebal.
  Widget _blokJalur(String jalur) {
    final seg = jalur.split('›').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(8)),
      child: Text.rich(
        TextSpan(
          children: [
            if (seg.length > 1)
              TextSpan(
                text: '${seg.sublist(0, seg.length - 1).join(' › ')} › ',
                style: TextStyle(color: cMute),
              ),
            TextSpan(
              text: seg.isEmpty ? jalur : seg.last,
              style: TextStyle(fontWeight: FontWeight.w700, color: cText),
            ),
          ],
        ),
        style: const TextStyle(fontSize: 12.5, height: 1.35),
      ),
    );
  }

  /// Pesan panjang dipecah per kalimat; jalur kategori jadi kotak sendiri-sendiri.
  Widget _rapiPesan(String teks, {Color? warna}) {
    final tw = warna ?? cText;
    final kalimat = teks.split(RegExp(r'(?<=[.;])\s+')).where((e) => e.trim().isNotEmpty).toList();
    final q = RegExp(r'"([^"]+)"');
    final out = <Widget>[];
    for (final k in kalimat) {
      final jalur = q.allMatches(k).where((m) => m.group(1)!.contains('›')).toList();
      if (jalur.isEmpty) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(k.trim(), style: TextStyle(fontSize: 13, height: 1.4, color: tw)),
          ),
        );
        continue;
      }
      final awal = k.substring(0, jalur.first.start).trim();
      final akhir = k.substring(jalur.last.end).replaceAll(RegExp(r'^[\s,.;]+|[\s.;,]+$'), '');
      out.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (awal.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    awal[0].toUpperCase() + awal.substring(1),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: tw),
                  ),
                ),
              for (final m in jalur) _blokJalur(m.group(1)!),
              if (akhir.isNotEmpty) Text(akhir, style: TextStyle(fontSize: 12, color: cMute)),
            ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }

  /// Ringkasan uang satu produk per pcs: omset kotor, potongan, dana, laba.
  Widget _ringkasUang(_Baris b, {bool laba = true}) {
    final h = b.hasil;
    if (h == null || b.sell == null) return const SizedBox.shrink();
    Widget sel(String l, String v, {Color? w}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: cMute)),
          const SizedBox(height: 2),
          Text(
            v,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: w ?? cText),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          sel('Omset kotor', cmpRp(b.sell!)),
          sel('Potongan', cmpRp(h.potongan)),
          sel('Dana diterima', cmpRp(h.dana)),
          if (laba) sel('Laba', cmpRp(h.laba), w: h.laba < 0 ? _merah : _hijau),
        ],
      ),
    );
  }

  /// Daftar kolom template (wajib / opsional) dalam sheet.
  Future<void> _bukaKolom() {
    final warna = _plat.warna;
    final kolom = _kolom(_brand);
    return _sheet<void>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _grabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    'Kolom template',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: cText),
                  ),
                ),
                _TombolTutup(onTap: () => Navigator.of(ctx).pop()),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: _grup(
                [
                  for (final k in kolom)
                    _row(
                      judul: k.nama,
                      sub: k.ket,
                      trailing: Text(
                        (k.wajib || k.nama == 'kategori' || k.nama == 'id_kategori') ? 'Wajib' : 'Opsional',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: (k.wajib || k.nama == 'kategori' || k.nama == 'id_kategori') ? warna : cMute,
                        ),
                      ),
                    ),
                ],
                footer: 'Kategori boleh diganti ID kategori. Urutan kolom bebas; kolom lain boleh ditambah. '
                    'Berat boleh gram atau kg (500, 500 g, 0,5 kg, 2 kilo).',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(String label, int n, Color c, {VoidCallback? onTap}) => Expanded(
    child: Material(
      color: c.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$n', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: c)),
                    Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c)),
                  ],
                ),
              ),
              if (onTap != null) Icon(Icons.chevron_right_rounded, size: 20, color: c),
            ],
          ),
        ),
      ),
    ),
  );

  /// Susun kartu hitungan: sebaris bila lebar, dua-dua bila sempit.
  Widget _susunTile(List<Widget> t, bool lebar) {
    if (lebar) {
      return Row(
        children: [
          for (var i = 0; i < t.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            t[i],
          ],
        ],
      );
    }
    final baris = <Widget>[];
    for (var i = 0; i < t.length; i += 2) {
      if (i > 0) baris.add(const SizedBox(height: 10));
      baris.add(
        Row(
          children: [
            t[i],
            const SizedBox(width: 10),
            i + 1 < t.length ? t[i + 1] : const Expanded(child: SizedBox()),
          ],
        ),
      );
    }
    return Column(children: baris);
  }

  /// Sheet daftar produk bermasalah: nama produk, nomor baris di file, dan
  /// pesan tiap masalah. Ketuk produk untuk membuka rincian.
  Future<void> _bukaMasalah({required bool perhatian, bool rugi = false}) {
    final daftar = [
      for (final b in _baris)
        if (rugi ? b.rugi : (perhatian ? b.perhatian : b.error)) b,
    ];
    // Rugi: yang paling besar kerugiannya di paling atas.
    if (rugi) daftar.sort((a, b) => (a.hasil?.laba ?? 0).compareTo(b.hasil?.laba ?? 0));
    final judul = rugi ? 'Rugi' : (perhatian ? 'Perhatian' : 'Error');
    return _sheet<void>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _grabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$judul · ${daftar.length} produk',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: cText),
                      ),
                      Text(
                        rugi
                            ? 'Laba bersih minus. Naikkan harga jual atau cek modal dan program yang aktif.'
                            : (perhatian
                                ? 'Tetap dihitung, tapi sebaiknya dicek dulu.'
                                : 'Tidak bisa dihitung. Perbaiki di Excel lalu unggah ulang.'),
                        style: TextStyle(fontSize: 12.5, color: cMute),
                      ),
                    ],
                  ),
                ),
                _TombolTutup(onTap: () => Navigator.of(ctx).pop()),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: _grup(
                [for (final b in daftar) _barisMasalah(b, perhatian, rugi: rugi)],
                footer: rugi
                    ? 'Urut dari rugi terbesar per pcs. Ketuk produk untuk melihat rincian.'
                    : 'Nomor baris sesuai baris di file Excel. Ketuk produk untuk melihat rincian.',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _barisMasalah(_Baris b, bool perhatian, {bool rugi = false}) {
    final pesan = rugi
        ? [
            if (b.hasil != null)
              'Rugi ${cmpRp(-b.hasil!.laba)} per pcs · margin ${b.hasil!.margin.toStringAsFixed(1).replaceAll('.', ',')}%',
            ...b.semuaPeringatan,
          ]
        : perhatian
        ? b.semuaPeringatan
        : [for (final t in (b.pra.isNotEmpty ? b.pra : [if (b.errorHitung != null) b.errorHitung!])) _rapiTeks(t)];
    final kat = b.kategori.isNotEmpty ? b.kategori : b.idKategori;
    return InkWell(
      onTap: () => _bukaRincian(b),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                rugi
                    ? Icons.trending_down_rounded
                    : (perhatian ? Icons.warning_rounded : Icons.error_rounded),
                size: 20,
                color: perhatian && !rugi ? _oranye : _merah,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.label, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: cText)),
                  const SizedBox(height: 2),
                  Text(
                    'Baris ${b.no} di file${kat.isEmpty ? '' : ' · $kat'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: cMute),
                  ),
                  const SizedBox(height: 6),
                  for (var n = 0; n < pesan.length; n++)
                    _rapiPesan(pesan[n], warna: rugi ? (n == 0 ? _merah : cText) : (perhatian ? cText : _merah)),
                  _ringkasUang(b),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.chevron_right_rounded, size: 22, color: cMute),
            ),
          ],
        ),
      ),
    );
  }

  /// Daftar hasil. Layar lebar: tabel bergaya Excel (pita warna, judul kolom,
  /// keterangan kecil, garis tipis) dengan "Hasil akhir per pcs": Harga jual,
  /// Total potongan, Dana diterima, Laba bersih, Margin, Untung / Rugi.
  /// Layar sempit: daftar ringkas.
  Widget _daftarRingkas(List<_Baris> rows) {
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text('Tidak ada baris untuk filter ini.', style: TextStyle(color: cMute)),
      );
    }
    const tinggi = 62.0;
    const hBand = 26.0, hJudul = 40.0, hSub = 30.0;
    const tHead = hBand + hJudul + hSub;
    const wHarga = 110.0, wPot = 116.0, wDana = 118.0, wLaba = 116.0, wMargin = 86.0, wKet = 128.0;
    const wTotal = wHarga + wPot + wDana + wLaba + wMargin + wKet;
    const wPanah = 40.0;

    // Warna pita seperti sheet Hasil di Excel.
    const abuTua = Color(0xFF374151), abuMuda = Color(0xFFE5E7EB);
    const hijauTua = Color(0xFF15803D), hijauMuda = Color(0xFFDCFCE7);
    const teksGelap = Color(0xFF111827), teksSub = Color(0xFF4B5563);
    final garis = cLine.withValues(alpha: 0.9);
    BoxDecoration sekat(Color? bg, {bool kiri = true, bool bawah = true}) => BoxDecoration(
      color: bg,
      border: Border(
        left: kiri ? BorderSide(color: garis, width: 0.5) : BorderSide.none,
        bottom: bawah ? BorderSide(color: garis, width: 0.5) : BorderSide.none,
      ),
    );

    Widget sel(double w, String t, {Color? warna, bool tebal = false}) => Container(
      width: w,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: sekat(null, bawah: false),
      child: Text(
        t,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
          color: warna ?? cText,
        ),
      ),
    );
    Widget pita(String t, Color bg, {double? w}) => Container(
      width: w,
      height: hBand,
      alignment: Alignment.center,
      color: bg,
      child: Text(
        t,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: Colors.white),
      ),
    );
    Widget judulKol(double? w, String t, Color bg, {bool kiri = false}) => Container(
      width: w,
      height: hJudul,
      alignment: kiri ? Alignment.centerLeft : Alignment.center,
      padding: EdgeInsets.only(left: kiri ? 48 : 6, right: 6),
      decoration: sekat(bg),
      child: Text(
        t,
        textAlign: kiri ? TextAlign.left : TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.2, color: teksGelap),
      ),
    );
    Widget subKol(double? w, String t, Color bg, {bool kiri = false}) => Container(
      width: w,
      height: hSub,
      alignment: kiri ? Alignment.centerLeft : Alignment.center,
      padding: EdgeInsets.only(left: kiri ? 48 : 6, right: 6),
      decoration: sekat(bg),
      child: Text(
        t,
        textAlign: kiri ? TextAlign.left : TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, height: 1.15, color: teksSub),
      ),
    );

    Widget kepalaTabel() => Column(
      children: [
        Row(
          children: [
            Expanded(child: pita('DATA PRODUK', abuTua)),
            pita('HASIL AKHIR PER PCS', hijauTua, w: wTotal),
            pita('', abuTua, w: wPanah),
          ],
        ),
        Row(
          children: [
            Expanded(child: judulKol(null, 'Produk', abuMuda, kiri: true)),
            judulKol(wHarga, 'Harga jual (Rp)', hijauMuda),
            judulKol(wPot, 'Total potongan (Rp)', hijauMuda),
            judulKol(wDana, 'Dana diterima (Rp)', hijauMuda),
            judulKol(wLaba, 'Laba bersih (Rp)', hijauMuda),
            judulKol(wMargin, 'Margin (%)', hijauMuda),
            judulKol(wKet, 'Keterangan', hijauMuda),
            judulKol(wPanah, '', abuMuda),
          ],
        ),
        Row(
          children: [
            Expanded(child: subKol(null, 'nama · baris di file · kategori', abuMuda, kiri: true)),
            subKol(wHarga, 'omset kotor per pcs', hijauMuda),
            subKol(wPot, 'semua biaya platform', hijauMuda),
            subKol(wDana, 'estimasi dana cair', hijauMuda),
            subKol(wLaba, 'setelah modal', hijauMuda),
            subKol(wMargin, 'laba / harga jual', hijauMuda),
            subKol(wKet, 'untung / rugi', hijauMuda),
            subKol(wPanah, '', abuMuda),
          ],
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, c) {
        final lebar = _sudahHitung && c.maxWidth >= 900;
        final maxH = (MediaQuery.of(context).size.height * 0.6).clamp(320.0, 640.0).toDouble();
        final h = (rows.length * tinggi + (lebar ? tHead : 0)).clamp(tinggi, maxH).toDouble();
        return Container(
          height: h,
          decoration: BoxDecoration(
            color: cSurface,
            borderRadius: BorderRadius.circular(lebar ? 8 : 12),
            border: lebar ? Border.all(color: garis, width: 0.5) : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              if (lebar) kepalaTabel(),
              Expanded(
                child: ListView.builder(
                  itemCount: rows.length,
                  itemExtent: tinggi,
                  itemBuilder: (context, i) {
                    final b = rows[i];
                    final hh = b.hasil;
                    IconData ik;
                    Color wk;
                    String sub;
                    if (b.error) {
                      ik = Icons.error_rounded;
                      wk = _merah;
                      sub = b.keteranganError;
                    } else if (b.perhatian) {
                      ik = Icons.warning_rounded;
                      wk = _oranye;
                      sub = b.semuaPeringatan.first;
                    } else if (_sudahHitung && hh != null) {
                      ik = Icons.check_circle_rounded;
                      wk = _hijau;
                      sub = lebar
                          ? hh.kategori
                          : 'Omset ${cmpRp(b.sell ?? 0)} · Potongan ${cmpRp(hh.potongan)} · Dana ${cmpRp(hh.dana)}';
                    } else {
                      ik = Icons.circle_outlined;
                      wk = _abu;
                      sub = 'Siap dihitung';
                    }
                    final label = b.statusLabel;
                    final wh = _warnaHasil(label);
                    final lb = hh?.laba;
                    return InkWell(
                      onTap: () => _bukaRincian(b),
                      child: Container(
                        padding: EdgeInsets.only(left: 16, right: lebar ? 0 : 16),
                        decoration: BoxDecoration(
                          color: lebar && i.isOdd ? cSurface2.withValues(alpha: 0.45) : null,
                          border: Border(bottom: BorderSide(color: garis, width: 0.5)),
                        ),
                        child: Row(
                          children: [
                            Icon(ik, size: 20, color: wk),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: cText),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Baris ${b.no} · $sub',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12.5, color: b.error ? _merah : cMute),
                                  ),
                                ],
                              ),
                            ),
                            if (lebar) ...[
                              if (hh == null || b.sell == null)
                                Container(width: wTotal, decoration: sekat(null, bawah: false))
                              else ...[
                                sel(wHarga, cmpRp(b.sell!)),
                                sel(wPot, cmpRp(hh.potongan)),
                                sel(wDana, cmpRp(hh.dana)),
                                sel(wLaba, cmpRp(hh.laba), warna: lb! < 0 ? _merah : _hijau, tebal: true),
                                sel(wMargin, '${hh.margin.toStringAsFixed(1)}%', warna: cMute),
                                Container(
                                  width: wKet,
                                  alignment: Alignment.center,
                                  decoration: sekat(null, bawah: false),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: wh.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      label ?? '',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: wh),
                                    ),
                                  ),
                                ),
                              ],
                              Container(
                                width: wPanah,
                                alignment: Alignment.center,
                                decoration: sekat(null, bawah: false),
                                child: Icon(Icons.chevron_right_rounded, size: 20, color: cMute),
                              ),
                            ] else ...[
                              if (hh != null) ...[
                                const SizedBox(width: 10),
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      cmpRp(hh.laba),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: hh.laba < 0 ? _merah : _hijau,
                                      ),
                                    ),
                                    Text(
                                      '$label · ${hh.margin.toStringAsFixed(1)}%',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: wh),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(width: 4),
                              Icon(Icons.chevron_right_rounded, size: 20, color: cMute),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bagianHasil() {
    final judul = _sudahHitung ? 'Hasil' : 'Pra-cek';
    if (_fatal != null) {
      return _grup(
        [_row(ikon: Icons.error_rounded, warnaIkon: _merah, judul: 'File bermasalah', sub: _rapiTeks(_fatal!))],
        judul: judul,
      );
    }
    final nPra = _baris.where((b) => b.pra.isNotEmpty).length;
    final tiles = _sudahHitung
        ? [
            _tile('Berhasil', _nOk, _hijau),
            if (_nPerhatian > 0)
              _tile('Perhatian', _nPerhatian, _oranye, onTap: () => _bukaMasalah(perhatian: true)),
            _tile('Rugi', _nRugi, _merah,
                onTap: _nRugi > 0 ? () => _bukaMasalah(perhatian: false, rugi: true) : null),
            _tile('Error', _nError, _merah, onTap: _nError > 0 ? () => _bukaMasalah(perhatian: false) : null),
            _tile('Total baris', _baris.length, accent),
          ]
        : [
            _tile('Siap dihitung', _baris.length - nPra, _hijau),
            _tile('Bermasalah', nPra, _merah, onTap: nPra > 0 ? () => _bukaMasalah(perhatian: false) : null),
            _tile('Total baris', _baris.length, accent),
          ];
    final tampil = [
      for (final b in _baris)
        if (switch (_saring) {
          _Saring.semua => true,
          _Saring.ok => b.ok,
          _Saring.perhatian => b.perhatian,
          _Saring.rugi => b.rugi,
          _Saring.error => b.error,
        })
          b,
    ];
    final warna = _plat.warna;
    final hitungOff = _menghitung || _baris.length == nPra;
    final bentuk = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    const teksTombol = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 4, 8),
            child: Text(
              judul.toUpperCase(),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, letterSpacing: 0.3, color: cMute),
            ),
          ),
          LayoutBuilder(builder: (context, c) => _susunTile(tiles, c.maxWidth >= 480)),
          if (_dilewati > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
              child: Text('$_dilewati baris kosong diabaikan.', style: TextStyle(fontSize: 12, color: cMute)),
            ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: warna,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: bentuk,
                    textStyle: teksTombol,
                  ),
                  onPressed: hitungOff ? null : _hitung,
                  child: Text(_sudahHitung ? 'Hitung ulang' : 'Hitung sekarang'),
                ),
              ),
              if (_sudahHitung) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: warna.withValues(alpha: 0.12),
                      foregroundColor: warna,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: bentuk,
                      textStyle: teksTombol,
                    ),
                    onPressed: _unduhHasil,
                    child: const Text('Unduh Excel'),
                  ),
                ),
              ],
            ],
          ),
          if (_menghitung) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: _progress == 0 ? null : _progress, color: warna),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: CupertinoSlidingSegmentedControl<_Saring>(
                  groupValue: _saring,
                  backgroundColor: cSurface2,
                  thumbColor: Colors.white,
                  children: {
                    for (final s in _Saring.values)
                      s: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          switch (s) {
                            _Saring.semua => 'Semua',
                            _Saring.ok => 'Berhasil',
                            _Saring.perhatian => 'Perhatian',
                            _Saring.rugi => _sudahHitung ? 'Rugi ($_nRugi)' : 'Rugi',
                            _Saring.error => 'Error',
                          },
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _saring == s ? Colors.black : cText,
                          ),
                        ),
                      ),
                  },
                  onValueChanged: (v) {
                    if (v != null) setState(() => _saring = v);
                  },
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Tabel lengkap',
                color: warna,
                onPressed: tampil.isEmpty ? null : () => _bukaPenuh(tampil),
                icon: const Icon(Icons.open_in_full_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _daftarRingkas(tampil),
          if (_sudahHitung)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
              child: Text(
                'Ketuk produk untuk melihat rincian. Semua kolom biaya ada di Tabel lengkap.',
                style: TextStyle(fontSize: 12, color: cMute),
              ),
            ),
        ],
      ),
    );
  }


  // ------------------------------------------------- kolom biaya opsional
  /// Biaya wajib = kelompok "Biaya Platform …" (admin / komisi / proses
  /// pesanan) dan "Biaya wajib". Semua baris lain (Gratis Ongkir ukuran
  /// biasa / khusus, Promo Iklan, program, pajak, voucher, affiliasi, biaya
  /// tambahan) adalah biaya aktif pilihan dan masing-masing jadi kolom sendiri.
  bool _lineOpsional(String grup) {
    final g = bulkNorm(grup);
    return !(g.startsWith('biayaplatform') || g == 'biayawajib');
  }

  /// Judul kolom biaya: SATU kolom per jenis biaya (tarif tidak ikut di judul,
  /// jadi tarif yang berbeda antar kategori tidak menggandakan kolom). Baris
  /// "Ukuran Biasa / Khusus" digabung ke satu kolom program Gratis Ongkir.
  String _headerOpsi(String label, String grup, String? note) {
    if (bulkNorm(label).startsWith('ukuran')) {
      final g = grup.replaceFirst(RegExp(r'^Biaya\s+'), '').trim();
      return g.isEmpty ? 'Gratis Ongkir' : g;
    }
    return label;
  }

  /// Daftar judul kolom biaya opsional (urut kemunculan). Tarif yang berbeda
  /// antar kategori menjadi kolom berbeda.
  List<String> _kolOpsi() {
    final out = <String>[];
    for (final b in _baris) {
      final h = b.hasil;
      if (h == null) continue;
      for (final r in h.rincian) {
        if (!_lineOpsional(r.grup)) continue;
        final k = _headerOpsi(r.label, r.grup, r.note);
        if (!out.contains(k)) out.add(k);
      }
    }
    return out;
  }

  /// Nominal biaya opsional satu baris: judul kolom -> Rp per pcs.
  Map<String, double> _nilaiOpsi(_Baris b) {
    final h = b.hasil;
    final out = <String, double>{};
    if (h == null) return out;
    for (final r in h.rincian) {
      if (!_lineOpsional(r.grup)) continue;
      final k = _headerOpsi(r.label, r.grup, r.note);
      out[k] = (out[k] ?? 0) + r.amount;
    }
    return out;
  }

  // ------------------------------------------------------------------ tabel
  // Seksi kolom: 0 data produk, 1 gratis ongkir / promo iklan, 2 biaya opsional,
  // 3 hasil akhir, 4 catatan. Warnanya sama dengan sheet Hasil di Excel.
  static const List<Color> _warnaBand = [
    Color(0xFF374151),
    Color(0xFF0F766E),
    Color(0xFF7E22CE),
    Color(0xFF15803D),
    Color(0xFFB45309),
  ];
  static const List<Color> _warnaHead = [
    Color(0xFFE5E7EB),
    Color(0xFFCCFBF1),
    Color(0xFFF3E8FF),
    Color(0xFFDCFCE7),
    Color(0xFFFEF3C7),
  ];
  static const List<String> _namaSeksi = [
    'DATA PRODUK',
    'GRATIS ONGKIR · PROMO IKLAN',
    'BIAYA OPSIONAL · PROGRAM AKTIF',
    'HASIL AKHIR PER PCS',
    'CATATAN',
  ];

  Widget _tabel(List<_Baris> rows, {bool penuh = false}) {
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text('Tidak ada baris untuk filter ini.', style: TextStyle(color: cMute)),
      );
    }
    final ops = _kolOpsi();
    final namaOngkir = <String>{
      for (final b in _baris)
        if (_ongkirBaris(b) case final o?) o.program,
    };
    final adaOngkir = namaOngkir.isNotEmpty;
    String rp(double? v) => v == null ? '' : cmpRp(v);
    _Kolom k(
      int seksi,
      String j,
      double w,
      String Function(_Baris, Map<String, double>) t, {
      bool kanan = true,
      bool tebal = false,
      Color? Function(_Baris)? warna,
      Color? Function(_Baris)? latar,
    }) => (
      seksi: seksi,
      judul: j,
      lebar: w,
      kanan: kanan,
      teks: t,
      warna: warna ?? ((_Baris _) => null),
      latar: latar ?? ((_Baris _) => null),
      tebal: tebal,
    );
    Color? tintHasil(_Baris b) =>
        b.hasil == null ? null : _warnaHasil(b.statusLabel).withValues(alpha: 0.2);

    final kol = <_Kolom>[
      k(0, 'Baris', 56, (b, _) => '${b.no}', kanan: false),
      k(0, 'Produk', 210, (b, _) => b.label, kanan: false),
      k(0, 'Kategori dipakai', 230, (b, _) => b.hasil?.kategori ?? b.kategori, kanan: false),
      k(0, 'Harga jual / omset (Rp)', 118, (b, _) => b.sell == null ? b.rawSell : cmpRp(b.sell!)),
      k(0, 'Modal (Rp)', 104, (b, _) => b.modal == null ? b.rawModal : cmpRp(b.modal!)),
      if (adaOngkir) ...[
        k(1, 'Ukuran Gratis Ongkir', 132, (b, _) => _ongkirBaris(b)?.ukuran ?? '', kanan: false),
        k(1, 'Promo Iklan', 96, (b, _) {
          final o = _ongkirBaris(b);
          return o == null ? '' : (o.iklan ? 'Ya' : 'Tidak');
        }, kanan: false),
        for (final o in ops)
          if (namaOngkir.contains(o)) k(1, 'Nominal setelah Promo Iklan (Rp)', 150, (b, nv) => rp(nv[o])),
      ],
      for (final o in ops)
        if (!namaOngkir.contains(o)) k(2, '$o (Rp)', 150, (b, nv) => rp(nv[o])),
      k(3, 'Total potongan (Rp)', 116, (b, _) => rp(b.hasil?.potongan)),
      k(3, 'Dana diterima (Rp)', 118, (b, _) => rp(b.hasil?.dana)),
      k(
        3,
        'Laba bersih (Rp)',
        116,
        (b, _) => rp(b.hasil?.laba),
        tebal: true,
        warna: (b) => b.hasil == null ? null : (b.hasil!.laba < 0 ? _merah : _hijau),
        latar: tintHasil,
      ),
      k(
        3,
        'Margin (%)',
        88,
        (b, _) => b.hasil == null ? '' : '${b.hasil!.margin.toStringAsFixed(1)}%',
        warna: (b) => b.hasil == null ? null : _warnaHasil(b.statusLabel),
        latar: tintHasil,
      ),
      k(
        3,
        'Status',
        128,
        (b, _) => b.statusLabel ?? '',
        kanan: false,
        tebal: true,
        warna: (b) => b.hasil == null ? null : _warnaHasil(b.statusLabel),
        latar: tintHasil,
      ),
    ];

    const tHead = 28.0 + 44.0;
    const lajur = 5.0;
    const teksGelap = Color(0xFF111827);
    final garis = cLine.withValues(alpha: 0.95);

    return LayoutBuilder(
      builder: (context, c) {
        final maxH = (MediaQuery.of(context).size.height * 0.55).clamp(320.0, 680.0);
        final tetap = kol.fold<double>(0, (a, x) => a + x.lebar) + 40 + lajur;
        final ket = (c.maxWidth - tetap) < 280 ? 280.0 : (c.maxWidth - tetap);
        final total = tetap + ket;
        final tinggi = penuh ? c.maxHeight : (rows.length * 44.0 + tHead).clamp(120.0, maxH);

        // ---- pita seksi (digabung per kelompok kolom)
        final pita = <Widget>[];
        for (var i = 0; i < kol.length;) {
          var j = i;
          var w = 0.0;
          while (j < kol.length && kol[j].seksi == kol[i].seksi) {
            w += kol[j].lebar;
            j++;
          }
          final sk = kol[i].seksi;
          pita.add(
            Container(
              width: w,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _warnaBand[sk],
                border: Border(left: BorderSide(color: Colors.white.withValues(alpha: 0.5), width: 1)),
              ),
              child: Text(
                _namaSeksi[sk],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: Colors.white),
              ),
            ),
          );
          i = j;
        }
        pita.add(
          Container(
            width: ket,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _warnaBand[4],
              border: Border(left: BorderSide(color: Colors.white.withValues(alpha: 0.5), width: 1)),
            ),
            child: Text(
              _namaSeksi[4],
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: Colors.white),
            ),
          ),
        );

        Widget judulSel(double w, String t, Color bg, {bool kanan = false, bool awal = false, int sk = 0}) => Container(
          width: w,
          height: 44,
          alignment: kanan ? Alignment.centerRight : Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: bg,
            border: Border(
              left: BorderSide(color: awal ? _warnaBand[sk].withValues(alpha: 0.7) : garis, width: awal ? 1 : 0.5),
              bottom: BorderSide(color: _warnaBand[sk].withValues(alpha: 0.7), width: 1.5),
            ),
          ),
          child: Text(
            t,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: kanan ? TextAlign.right : TextAlign.left,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.2, color: teksGelap),
          ),
        );

        final isi = SizedBox(
          width: total,
          height: tinggi,
          child: Column(
            children: [
              Row(children: [Container(width: lajur, height: 28, color: _warnaBand[0]), ...pita, Container(width: 40, height: 28, color: _warnaBand[0])]),
              Row(
                children: [
                  Container(width: lajur, height: 44, color: _warnaHead[0]),
                  for (var i = 0; i < kol.length; i++)
                    judulSel(
                      kol[i].lebar,
                      kol[i].judul,
                      _warnaHead[kol[i].seksi],
                      kanan: kol[i].kanan,
                      awal: i == 0 || kol[i - 1].seksi != kol[i].seksi,
                      sk: kol[i].seksi,
                    ),
                  judulSel(ket, 'Keterangan', _warnaHead[4], awal: true, sk: 4),
                  Container(width: 40, height: 44, color: _warnaHead[0]),
                ],
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: rows.length,
                  itemExtent: 44,
                  itemBuilder: (context, i) {
                    final b = rows[i];
                    final h = b.hasil;
                    final nv = _nilaiOpsi(b);
                    String ktr;
                    Color wk;
                    Color strip;
                    if (b.error) {
                      ktr = b.keteranganError;
                      wk = _merah;
                      strip = const Color(0xFF7F1D1D);
                    } else if (b.perhatian) {
                      ktr = b.semuaPeringatan.join(' | ');
                      wk = _oranye;
                      strip = _oranye;
                    } else if (_sudahHitung && h != null) {
                      ktr = 'OK · ${h.rincian.length} biaya';
                      wk = cSub;
                      strip = _warnaHasil(b.statusLabel);
                    } else {
                      ktr = 'Siap dihitung';
                      wk = cSub;
                      strip = _abu;
                    }
                    // selang-seling: baris genap terang, baris ganjil lebih gelap
                    final dasar = i.isOdd ? Color.alphaBlend(cText.withValues(alpha: 0.1), cSurface) : cSurface;

                    Widget sel(double w, String t, {bool kanan = false, Color? warna, bool tebal = false, Color? latar, bool awal = false, int sk = 0}) {
                      final teks = Text(
                        t,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: warna ?? cText,
                          fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
                        ),
                      );
                      return Container(
                        width: w,
                        alignment: kanan ? Alignment.centerRight : Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: latar == null ? null : Color.alphaBlend(latar, dasar),
                          border: Border(
                            left: BorderSide(
                              color: awal ? _warnaBand[sk].withValues(alpha: 0.6) : garis,
                              width: awal ? 1 : 0.5,
                            ),
                          ),
                        ),
                        child: t.isEmpty ? teks : Tooltip(message: t, child: teks),
                      );
                    }

                    return InkWell(
                      onTap: () => _bukaRincian(b),
                      child: Container(
                        decoration: BoxDecoration(
                          color: dasar,
                          border: Border(bottom: BorderSide(color: garis, width: 0.5)),
                        ),
                        child: Row(
                          children: [
                            Container(width: lajur, color: strip),
                            for (var x = 0; x < kol.length; x++)
                              sel(
                                kol[x].lebar,
                                kol[x].teks(b, nv),
                                kanan: kol[x].kanan,
                                tebal: kol[x].tebal,
                                warna: kol[x].warna(b),
                                latar: kol[x].latar(b) ??
                                    ((kol[x].seksi == 1 || kol[x].seksi == 2)
                                        ? _warnaBand[kol[x].seksi].withValues(alpha: 0.07)
                                        : null),
                                awal: x == 0 || kol[x - 1].seksi != kol[x].seksi,
                                sk: kol[x].seksi,
                              ),
                            sel(ket, ktr, warna: wk, awal: true, sk: 4, latar: _warnaBand[4].withValues(alpha: 0.05)),
                            Container(
                              width: 40,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(border: Border(left: BorderSide(color: garis, width: 0.5))),
                              child: Icon(Icons.chevron_right_rounded, size: 20, color: cMute),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
        return Container(
          decoration: BoxDecoration(
            color: cSurface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: garis, width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: _ScrollH(child: isi),
        );
      },
    );
  }

  /// Penjelasan warna tabel lengkap.
  Widget _legendaTabel() {
    Widget item(Color c, String t) => Padding(
      padding: const EdgeInsets.only(right: 16),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(t, style: TextStyle(fontSize: 12, color: cSub)),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Wrap(
        runSpacing: 4,
        children: [
          item(const Color(0xFF0E9F6E), 'Untung tinggi (≥${_Baris.batasTinggi.toStringAsFixed(0)}%)'),
          item(_hijau, 'Untung sedang (${_Baris.batasTipis.toStringAsFixed(0)}–${_Baris.batasTinggi.toStringAsFixed(0)}%)'),
          item(_oranye, 'Untung tipis (<${_Baris.batasTipis.toStringAsFixed(0)}%)'),
          item(_merah, 'Rugi'),
          item(_oranye, 'Perhatian'),
          item(const Color(0xFF7F1D1D), 'Error'),
          Text('Garis warna di kiri baris = status. Baris dibuat selang-seling terang / gelap.',
              style: TextStyle(fontSize: 12, color: cMute)),
        ],
      ),
    );
  }

  /// Mode penuh: tabel layar penuh ala Excel (geser kiri-kanan dan atas-bawah,
  /// header tetap di atas, semua kolom biaya opsional ikut tampil).
  Future<void> _bukaPenuh(List<_Baris> rows) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (ctx) => Scaffold(
          backgroundColor: cBg,
          appBar: AppBar(
            backgroundColor: cBg,
            elevation: 0,
            scrolledUnderElevation: 0,
            foregroundColor: cText,
            leading: IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            title: Text(
              'Hasil · ${_plat.nama} · ${rows.length} baris',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: cText),
            ),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _legendaTabel(),
                  Expanded(child: _tabel(rows, penuh: true)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------- rincian penghasilan
  /// Susunan rincian penghasilan satu baris, dipakai popup dan kolom Excel:
  /// harga jual, setiap biaya aktif, dana diterima, modal, biaya SKU, laba.
  List<_Ent> _susunPenghasilan(_Baris b) {
    final h = b.hasil;
    if (h == null || b.sell == null) return const [];
    final out = <_Ent>[_Ent('Harga jual', b.sell!, 0)];
    var jml = 0.0;
    for (final r in h.rincian) {
      jml += r.amount;
      final sub = [
        if (r.grup.isNotEmpty) r.grup,
        if (r.note != null && r.note!.isNotEmpty) r.note!,
      ].join(' · ');
      out.add(_Ent(r.label, r.amount, 1, sub: sub));
    }
    final selisih = h.potongan - jml;
    if (selisih.abs() >= 0.5) {
      out.add(_Ent('Penyesuaian & pembulatan', selisih, 1));
    }
    out.add(_Ent('Dana diterima (estimasi)', h.dana, 2));
    out.add(_Ent('Modal', b.modal ?? 0, 1));
    if ((b.extra ?? 0) > 0) out.add(_Ent('Biaya tambahan SKU', b.extra!, 1));
    out.add(_Ent('Laba bersih', h.laba, 3));
    return out;
  }

  /// Pengaturan yang aktif untuk brand ini (ditampilkan di popup rincian).
  List<(String, String)> _pengaturanAktif(_Baris b) {
    final m = _m;
    final s = _set[_brand]!;
    final out = <(String, String)>[];
    if (m.statusKode.isNotEmpty) {
      final k = s.status.isEmpty ? m.statusKode.first : s.status;
      out.add(('Status toko', _labelStatus(k)));
    }
    out.add((
      'Program aktif',
      s.program.isEmpty ? '-' : s.program.map((k) => _labelProg(m, k)).join(', '),
    ));
    if (m.punyaAff) {
      final a = _affDipakai(b);
      final sumber = _sumberAff(b);
      out.add((
        'Affiliasi',
        a == null ? '-' : '${_angkaStr(a)}% · ${sumber == 'Tidak ada' ? 'tanpa affiliasi' : 'dari $sumber'}',
      ));
    }
    if (m.punyaBiaya) {
      out.add((
        'Biaya tambahan',
        s.biaya.isEmpty ? '-' : s.biaya.map((x) => '${x.nama} (${_subBiaya(x)})').join('\n'),
      ));
    }
    if (b.berat != null) out.add(('Berat', '${_angkaStr(b.berat!)} g'));
    return out;
  }

  Future<void> _bukaRincian(_Baris b) {
    return _sheet<void>((ctx) {
      final h = b.hasil;
      final ent = _susunPenghasilan(b);
      Widget barisEnt(_Ent e) {
        final kuat = e.jenis >= 2;
        final Color wa = e.jenis == 3 ? (e.amount < 0 ? _merah : _hijau) : cText;
        final nilai = e.jenis == 1 ? '− ${cmpRp(e.amount)}' : cmpRp(e.amount);
        return _row(
          judul: e.label,
          sub: e.sub,
          warnaJudul: kuat ? cText : null,
          trailing: Text(
            nilai,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: kuat ? FontWeight.w800 : FontWeight.w600,
              color: wa,
            ),
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _grabber(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        b.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: cText),
                      ),
                      if (h != null)
                        Text(h.kategori, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: cMute)),
                    ],
                  ),
                ),
                _TombolTutup(onTap: () => Navigator.of(ctx).pop()),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (h != null && b.sell != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _ringkasUang(b, laba: false),
                    ),
                  if (h != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 22),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: (h.laba < 0 ? _merah : _hijau).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${b.statusLabel ?? ''} · laba bersih per pcs', style: TextStyle(fontSize: 12.5, color: cSub)),
                                Text(
                                  cmpRp(h.laba),
                                  style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w800,
                                    color: h.laba < 0 ? _merah : _hijau,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${h.margin.toStringAsFixed(1)}%',
                            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: h.laba < 0 ? _merah : _hijau),
                          ),
                        ],
                      ),
                    ),
                  if (b.error)
                    _grup(
                      [_row(ikon: Icons.error_rounded, warnaIkon: _merah, judul: 'Baris tidak bisa dihitung', sub: b.keteranganError)],
                    )
                  else if (h == null)
                    _grup(
                      [_row(ikon: Icons.hourglass_empty_rounded, warnaIkon: _abu, judul: 'Belum dihitung', sub: 'Tekan Hitung Sekarang untuk melihat rincian.')],
                    ),
                  if (_ongkirBaris(b) case final o?)
                    _grup(
                      [
                        _row(judul: 'Program', trailing: _nilaiKanan(o.program)),
                        _row(judul: 'Ukuran dipakai', trailing: _nilaiKanan(o.ukuran)),
                        _row(judul: 'Dasar ukuran', sub: _dasarUkuran(b, o.ukuran)),
                        _row(judul: 'Promo Iklan', trailing: _nilaiKanan(o.iklan ? 'Ya' : 'Tidak')),
                        if (o.tarif.isNotEmpty) _row(judul: 'Tarif dipakai', trailing: _nilaiKanan(o.tarif)),
                        _row(judul: 'Nominal setelah Promo Iklan', trailing: _nilaiKanan(cmpRp(o.nominal), tebal: true)),
                      ],
                      judul: 'Gratis Ongkir · Promo Iklan',
                    ),
                  if (ent.isNotEmpty)
                    _grup(
                      [for (final e in ent) barisEnt(e)],
                      judul: 'Rincian penghasilan per pcs',
                      footer: 'Semua biaya yang aktif di Pengaturan ikut dihitung, termasuk yang bernilai Rp0.',
                    ),
                  if (h != null && b.semuaPeringatan.isNotEmpty)
                    _grup(
                      [
                        for (final w in b.semuaPeringatan)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 1),
                                  child: Icon(Icons.warning_rounded, size: 20, color: _oranye),
                                ),
                                const SizedBox(width: 12),
                                Expanded(child: _rapiPesan(w)),
                              ],
                            ),
                          ),
                      ],
                      judul: 'Perhatian',
                    ),
                  _grup(
                    [
                      for (final p in _pengaturanAktif(b))
                        _row(
                          judul: p.$1,
                          trailing: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: Text(p.$2, textAlign: TextAlign.right, style: TextStyle(fontSize: 13.5, color: cMute)),
                          ),
                        ),
                    ],
                    judul: 'Pengaturan aktif',
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// Satu kolom di sheet Hasil (judul, keterangan kecil, lebar, cara mengisi sel).
/// [gaya]: 0 biasa, 1 status berwarna, 2 laba (merah / hijau), 3 teks bungkus.
class _KolXls {
  const _KolXls(
    this.judul,
    this.sub,
    this.lebar,
    this.isi, {
    this.angka = false,
    this.gaya = 0,
    this.nf = 'int',
  });
  final String judul;
  final String sub;
  final double lebar;
  final xl.CellValue? Function(_Baris) isi;
  final bool angka;
  final int gaya;
  final String nf;
}

/// Satu kelompok kolom di sheet Hasil (pita judul digabung di atasnya).
class _SeksiXls {
  const _SeksiXls(this.nama, this.band, this.head, this.kol);
  final String nama;
  final String band; // warna pita
  final String head; // warna judul kolom
  final List<_KolXls> kol;
}

/// Satu baris rincian penghasilan. [jenis]: 0 = harga jual, 1 = pengurang,
/// 2 = subtotal (dana diterima), 3 = laba bersih.
class _Ent {
  const _Ent(this.label, this.amount, this.jenis, {this.sub});
  final String label;
  final double amount;
  final int jenis;
  final String? sub;
}

/// Satu kolom tabel hasil (judul, lebar, cara mengisi sel).
typedef _Kolom = ({
  int seksi,
  String judul,
  double lebar,
  bool kanan,
  String Function(_Baris, Map<String, double>) teks,
  Color? Function(_Baris) warna,
  Color? Function(_Baris) latar,
  bool tebal,
});

/// Pembungkus geser horizontal dengan scrollbar yang selalu tampak (mode penuh).
class _ScrollH extends StatefulWidget {
  const _ScrollH({required this.child});
  final Widget child;
  @override
  State<_ScrollH> createState() => _ScrollHState();
}

class _ScrollHState extends State<_ScrollH> {
  final ScrollController _c = ScrollController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // Mouse / trackpad / pena ikut bisa menggeser dengan drag (bawaan Flutter
  // hanya sentuhan), dan scrollbar bawah selalu tampak sebagai penanda.
  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: _c,
    thumbVisibility: true,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      child: SingleChildScrollView(
        controller: _c,
        scrollDirection: Axis.horizontal,
        child: widget.child,
      ),
    ),
  );
}

/// Popup hasil hitung ala iOS: cincin progres + angka persen 0 → 100.
class _HitungPopup extends StatelessWidget {
  const _HitungPopup({required this.nilai, required this.total, required this.warna});
  final ValueNotifier<double> nilai;
  final int total;
  final Color warna;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: cSurface,
        elevation: 12,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 28),
          child: ValueListenableBuilder<double>(
            valueListenable: nilai,
            builder: (context, v, _) {
              final p = (v * 100).round().clamp(0, 100);
              final selesai = p >= 100;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 120,
                    height: 120,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 120,
                          height: 120,
                          child: CircularProgressIndicator(
                            value: v.clamp(0.0, 1.0),
                            strokeWidth: 8,
                            strokeCap: StrokeCap.round,
                            backgroundColor: cLine,
                            color: selesai ? const Color(0xFF34C759) : warna,
                          ),
                        ),
                        selesai
                            ? const Icon(Icons.check_rounded, size: 54, color: Color(0xFF34C759))
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '$p',
                                    style: TextStyle(
                                      fontSize: 38,
                                      fontWeight: FontWeight.w800,
                                      color: cText,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                  Text('%', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: cMute)),
                                ],
                              ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    selesai ? 'Selesai' : 'Menghitung…',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: cText),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${(v * total).round().clamp(0, total)} dari $total baris',
                    style: TextStyle(fontSize: 13, color: cMute),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
