// product_log.dart — Simpan hasil hitung kalkulator ke daftar produk, lihat di
// dalam aplikasi (gaya iOS), lalu export ke Excel (.xlsx) dengan header
// berwarna sesuai platform.
//
// Dipakai bersama oleh semua kalkulator marketplace (Shopee, Lazada, dst):
//   • ProductLogStore  → penyimpanan lokal PER PLATFORM (produk_<platform>.json)
//                        + status toggle milik platform itu sendiri
//   • ProductSaveCard  → kartu di kalkulator: toggle, kolom nama produk, tombol Simpan
//   • ProductLogPage   → halaman daftar produk tersimpan + tombol Export Excel
//
// Saat toggle MATI kalkulator bekerja seperti biasa dan tidak menyimpan apa pun.
// Semua biaya yang terisi / diaktifkan di kalkulator (biaya admin, program
// opsional, Gratis Ongkir, Promo Iklan, biaya tambahan platform & seller,
// pajak, affiliasi, biaya lain) ikut tercatat per produk dan tampil di Excel.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart'
    show
        CupertinoActionSheet,
        CupertinoActionSheetAction,
        CupertinoAlertDialog,
        CupertinoButton,
        CupertinoColors,
        CupertinoDialogAction,
        CupertinoIcons,
        CupertinoSearchTextField,
        CupertinoSlidingSegmentedControl,
        CupertinoSwitch,
        CupertinoTextField,
        showCupertinoDialog,
        showCupertinoModalPopup;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';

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

// ============================================================================
// FORMAT
// ============================================================================
String _rpf(num v) {
  final r = v.round();
  final s = r.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${r < 0 ? '-' : ''}Rp$b';
}

String _pf(double v) {
  var s = v.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return '${s.replaceAll('.', ',')}%';
}

String _two(int n) => n.toString().padLeft(2, '0');

String _tglTeks(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

// ============================================================================
// WARNA PLATFORM
// ============================================================================
/// Warna brand (RGB) per marketplace — dipakai untuk header Excel dan label.
int _rgbMarketplace(String mp) {
  final k = mp.toLowerCase();
  if (k.contains('shopee')) return 0xEE4D2D;
  if (k.contains('lazada')) return 0x0F146D;
  if (k.contains('tiktok')) return 0x111111;
  if (k.contains('blibli')) return 0x0095DA;
  if (k.contains('tokopedia')) return 0x03AC0E;
  if (k.contains('akulaku')) return 0xE60012;
  return 0x3B82F6;
}

Color _warnaMp(String mp) => Color(0xFF000000 | _rgbMarketplace(mp));

/// Campur warna dengan putih (t = 0..1, makin besar makin pucat) → "RRGGBB".
String _tintHex(int rgb, double t) {
  int ch(int v) => (v * (1 - t) + 255 * t).round().clamp(0, 255);
  final r = ch((rgb >> 16) & 0xFF);
  final g = ch((rgb >> 8) & 0xFF);
  final b = ch(rgb & 0xFF);
  String h(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
  return '${h(r)}${h(g)}${h(b)}';
}

String _hex(int rgb) =>
    (rgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

// ============================================================================
// MODEL
// ============================================================================

/// Satu baris biaya yang ikut terhitung pada produk (admin, ongkir, program,
/// pajak, voucher seller, biaya lain, dst).
class FeeItem {
  const FeeItem({
    required this.label,
    required this.group,
    required this.amount,
    this.tag,
    this.admin = false,
  });

  /// Nama biaya (juga dipakai sebagai judul kolom Excel).
  final String label;

  /// Kelompok, mis. "Biaya Platform Shopee", "Biaya Layanan", "Pajak".
  final String group;
  final double amount;

  /// Tarif singkat, mis. "10%".
  final String? tag;

  /// true = biaya admin kategori (punya kolom tetap sendiri di Excel).
  final bool admin;

  Map<String, dynamic> toJson() => {
    'l': label,
    'g': group,
    'a': amount,
    'tag': tag,
    'adm': admin,
  };

  factory FeeItem.fromJson(Map<String, dynamic> j) => FeeItem(
    label: '${j['l'] ?? ''}',
    group: '${j['g'] ?? ''}',
    amount: (j['a'] is num) ? (j['a'] as num).toDouble() : 0,
    tag: j['tag'] is String ? j['tag'] as String : null,
    admin: j['adm'] == true,
  );
}

/// Urutan kelompok biaya di Excel & rincian.
int _rankGroup(String g) {
  final k = g.toLowerCase();
  if (k.contains('platform')) return 0;
  if (k.contains('ongkir') || k.contains('pengiriman')) return 1;
  if (k.contains('layanan') ||
      k.contains('program') ||
      k.contains('fbb') ||
      k.contains('pembayaran')) {
    return 2;
  }
  if (k.contains('promosi')) return 3;
  if (k.contains('pajak')) return 4;
  if (k.contains('voucher') || k.contains('subsidi')) return 5;
  return 6;
}

class ProductEntry {
  ProductEntry({
    required this.id,
    required this.nama,
    required this.marketplace,
    required this.kategori,
    this.kodeKategori = '',
    required this.tipeToko,
    required this.modal,
    required this.adminPct,
    required this.adminRp,
    required this.biaya,
    required this.totalBiayaPlatform,
    required this.hargaJual,
    required this.hargaCoret,
    required this.diskonPct,
    required this.laba,
    required this.margin,
    required this.tanggal,
  });

  final String id;
  final String nama;
  final String marketplace; // mis. "Shopee"
  final String kategori; // mis. "100901-Perawatan & Kecantikan/Perawatan Wajah/Sunscreen Wajah"
  final String kodeKategori; // mis. "100901"
  final String tipeToko; // Non-Star | Star / Star+ | Mall
  final double modal;
  final double adminPct; // persen biaya admin kategori
  final double adminRp; // biaya admin (Rp) pada harga jual
  final List<FeeItem> biaya; // SEMUA biaya yang aktif / terisi
  final double totalBiayaPlatform;
  final double hargaJual;
  final double? hargaCoret;
  final double? diskonPct;
  final double laba; // laba bersih per pcs
  final double margin; // % dari harga jual
  final DateTime tanggal;

  /// Biaya selain admin kategori, terurut per kelompok.
  List<FeeItem> get biayaLainnya {
    final l = [
      for (final f in biaya)
        if (!f.admin) f,
    ];
    final idx = <FeeItem, int>{for (var i = 0; i < l.length; i++) l[i]: i};
    l.sort((a, b) {
      final c = _rankGroup(a.group).compareTo(_rankGroup(b.group));
      return c != 0 ? c : idx[a]!.compareTo(idx[b]!);
    });
    return l;
  }

  ProductEntry copyWith({String? nama}) => ProductEntry(
    id: id,
    nama: nama ?? this.nama,
    marketplace: marketplace,
    kategori: kategori,
    kodeKategori: kodeKategori,
    tipeToko: tipeToko,
    modal: modal,
    adminPct: adminPct,
    adminRp: adminRp,
    biaya: biaya,
    totalBiayaPlatform: totalBiayaPlatform,
    hargaJual: hargaJual,
    hargaCoret: hargaCoret,
    diskonPct: diskonPct,
    laba: laba,
    margin: margin,
    tanggal: tanggal,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'nama': nama,
    'mp': marketplace,
    'kat': kategori,
    'kode': kodeKategori,
    'toko': tipeToko,
    'modal': modal,
    'adminPct': adminPct,
    'adminRp': adminRp,
    'biaya': [for (final f in biaya) f.toJson()],
    'totalFee': totalBiayaPlatform,
    'jual': hargaJual,
    'coret': hargaCoret,
    'diskon': diskonPct,
    'laba': laba,
    'margin': margin,
    'tgl': tanggal.millisecondsSinceEpoch,
  };

  static double _d(dynamic v) => (v is num) ? v.toDouble() : 0.0;
  static double? _dn(dynamic v) => (v is num) ? v.toDouble() : null;

  factory ProductEntry.fromJson(Map<String, dynamic> j) {
    final fees = <FeeItem>[
      for (final e in (j['biaya'] as List?) ?? const [])
        if (e is Map) FeeItem.fromJson(Map<String, dynamic>.from(e)),
    ];
    // Data versi lama: "biaya lain" tersimpan sebagai angka tunggal.
    final lamaLain = _d(j['lain']);
    if (fees.isEmpty && lamaLain > 0) {
      fees.add(
        FeeItem(label: 'Biaya lain per pcs', group: 'Biaya Lain', amount: lamaLain),
      );
    }
    return ProductEntry(
      id: '${j['id'] ?? DateTime.now().microsecondsSinceEpoch}',
      nama: '${j['nama'] ?? ''}',
      marketplace: '${j['mp'] ?? ''}',
      kategori: '${j['kat'] ?? ''}',
      kodeKategori: '${j['kode'] ?? ''}',
      tipeToko: '${j['toko'] ?? ''}',
      modal: _d(j['modal']),
      adminPct: _d(j['adminPct']),
      adminRp: _d(j['adminRp']),
      biaya: fees,
      totalBiayaPlatform: _d(j['totalFee']),
      hargaJual: _d(j['jual']),
      hargaCoret: _dn(j['coret']),
      diskonPct: _dn(j['diskon']),
      laba: _d(j['laba']),
      margin: _d(j['margin']),
      tanggal: DateTime.fromMillisecondsSinceEpoch(
        (j['tgl'] is num) ? (j['tgl'] as num).toInt() : 0,
      ),
    );
  }
}

// ============================================================================
// PENYIMPANAN
// ============================================================================
/// Nama platform → potongan aman untuk nama file, mis. "TikTok Shop" → "tiktok_shop".
String _slugMp(String mp) {
  final s = mp
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return s.isEmpty ? 'lainnya' : s;
}

/// Satu penyimpanan untuk SATU platform. Tiap platform punya file sendiri
/// (produk_shopee.json, produk_lazada.json, ...), toggle sendiri, dan daftar
/// sendiri — tidak bercampur. Ambil lewat [ProductLogStore.of].
class ProductLogStore extends ChangeNotifier {
  ProductLogStore._(this.marketplace);

  static final Map<String, ProductLogStore> _semua = {};

  /// Penyimpanan milik [marketplace] (mis. 'Shopee', 'Lazada', 'TikTok Shop').
  static ProductLogStore of(String marketplace) =>
      _semua.putIfAbsent(_slugMp(marketplace), () => ProductLogStore._(marketplace));

  /// Kompatibilitas kode lama yang masih memakai `.instance` (= Shopee).
  static ProductLogStore get instance => of('Shopee');

  final String marketplace;

  /// Toggle "Simpan produk" untuk platform ini saja.
  bool aktif = false;
  List<ProductEntry> items = []; // terbaru di depan
  bool loaded = false;
  Future<void>? _init;

  Future<void> ensureLoaded() => _init ??= _load();

  Future<Directory> _dir() async {
    final d = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    await d.create(recursive: true);
    return d;
  }

  Future<File> _file() async =>
      File(pth.join((await _dir()).path, 'produk_${_slugMp(marketplace)}.json'));

  Future<void> _load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final m = jsonDecode(await f.readAsString());
        if (m is Map) {
          aktif = m['aktif'] == true;
          items = [
            for (final e in (m['items'] as List?) ?? const [])
              if (e is Map) ProductEntry.fromJson(Map<String, dynamic>.from(e)),
          ];
        }
      } else {
        await _migrasiLama(f);
      }
    } catch (_) {}
    loaded = true;
    notifyListeners();
  }

  /// Data versi lama ada di SATU file bersama (produk_tersimpan.json). Ambil
  /// hanya produk milik platform ini, lalu simpan ke file platform ini.
  /// File lama tidak dihapus; tiap platform mengambil bagiannya sendiri.
  Future<void> _migrasiLama(File tujuan) async {
    final lama = File(pth.join((await _dir()).path, 'produk_tersimpan.json'));
    if (!await lama.exists()) return;
    final m = jsonDecode(await lama.readAsString());
    if (m is! Map) return;
    final k = _slugMp(marketplace);
    final diambil = [
      for (final e in (m['items'] as List?) ?? const [])
        if (e is Map)
          if (_slugMp('${e['mp'] ?? ''}') == k)
            ProductEntry.fromJson(Map<String, dynamic>.from(e)),
    ];
    if (diambil.isEmpty) return;
    aktif = m['aktif'] == true;
    items = diambil;
    await _tulis();
  }

  Future<void> _tulis() async {
    try {
      final f = await _file();
      await f.writeAsString(
        jsonEncode({
          'aktif': aktif,
          'items': [for (final e in items) e.toJson()],
        }),
      );
    } catch (_) {}
  }

  Future<void> setAktif(bool v) async {
    aktif = v;
    notifyListeners();
    await _tulis();
  }

  static String _kunci(String nama) => nama.trim().toLowerCase();

  /// Simpan produk. Bila nama produk sudah ada di platform ini, datanya
  /// DIPERBARUI (bukan dobel). Mengembalikan true bila memperbarui yang lama.
  Future<bool> simpan(ProductEntry e) async {
    final k = _kunci(e.nama);
    final i = items.indexWhere((x) => _kunci(x.nama) == k);
    final updated = i >= 0;
    if (updated) items.removeAt(i);
    items.insert(0, e);
    notifyListeners();
    await _tulis();
    return updated;
  }

  Future<void> hapus(String id) async {
    items.removeWhere((e) => e.id == id);
    notifyListeners();
    await _tulis();
  }

  Future<void> ubahNama(String id, String nama) async {
    final i = items.indexWhere((e) => e.id == id);
    if (i < 0) return;
    items[i] = items[i].copyWith(nama: nama.trim());
    notifyListeners();
    await _tulis();
  }

  Future<void> hapusSemua() async {
    items = [];
    notifyListeners();
    await _tulis();
  }
}

// ============================================================================
// EXPORT EXCEL (.xlsx) — ditulis langsung, tanpa paket tambahan
// ============================================================================
final List<int> _crcTable = () {
  final t = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    t[n] = c;
  }
  return t;
}();

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// ZIP sederhana (tanpa kompresi) — cukup untuk file .xlsx.
Uint8List _zip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var count = 0;
  const dosTime = 0;
  const dosDate = 0x5C21; // 2026-01-01

  void u16(BytesBuilder b, int v) =>
      b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(BytesBuilder b, int v) => b.add([
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    (v >> 24) & 0xFF,
  ]);

  files.forEach((name, data) {
    final nameBytes = utf8.encode(name);
    final crc = _crc32(data);
    final offset = out.length;

    u32(out, 0x04034b50);
    u16(out, 20);
    u16(out, 0x0800);
    u16(out, 0);
    u16(out, dosTime);
    u16(out, dosDate);
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, nameBytes.length);
    u16(out, 0);
    out.add(nameBytes);
    out.add(data);

    u32(central, 0x02014b50);
    u16(central, 20);
    u16(central, 20);
    u16(central, 0x0800);
    u16(central, 0);
    u16(central, dosTime);
    u16(central, dosDate);
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, nameBytes.length);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u16(central, 0);
    u32(central, 0);
    u32(central, offset);
    central.add(nameBytes);
    count++;
  });

  final cdOffset = out.length;
  final cd = central.toBytes();
  out.add(cd);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, count);
  u16(out, count);
  u32(out, cd.length);
  u32(out, cdOffset);
  u16(out, 0);
  return out.toBytes();
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');


String _colName(int i) {
  var n = i;
  final b = StringBuffer();
  do {
    b.write(String.fromCharCode(65 + n % 26));
    n = n ~/ 26 - 1;
  } while (n >= 0);
  return b.toString().split('').reversed.join();
}

/// Satu kolom di sheet Excel.
class _XCol {
  const _XCol(this.head, this.band, this.width, this.kind, this.get);
  final String head;

  /// 0 = PRODUK, 1 = HARGA, 2 = BIAYA, 3 = HASIL (menentukan warna header).
  final int band;
  final double width;

  /// 0 = teks, 1 = rupiah (#,##0), 2 = desimal (0.00).
  final int kind;
  final Object? Function(ProductEntry e, int no) get;
}

const List<String> _bandNama = [
  'PRODUK',
  'HARGA',
  'BIAYA PLATFORM & LAINNYA',
  'HASIL',
];

/// Sheet untuk satu marketplace. [brand] = nomor warna brand di styles.xml.
String _sheetXml(List<ProductEntry> items, int brand) {
  // Kolom biaya dinamis: semua biaya selain admin kategori yang pernah aktif
  // / terisi pada produk di sheet ini (urut per kelompok, lalu urutan muncul).
  final fees = <String, int>{}; // label → peringkat kelompok
  for (final e in items) {
    for (final f in e.biayaLainnya) {
      fees.putIfAbsent(f.label, () => _rankGroup(f.group));
    }
  }
  final feeLabels = fees.keys.toList();
  final order = <String, int>{
    for (var i = 0; i < feeLabels.length; i++) feeLabels[i]: i,
  };
  feeLabels.sort((a, b) {
    final c = fees[a]!.compareTo(fees[b]!);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });

  double? feeOf(ProductEntry e, String label) {
    double? sum;
    for (final f in e.biaya) {
      if (!f.admin && f.label == label) sum = (sum ?? 0) + f.amount;
    }
    return sum;
  }

  final cols = <_XCol>[
    _XCol('No', 0, 6, 1, (e, no) => no.toDouble()),
    _XCol('Tanggal Simpan', 0, 17, 0, (e, no) => _tglTeks(e.tanggal)),
    _XCol('Nama Produk', 0, 38, 0, (e, no) => e.nama),
    _XCol('Kategori', 0, 62, 0, (e, no) => e.kategori),
    _XCol(
      'Kode Kategori',
      0,
      14,
      0,
      (e, no) => e.kodeKategori.isEmpty ? null : e.kodeKategori,
    ),
    _XCol('Tipe Toko', 0, 14, 0, (e, no) => e.tipeToko),
    _XCol('Modal (Rp)', 1, 14, 1, (e, no) => e.modal),
    _XCol('Harga Jual (Rp)', 1, 16, 1, (e, no) => e.hargaJual),
    _XCol('Harga Coret (Rp)', 1, 16, 1, (e, no) => e.hargaCoret),
    _XCol('Diskon Tampil (%)', 1, 14, 2, (e, no) => e.diskonPct),
    _XCol('Biaya Admin (%)', 2, 13, 2, (e, no) => e.adminPct),
    _XCol('Biaya Admin (Rp)', 2, 15, 1, (e, no) => e.adminRp),
    for (final l in feeLabels)
      _XCol('$l (Rp)', 2, 17, 1, (e, no) => feeOf(e, l)),
    _XCol('Total Biaya Platform (Rp)', 2, 20, 1, (e, no) => e.totalBiayaPlatform),
    _XCol('Laba per pcs (Rp)', 3, 16, 1, (e, no) => e.laba),
    _XCol('Margin (%)', 3, 11, 2, (e, no) => e.margin),
  ];

  // Gaya sel: 0 default, 1 teks, 2 rupiah, 3 desimal, 4 header hijau (HASIL),
  // 5+2*brand = header warna brand, 6+2*brand = header warna brand pucat.
  int headStyle(int band) =>
      band == 3 ? 4 : (band == 2 ? 6 + 2 * brand : 5 + 2 * brand);
  int dataStyle(int kind) => kind == 1 ? 2 : (kind == 2 ? 3 : 1);

  final rows = StringBuffer();
  final merges = <String>[];

  // Baris 1: pita kelompok (PRODUK / HARGA / BIAYA / HASIL)
  rows.write('<row r="1" ht="22" customHeight="1">');
  var start = 0;
  while (start < cols.length) {
    var end = start;
    while (end + 1 < cols.length && cols[end + 1].band == cols[start].band) {
      end++;
    }
    final st = headStyle(cols[start].band);
    for (var c = start; c <= end; c++) {
      if (c == start) {
        rows.write(
          '<c r="${_colName(c)}1" s="$st" t="inlineStr"><is><t>${_esc(_bandNama[cols[start].band])}</t></is></c>',
        );
      } else {
        rows.write('<c r="${_colName(c)}1" s="$st"/>');
      }
    }
    if (end > start) merges.add('${_colName(start)}1:${_colName(end)}1');
    start = end + 1;
  }
  rows.write('</row>');

  // Baris 2: judul kolom
  rows.write('<row r="2" ht="36" customHeight="1">');
  for (var c = 0; c < cols.length; c++) {
    rows.write(
      '<c r="${_colName(c)}2" s="${headStyle(cols[c].band)}" t="inlineStr"><is><t>${_esc(cols[c].head)}</t></is></c>',
    );
  }
  rows.write('</row>');

  // Data: urut dari yang paling lama ke terbaru.
  final data = items.reversed.toList();
  for (var i = 0; i < data.length; i++) {
    final e = data[i];
    final r = i + 3;
    rows.write('<row r="$r">');
    for (var c = 0; c < cols.length; c++) {
      final col = cols[c];
      final ref = '${_colName(c)}$r';
      final s = dataStyle(col.kind);
      final v = col.get(e, i + 1);
      if (v == null) {
        rows.write('<c r="$ref" s="$s"/>');
      } else if (v is String) {
        rows.write('<c r="$ref" s="$s" t="inlineStr"><is><t>${_esc(v)}</t></is></c>');
      } else {
        var d = (v as num).toDouble();
        if (!d.isFinite) d = 0;
        d = col.kind == 2
            ? double.parse(d.toStringAsFixed(2))
            : d.roundToDouble();
        rows.write('<c r="$ref" s="$s"><v>$d</v></c>');
      }
    }
    rows.write('</row>');
  }

  final colsXml = StringBuffer('<cols>');
  for (var c = 0; c < cols.length; c++) {
    colsXml.write(
      '<col min="${c + 1}" max="${c + 1}" width="${cols[c].width}" customWidth="1"/>',
    );
  }
  colsXml.write('</cols>');

  final mergeXml = merges.isEmpty
      ? ''
      : '<mergeCells count="${merges.length}">'
            '${merges.map((m) => '<mergeCell ref="$m"/>').join()}</mergeCells>';

  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0" showGridLines="0">'
      '<pane xSplit="3" ySplit="2" topLeftCell="D3" activePane="bottomRight" state="frozen"/>'
      '<selection pane="topRight" activeCell="D1" sqref="D1"/>'
      '<selection pane="bottomLeft" activeCell="A3" sqref="A3"/>'
      '<selection pane="bottomRight" activeCell="D3" sqref="D3"/>'
      '</sheetView></sheetViews>'
      '$colsXml<sheetData>$rows</sheetData>$mergeXml</worksheet>';
}

String _stylesXml(List<int> brands) {
  final fills = StringBuffer(
    '<fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill>'
    '<fill><patternFill patternType="solid"><fgColor rgb="FF1D8F4E"/><bgColor indexed="64"/></patternFill></fill>',
  );
  for (final b in brands) {
    fills.write(
      '<fill><patternFill patternType="solid"><fgColor rgb="FF${_hex(b)}"/><bgColor indexed="64"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FF${_tintHex(b, 0.86)}"/><bgColor indexed="64"/></patternFill></fill>',
    );
  }
  const center =
      '<alignment horizontal="center" vertical="center" wrapText="1"/>';
  final xfs = StringBuffer(
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    // 1 teks, 2 rupiah, 3 desimal
    '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>'
    '<xf numFmtId="3" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>'
    '<xf numFmtId="2" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>'
    // 4 header hijau
    '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">$center</xf>',
  );
  for (var i = 0; i < brands.length; i++) {
    final strong = 3 + 2 * i;
    final tint = 4 + 2 * i;
    xfs.write(
      '<xf numFmtId="0" fontId="1" fillId="$strong" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">$center</xf>'
      '<xf numFmtId="0" fontId="2" fillId="$tint" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1">$center</xf>',
    );
  }
  final nFills = 3 + 2 * brands.length;
  final nXfs = 5 + 2 * brands.length;
  return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="3">'
      '<font><sz val="11"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
      '<font><b/><sz val="11"/><color rgb="FF3A3A3C"/><name val="Calibri"/></font>'
      '</fonts>'
      '<fills count="$nFills">$fills</fills>'
      '<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>'
      '<border>'
      '<left style="thin"><color rgb="FFD9D9DE"/></left>'
      '<right style="thin"><color rgb="FFD9D9DE"/></right>'
      '<top style="thin"><color rgb="FFD9D9DE"/></top>'
      '<bottom style="thin"><color rgb="FFD9D9DE"/></bottom>'
      '<diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="$nXfs">$xfs</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
      '</styleSheet>';
}

String _namaSheet(String s, Set<String> dipakai) {
  var n = s.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
  if (n.isEmpty) n = 'Produk';
  if (n.length > 28) n = n.substring(0, 28);
  var out = n;
  var i = 2;
  while (dipakai.contains(out.toLowerCase())) {
    out = '$n $i';
    i++;
  }
  dipakai.add(out.toLowerCase());
  return out;
}

/// Satu sheet per marketplace, header berwarna sesuai platform.
Uint8List _buildXlsx(List<ProductEntry> items) {
  // Kelompokkan per marketplace (urutan muncul dari yang terlama).
  final groups = <String, List<ProductEntry>>{};
  for (final e in items.reversed) {
    groups.putIfAbsent(e.marketplace, () => []).add(e);
  }
  if (groups.isEmpty) groups['Produk'] = [];

  final names = groups.keys.toList();
  final brands = [for (final n in names) _rgbMarketplace(n)];
  final used = <String>{};
  final sheetNames = [for (final n in names) _namaSheet(n, used)];

  final files = <String, List<int>>{};
  final sheetRels = StringBuffer();
  final sheetList = StringBuffer();
  final overrides = StringBuffer();
  for (var i = 0; i < names.length; i++) {
    // _sheetXml membalik urutan lagi, jadi beri urutan "terbaru di depan".
    final data = groups[names[i]]!.reversed.toList();
    files['xl/worksheets/sheet${i + 1}.xml'] = utf8.encode(_sheetXml(data, i));
    sheetRels.write(
      '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>',
    );
    sheetList.write(
      '<sheet name="${_esc(sheetNames[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>',
    );
    overrides.write(
      '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>',
    );
  }
  final stylesId = names.length + 1;

  final contentTypes =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '$overrides'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';

  const rootRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';

  final workbook =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets>$sheetList</sheets></workbook>';

  final wbRels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '$sheetRels'
      '<Relationship Id="rId$stylesId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';

  return _zip({
    '[Content_Types].xml': utf8.encode(contentTypes),
    '_rels/.rels': utf8.encode(rootRels),
    'xl/workbook.xml': utf8.encode(workbook),
    'xl/_rels/workbook.xml.rels': utf8.encode(wbRels),
    'xl/styles.xml': utf8.encode(_stylesXml(brands)),
    ...files,
  });
}

Future<Directory> _folderExport() async {
  try {
    if (Platform.isAndroid) {
      final d = await getExternalStorageDirectory();
      if (d != null) return d;
    } else {
      final d = await getDownloadsDirectory();
      if (d != null) return d;
    }
  } catch (_) {}
  return getApplicationDocumentsDirectory();
}

/// Tulis semua produk ke file .xlsx; mengembalikan path file.
Future<String> exportProdukXlsx(
  List<ProductEntry> items, {
  String marketplace = '',
}) async {
  final dir = await _folderExport();
  await dir.create(recursive: true);
  final n = DateTime.now();
  final nama =
      'produk_${marketplace.isEmpty ? 'omnicalc' : _slugMp(marketplace)}_${n.year}${_two(n.month)}${_two(n.day)}_${_two(n.hour)}${_two(n.minute)}.xlsx';
  final f = File(pth.join(dir.path, nama));
  await f.writeAsBytes(_buildXlsx(items), flush: true);
  return f.path;
}

// ============================================================================
// KARTU DI KALKULATOR: toggle + nama produk + tombol simpan (gaya iOS)
// ============================================================================
class ProductSaveCard extends StatefulWidget {
  const ProductSaveCard({
    super.key,
    required this.marketplace,
    required this.nama,
    required this.warna,
    required this.onSimpan,
  });

  /// Platform pemilik kartu ini (mis. 'Lazada'). Menentukan penyimpanan,
  /// toggle, dan daftar yang dipakai.
  final String marketplace;

  /// Kolom nama produk (dimiliki layar kalkulator).
  final TextEditingController nama;

  /// Warna brand marketplace untuk tombol.
  final Color warna;

  /// Dipanggil saat tombol Simpan ditekan (layar kalkulator yang memvalidasi
  /// dan mengisi datanya).
  final Future<void> Function() onSimpan;

  @override
  State<ProductSaveCard> createState() => _ProductSaveCardState();
}

class _ProductSaveCardState extends State<ProductSaveCard> {
  late final _store = ProductLogStore.of(widget.marketplace);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStore);
    _store.ensureLoaded();
  }

  @override
  void dispose() {
    _store.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  Future<void> _simpan() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onSimpan();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _dialog(String title, String msg) {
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

  /// Penjelasan fitur (muncul saat judul kartu disentuh).
  void _tentang() {
    final mp = widget.marketplace;
    _dialog(
      'Simpan hasil hitung',
      'Fitur ini mencatat hasil perhitungan produk (modal, harga jual, semua '
      'biaya $mp, laba, dan margin) ke daftar produk $mp.\n\n'
      'Nyalakan tombol, isi nama produk, lalu tekan "Simpan produk". Produk '
      'dengan nama sama diperbarui, bukan dobel. Lihat semuanya lewat tombol '
      '"Daftar" dan export ke Excel khusus $mp.\n\n'
      'Saat tombol mati, kalkulator bekerja seperti biasa dan tidak menyimpan '
      'apa pun.',
    );
  }

  void _lihat() {
    if (_store.items.isEmpty) {
      _dialog(
        'Daftar masih kosong',
        'Belum ada produk tersimpan di ${widget.marketplace}. Isi nama produk '
        'lalu tekan "Simpan produk" dulu.',
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProductLogPage(marketplace: widget.marketplace),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = _store.aktif;
    final n = _store.items.length;
    final w = _teksBrand(widget.warna);

    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Container(
        decoration: BoxDecoration(
          color: cSurface2,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _tentang,
                      child: Row(
                        children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: widget.warna,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      CupertinoIcons.tray_arrow_down_fill,
                      size: 17,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Simpan hasil hitung',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                            color: cText,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          on
                              ? 'Aktif · catat ke daftar ${widget.marketplace}'
                              : 'Mati · hitung biasa, tidak disimpan',
                          style: TextStyle(fontSize: 12, color: cSub),
                        ),
                      ],
                    ),
                  ),
                          Padding(
                            padding: const EdgeInsets.only(left: 6, right: 6),
                            child: Icon(
                              CupertinoIcons.info_circle,
                              size: 17,
                              color: cMute,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  CupertinoSwitch(
                    value: on,
                    onChanged: (v) => _store.setAktif(v),
                  ),
                ],
              ),
            ),
            if (on) ...[
              Divider(height: 0.5, thickness: 0.5, indent: 52, color: cLine),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 5),
                      child: Text(
                        'NAMA PRODUK',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                          color: cSub,
                        ),
                      ),
                    ),
                    CupertinoTextField(
                      controller: widget.nama,
                      placeholder: 'mis. Mug Keramik Motif Kucing',
                      placeholderStyle: TextStyle(fontSize: 14, color: cMute),
                      style: TextStyle(fontSize: 14.5, color: cText),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _simpan(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: cSurface,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: CupertinoButton(
                            color: widget.warna,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            borderRadius: BorderRadius.circular(12),
                            onPressed: _busy ? null : _simpan,
                            child: const Text(
                              'Simpan produk',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        CupertinoButton(
                          color: w.withValues(alpha: 0.13),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          onPressed: _lihat,
                          child: Text(
                            'Daftar ($n)',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: w,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ] else if (n > 0) ...[
              Divider(height: 0.5, thickness: 0.5, indent: 52, color: cLine),
              InkWell(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                onTap: _lihat,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(52, 10, 12, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Lihat $n produk tersimpan',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: w,
                          ),
                        ),
                      ),
                      Icon(CupertinoIcons.chevron_right, size: 14, color: cMute),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Warna brand yang tetap terbaca di tema gelap.
Color _teksBrand(Color c) => (isDark && c.computeLuminance() < 0.12)
    ? Color.lerp(c, Colors.white, 0.6)!
    : c;

// ============================================================================
// HALAMAN DAFTAR PRODUK TERSIMPAN (gaya iOS)
// ============================================================================
class ProductLogPage extends StatefulWidget {
  const ProductLogPage({super.key, this.marketplace = 'Shopee'});

  /// Daftar milik platform ini saja.
  final String marketplace;

  @override
  State<ProductLogPage> createState() => _ProductLogPageState();
}

class _ProductLogPageState extends State<ProductLogPage> {
  late final _store = ProductLogStore.of(widget.marketplace);
  final _q = TextEditingController();
  final Set<String> _open = {}; // id produk yang rincian biayanya dibuka
  String _mp = ''; // filter marketplace ('' = semua)
  int _sort = 0; // 0 terbaru, 1 nama, 2 laba tertinggi, 3 margin tertinggi
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStore);
    _store.ensureLoaded();
  }

  @override
  void dispose() {
    _store.removeListener(_onStore);
    _q.dispose();
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  List<String> get _marketplaces {
    final out = <String>[];
    for (final e in _store.items) {
      if (!out.contains(e.marketplace)) out.add(e.marketplace);
    }
    return out;
  }

  List<ProductEntry> _filtered(String mp) {
    final k = _q.text.trim().toLowerCase();
    final out = [
      for (final e in _store.items)
        if ((mp.isEmpty || e.marketplace == mp) &&
            (k.isEmpty ||
                e.nama.toLowerCase().contains(k) ||
                e.kategori.toLowerCase().contains(k)))
          e,
    ];
    switch (_sort) {
      case 1:
        out.sort((a, b) => a.nama.toLowerCase().compareTo(b.nama.toLowerCase()));
      case 2:
        out.sort((a, b) => b.laba.compareTo(a.laba));
      case 3:
        out.sort((a, b) => b.margin.compareTo(a.margin));
    }
    return out;
  }

  // ---------- aksi ----------
  Future<void> _export() async {
    if (_store.items.isEmpty || _exporting) return;
    setState(() => _exporting = true);
    String? path;
    Object? err;
    try {
      path = await exportProdukXlsx(
        _store.items,
        marketplace: widget.marketplace,
      );
    } catch (e) {
      err = e;
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    if (path == null) {
      _info('Export gagal', 'File Excel tidak bisa dibuat.\n$err');
      return;
    }
    final p = path;
    showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Export Excel berhasil'),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(
            '${_store.items.length} produk disimpan di:\n$p',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: p));
              Navigator.pop(ctx);
            },
            child: const Text('Salin lokasi'),
          ),
          if (Platform.isWindows)
            CupertinoDialogAction(
              onPressed: () {
                Process.run('explorer.exe', ['/select,$p']);
                Navigator.pop(ctx);
              },
              child: const Text('Buka folder'),
            ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _info(String title, String msg) {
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

  Future<bool> _konfirmasi(String title, String msg, String aksi) async {
    final ok = await showCupertinoDialog<bool>(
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
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(aksi),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _ubahNama(ProductEntry e) async {
    final c = TextEditingController(text: e.nama);
    final hasil = await showCupertinoDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Ubah nama produk'),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: CupertinoTextField(
            controller: c,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (hasil != null && hasil.trim().isNotEmpty) {
      await _store.ubahNama(e.id, hasil);
    }
  }

  void _menu(ProductEntry e) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(e.nama),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _ubahNama(e);
            },
            child: const Text('Ubah nama'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(ctx);
              if (await _konfirmasi(
                'Hapus produk?',
                '"${e.nama}" akan dihapus dari daftar.',
                'Hapus',
              )) {
                await _store.hapus(e.id);
              }
            },
            child: const Text('Hapus'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Batal'),
        ),
      ),
    );
  }

  Future<void> _hapusSemua() async {
    final n = _store.items.length;
    if (await _konfirmasi(
      'Kosongkan daftar?',
      'Semua $n produk tersimpan akan dihapus. Pastikan sudah di-export bila perlu.',
      'Hapus semua',
    )) {
      await _store.hapusSemua();
    }
  }

  // ---------- potongan UI ----------
  Widget _tile(String label, String value, {Color? color, bool tint = false}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tint && color != null
              ? color.withValues(alpha: 0.12)
              : cSurface2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: cSub),
            ),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: color ?? cText,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _ringkas(List<ProductEntry> list, Color good) {
    if (list.isEmpty) return const SizedBox.shrink();
    final avg = list.fold<double>(0, (a, e) => a + e.margin) / list.length;
    final best = list.reduce((a, b) => a.laba >= b.laba ? a : b);
    Widget kotak(String l, String v, {Color? c}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: cSurface,
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 2)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: cSub),
            ),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                v,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: c ?? cText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          kotak('Produk', '${list.length}'),
          const SizedBox(width: 10),
          kotak('Rata-rata margin', _pf(avg), c: avg >= 0 ? good : null),
          const SizedBox(width: 10),
          kotak('Laba / pcs tertinggi', _rpf(best.laba), c: good),
        ],
      ),
    );
  }

  Widget _segUrut() => CupertinoSlidingSegmentedControl<int>(
    groupValue: _sort,
    children: const {
      0: Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Terbaru')),
      1: Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Nama')),
      2: Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Laba')),
      3: Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Text('Margin')),
    },
    onValueChanged: (v) => setState(() => _sort = v ?? 0),
  );

  Widget _geser(ProductEntry e) => Dismissible(
    key: ValueKey(e.id),
    direction: DismissDirection.endToStart,
    confirmDismiss: (_) => _konfirmasi(
      'Hapus produk?',
      '"${e.nama}" akan dihapus dari daftar.',
      'Hapus',
    ),
    onDismissed: (_) => _store.hapus(e.id),
    background: Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 24),
      color: CupertinoColors.systemRed,
      child: const Icon(CupertinoIcons.trash_fill, color: Colors.white),
    ),
    child: _kartu(e),
  );

  List<FeeItem> _urut(List<FeeItem> l) {
    final idx = <FeeItem, int>{for (var i = 0; i < l.length; i++) l[i]: i};
    final out = [...l];
    out.sort((a, b) {
      final c = _rankGroup(a.group).compareTo(_rankGroup(b.group));
      return c != 0 ? c : idx[a]!.compareTo(idx[b]!);
    });
    return out;
  }

  Widget _rincian(ProductEntry e, Color bad) {
    final fees = _urut(e.biaya);
    final kids = <Widget>[];
    String? last;
    for (final f in fees) {
      if (f.group != last) {
        last = f.group;
        kids.add(
          Padding(
            padding: EdgeInsets.only(top: kids.isEmpty ? 0 : 12, bottom: 4),
            child: Text(
              f.group.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: cMute,
              ),
            ),
          ),
        );
      }
      final potong = _rankGroup(f.group) == 5; // voucher / subsidi seller
      kids.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  f.tag == null || f.tag!.isEmpty
                      ? f.label
                      : '${f.label}  ${f.tag}',
                  style: TextStyle(fontSize: 13, color: cText),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                potong ? '-${_rpf(f.amount)}' : _rpf(f.amount),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: potong ? bad : cText,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: cSurface2,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: kids),
    );
  }

  Widget _kartu(ProductEntry e) {
    final good = isDark ? Colors.green.shade300 : Colors.green.shade700;
    final bad = isDark ? Colors.red.shade300 : Colors.red.shade600;
    final brand = _warnaMp(e.marketplace);
    final brandTxt = _teksBrand(brand);
    final open = _open.contains(e.id);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      decoration: BoxDecoration(
        color: cSurface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: brandTxt.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '${e.marketplace} · ${e.tipeToko}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: brandTxt,
                  ),
                ),
              ),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _menu(e),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: Icon(CupertinoIcons.ellipsis_circle, size: 22, color: cSub),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              e.nama,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: cText,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              e.kategori,
              style: TextStyle(fontSize: 12.5, color: cSub),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  _rpf(e.hargaJual),
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: cText,
                  ),
                ),
                if (e.hargaCoret != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      _rpf(e.hargaCoret!),
                      style: TextStyle(
                        fontSize: 13.5,
                        color: cMute,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  ),
                if (e.diskonPct != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: bad.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '-${e.diskonPct!.round()}%',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: bad,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _tile('Modal', _rpf(e.modal))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _tile(
                        'Biaya admin ${_pf(e.adminPct)}',
                        _rpf(e.adminRp),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _tile(
                        'Total biaya platform',
                        _rpf(e.totalBiayaPlatform),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _tile(
                        'Laba / pcs · ${_pf(e.margin)}',
                        _rpf(e.laba),
                        color: e.laba >= 0 ? good : bad,
                        tint: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (e.biaya.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() {
                  if (!_open.remove(e.id)) _open.add(e.id);
                }),
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Rincian biaya · ${e.biaya.length} item',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                      ),
                      AnimatedRotation(
                        turns: open ? 0.25 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          CupertinoIcons.chevron_right,
                          size: 15,
                          color: cMute,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: open
                  ? Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _rincian(e, bad),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            'Disimpan ${_tglTeks(e.tanggal)}',
            style: TextStyle(fontSize: 11.5, color: cMute),
          ),
        ],
      ),
    );
  }

  Widget _kosong() => Padding(
    padding: const EdgeInsets.fromLTRB(32, 40, 32, 0),
    child: Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: cSurface2,
            borderRadius: BorderRadius.circular(32),
          ),
          child: Icon(CupertinoIcons.tray, size: 30, color: cMute),
        ),
        const SizedBox(height: 14),
        Text(
          'Belum ada produk tersimpan',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: cText,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Aktifkan "Simpan hasil hitung" di kalkulator, isi nama produk, lalu tekan Simpan produk.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.35, color: cSub),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    final total = _store.items.length;
    final mps = _marketplaces;
    final mp = mps.contains(_mp) ? _mp : '';
    final list = _filtered(mp);
    final good = isDark ? Colors.green.shade300 : Colors.green.shade700;
    const hijau = Color(0xFF1D8F4E);

    final cari = CupertinoSearchTextField(
      controller: _q,
      placeholder: 'Cari nama produk atau kategori',
      style: TextStyle(color: cText),
      backgroundColor: cSurface,
      onChanged: (_) => setState(() {}),
    );

    return Scaffold(
      backgroundColor: cBg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
                  child: Row(
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        onPressed: () => Navigator.maybePop(context),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(CupertinoIcons.chevron_back, size: 22, color: accent),
                            Text('Kembali', style: TextStyle(fontSize: 17, color: accent)),
                          ],
                        ),
                      ),
                      const Spacer(),
                      CupertinoButton(
                        color: hijau,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        borderRadius: BorderRadius.circular(99),
                        onPressed: (total == 0 || _exporting) ? null : _export,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _exporting
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    CupertinoIcons.arrow_down_doc_fill,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                            const SizedBox(width: 6),
                            const Text(
                              'Export Excel',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.marketplace.toUpperCase(),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: _teksBrand(_warnaMp(widget.marketplace)),
                        ),
                      ),
                      Text(
                        'Produk Tersimpan',
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.8,
                          color: cText,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_store.loaded)
                  const Expanded(child: Center(child: CircularProgressIndicator()))
                else if (total == 0)
                  _kosong()
                else ...[
                  _ringkas(list, good),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: LayoutBuilder(
                      builder: (_, bc) => bc.maxWidth >= 700
                          ? Row(
                              children: [
                                Expanded(child: cari),
                                const SizedBox(width: 12),
                                SizedBox(width: 340, child: _segUrut()),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                cari,
                                const SizedBox(height: 10),
                                _segUrut(),
                              ],
                            ),
                    ),
                  ),
                  if (mps.length > 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: CupertinoSlidingSegmentedControl<String>(
                        groupValue: mp,
                        children: {
                          '': const Padding(
                            padding: EdgeInsets.symmetric(vertical: 4),
                            child: Text('Semua'),
                          ),
                          for (final m in mps)
                            m: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(m),
                            ),
                        },
                        onValueChanged: (v) => setState(() => _mp = v ?? ''),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Row(
                      children: [
                        Text(
                          list.length == total
                              ? '$total produk'
                              : '${list.length} dari $total produk',
                          style: TextStyle(fontSize: 13, color: cSub),
                        ),
                        const Spacer(),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _hapusSemua,
                          child: const Text(
                            'Hapus semua',
                            style: TextStyle(
                              fontSize: 13,
                              color: CupertinoColors.systemRed,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: list.isEmpty
                        ? Center(
                            child: Text(
                              'Tidak ada yang cocok.',
                              style: TextStyle(color: cMute),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (_, bc) {
                              // 1 kolom di HP, 2 kolom di layar sedang, 3 di layar lebar.
                              final cols = bc.maxWidth >= 1000
                                  ? 3
                                  : (bc.maxWidth >= 640 ? 2 : 1);
                              final kolom = <Widget>[];
                              for (var c = 0; c < cols; c++) {
                                if (c > 0) kolom.add(const SizedBox(width: 12));
                                kolom.add(
                                  Expanded(
                                    child: Column(
                                      children: [
                                        for (var i = c; i < list.length; i += cols)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 12),
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(16),
                                              child: _geser(list[i]),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }
                              return SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: kolom,
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
