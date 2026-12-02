// ads_report_reader.dart
//
// Pembaca & penilai laporan iklan marketplace (Shopee CPC / GMV Max,
// TikTok Shop "Product data", dan format serupa). Murni Dart -- tidak
// import Flutter -- jadi gampang di-test.
//
// Format yang dibaca : .csv / .tsv / .txt  dan  .xlsx
// Format TIDAK didukung: .xls lama (biner) -> minta user simpan ulang.
//
// Dependency (pubspec.yaml):
//   excel: ^4.0.6
//
import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';

class AdsReportException implements Exception {
  AdsReportException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ═══════════════════════════════════════════════════════════════════
//  MODEL
// ═══════════════════════════════════════════════════════════════════

class AdsReportRow {
  const AdsReportRow({
    required this.name,
    this.status = '',
    this.type = '',
    this.productId = '',
    this.bidding = '',
    this.impressions = 0,
    this.clicks = 0,
    this.addToCart = 0,
    this.orders = 0,
    this.sold = 0,
    this.gmv = 0,
    this.cost = 0,
  });

  final String name, status, type, productId, bidding;
  final double impressions, clicks, addToCart, orders, sold, gmv, cost;

  /// Semua rasio dihitung ulang dari angka mentah (tidak percaya kolom %
  /// di file, karena format desimal/koma tiap ekspor bisa beda).
  double get ctr => impressions > 0 ? clicks / impressions * 100 : 0;
  double get atcRate => clicks > 0 ? addToCart / clicks * 100 : 0;
  double get cr => clicks > 0 ? orders / clicks * 100 : 0;
  double get cartToOrder => addToCart > 0 ? orders / addToCart * 100 : 0;
  double get cpc => clicks > 0 ? cost / clicks : 0;
  double get cpa => orders > 0 ? cost / orders : 0;
  double get roas => cost > 0 ? gmv / cost : 0;
  double get acos => gmv > 0 ? cost / gmv * 100 : 0;
  double get aov => orders > 0 ? gmv / orders : 0;

  bool get isGmvMax => bidding.toLowerCase().contains('gmv max');

  factory AdsReportRow.sum(String name, Iterable<AdsReportRow> rows) {
    double i = 0, c = 0, a = 0, o = 0, s = 0, g = 0, b = 0;
    for (final r in rows) {
      i += r.impressions;
      c += r.clicks;
      a += r.addToCart;
      o += r.orders;
      s += r.sold;
      g += r.gmv;
      b += r.cost;
    }
    return AdsReportRow(
      name: name,
      impressions: i,
      clicks: c,
      addToCart: a,
      orders: o,
      sold: s,
      gmv: g,
      cost: b,
    );
  }
}

class AdsReport {
  AdsReport({
    required this.rows,
    this.shopName = '',
    this.periodText = '',
    this.start,
    this.end,
    this.missingColumns = const <String>[],
    this.source = '',
    this.note = '',
  });

  final List<AdsReportRow> rows;
  final String shopName, periodText;

  /// Asal format laporan ('Shopee' / 'TikTok Shop'), untuk ditampilkan.
  final String source;

  /// Catatan untuk user (mis. laporan TikTok Shop tidak punya data klik).
  final String note;
  final DateTime? start, end;

  /// Kolom opsional yang tidak ditemukan (untuk info ke user).
  final List<String> missingColumns;

  int get days =>
      (start != null && end != null) ? end!.difference(start!).inDays + 1 : 0;

  AdsReportRow get total => AdsReportRow.sum('Total semua iklan', rows);
}

// ═══════════════════════════════════════════════════════════════════
//  PARSER
// ═══════════════════════════════════════════════════════════════════

class AdsReportParser {
  AdsReportParser._();

  // Alias header (sudah dinormalisasi: huruf kecil, spasi tunggal).
  // Pencocokan EXACT supaya "Konversi" tidak tertukar dengan
  // "Konversi Langsung" atau "Biaya per Konversi".
  static const Map<String, List<String>> _aliases = <String, List<String>>{
    'name': [
      'nama iklan',
      'ad name',
      'nama kampanye',
      'campaign name',
      'nama produk', // TikTok Shop
      'product name',
    ],
    'status': ['status'],
    'type': ['jenis iklan'],
    'productId': ['kode produk', 'product id', 'id produk'],
    'bidding': ['mode bidding'],
    'impressions': ['dilihat', 'impresi', 'tayangan', 'impressions'],
    'clicks': ['jumlah klik', 'klik', 'clicks'],
    'addToCart': ['tambah ke keranjang', 'add to cart'],
    'orders': [
      'konversi',
      'pesanan',
      'orders',
      'conversions',
      'pesanan sku', // TikTok Shop
      'sku orders',
    ],
    'sold': ['produk terjual', 'items sold'],
    'gmv': [
      'omzet penjualan',
      'gmv',
      'sales',
      'omzet',
      'pendapatan kotor', // TikTok Shop
      'gross revenue',
    ],
    'cost': ['biaya', 'biaya iklan', 'cost', 'spend'],
  };

  /// [fileName] opsional: laporan TikTok Shop tidak memuat periode di dalam
  /// file, hanya di nama file ("..._2025-09-30_-_2026-09-30_...").
  static AdsReport parse(Uint8List bytes, {String fileName = ''}) {
    if (bytes.isEmpty) throw AdsReportException('File kosong.');

    // ZIP magic "PK" -> xlsx
    if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      return _parseXlsx(bytes, fileName);
    }
    // OLE2 magic -> .xls lama
    if (bytes.length > 4 &&
        bytes[0] == 0xD0 &&
        bytes[1] == 0xCF &&
        bytes[2] == 0x11 &&
        bytes[3] == 0xE0) {
      throw AdsReportException(
          'Format .xls lama belum didukung. Buka file di Excel lalu '
          '"Simpan Sebagai" .xlsx atau .csv, kemudian pilih lagi.');
    }
    return _parseGrid(
        _parseCsv(utf8.decode(bytes, allowMalformed: true)), fileName);
  }

  // ── XLSX ─────────────────────────────────────────────────────────
  static AdsReport _parseXlsx(Uint8List bytes, String fileName) {
    final Excel book;
    try {
      book = Excel.decodeBytes(bytes);
    } catch (_) {
      throw AdsReportException(
          'File Excel tidak bisa dibuka. Coba ekspor ulang laporan sebagai '
          'CSV lalu pilih lagi.');
    }
    AdsReportException? last;
    for (final String sheetName in book.tables.keys) {
      final Sheet? sheet = book.tables[sheetName];
      if (sheet == null) continue;
      final List<List<String>> grid = sheet.rows
          .map((List<Data?> r) =>
              r.map((Data? c) => _cellString(c?.value)).toList())
          .toList();
      try {
        return _parseGrid(grid, fileName);
      } on AdsReportException catch (e) {
        last = e;
      }
    }
    throw last ?? AdsReportException('Sheet Excel kosong.');
  }

  /// Sel angka diberi awalan '#' agar _num() tahu itu angka murni
  /// (bukan teks berformat titik-ribuan).
  /// Ditulis toleran terhadap beda versi package `excel`.
  static String _cellString(dynamic v) {
    if (v == null) return '';
    if (v is num) return '#$v';
    if (v is String) return v;
    try {
      final dynamic inner = (v as dynamic).value;
      if (inner == null) return '';
      if (inner is num) return '#$inner';
      if (inner is String) return inner;
      if (inner.runtimeType.toString() == 'TextSpan') {
        return ((inner as dynamic).toPlainText() as String);
      }
      return inner.toString();
    } catch (_) {
      return v.toString();
    }
  }

  // ── CSV ──────────────────────────────────────────────────────────
  static List<List<String>> _parseCsv(String text) {
    if (text.startsWith('\uFEFF')) text = text.substring(1);

    // Deteksi pemisah dari beberapa baris pertama.
    final List<String> head = text.split('\n').take(15).toList();
    int comma = 0, semi = 0, tab = 0;
    for (final String l in head) {
      comma += ','.allMatches(l).length;
      semi += ';'.allMatches(l).length;
      tab += '\t'.allMatches(l).length;
    }
    final String delim = (tab > comma && tab > semi)
        ? '\t'
        : (semi > comma ? ';' : ',');

    final List<List<String>> rows = <List<String>>[];
    List<String> row = <String>[];
    final StringBuffer cell = StringBuffer();
    bool inQuotes = false;

    void endCell() {
      row.add(cell.toString());
      cell.clear();
    }

    void endRow() {
      endCell();
      if (row.any((String c) => c.trim().isNotEmpty)) rows.add(row);
      row = <String>[];
    }

    for (int i = 0; i < text.length; i++) {
      final String ch = text[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else if (ch == '"') {
        inQuotes = true;
      } else if (ch == delim) {
        endCell();
      } else if (ch == '\n') {
        endRow();
      } else if (ch == '\r') {
        // abaikan; \n yang menutup baris
      } else {
        cell.write(ch);
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) endRow();
    return rows;
  }

  // ── GRID -> REPORT ───────────────────────────────────────────────
  static String _norm(String s) =>
      s.replaceAll('\u00A0', ' ').trim().toLowerCase().replaceAll(
          RegExp(r'\s+'), ' ');

  static AdsReport _parseGrid(List<List<String>> grid, [String fileName = '']) {
    // 1) cari baris header (laporan Shopee punya ~7 baris info di atasnya)
    int headerIdx = -1;
    for (int i = 0; i < grid.length && i < 40; i++) {
      final Set<String> cells = grid[i].map(_norm).toSet();
      final bool hasName = _aliases['name']!.any(cells.contains);
      final bool hasCost = _aliases['cost']!.any(cells.contains);
      if (hasName && hasCost) {
        headerIdx = i;
        break;
      }
    }
    if (headerIdx < 0) {
      throw AdsReportException(
          'Kolom "Nama Iklan" dan "Biaya" tidak ditemukan. Pastikan ini '
          'file laporan iklan dari Seller Centre (bukan laporan pesanan).');
    }

    final List<String> header = grid[headerIdx].map(_norm).toList();
    final Map<String, int> col = <String, int>{};
    _aliases.forEach((String field, List<String> names) {
      for (final String n in names) {
        final int idx = header.indexOf(n);
        if (idx >= 0) {
          col[field] = idx;
          break;
        }
      }
    });

    // fallback: kalau kolom "Konversi" tidak ada, pakai "Produk Terjual"
    if (!col.containsKey('orders') && col.containsKey('sold')) {
      col['orders'] = col['sold']!;
    }

    // Format TikTok Shop: hanya biaya, pesanan, pendapatan (tanpa tayangan,
    // klik, keranjang). Itu memang begitu dari sananya, bukan kolom hilang.
    final bool tiktok = <String>[
      'pendapatan kotor',
      'gross revenue',
      'pesanan sku',
      'sku orders',
    ].any(header.contains);

    final List<String> missing = tiktok
        ? <String>[]
        : <String>[
      for (final String f in const [
        'impressions',
        'clicks',
        'addToCart',
        'orders',
        'gmv'
      ])
        if (!col.containsKey(f)) f
    ];

    // 2) metadata di atas header
    String shop = '', period = '';
    DateTime? start, end;
    for (int i = 0; i < headerIdx; i++) {
      final List<String> r = grid[i];
      if (r.length < 2) continue;
      final String k = _norm(r[0]);
      if (k == 'nama toko' || k == 'shop name') shop = _clean(r[1]);
      if (k == 'periode' || k == 'period') {
        period = _clean(r[1]);
        final RegExpMatch? m = RegExp(
                r'(\d{1,2})/(\d{1,2})/(\d{4})\s*-\s*(\d{1,2})/(\d{1,2})/(\d{4})')
            .firstMatch(period);
        if (m != null) {
          start = DateTime(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
          end = DateTime(int.parse(m[6]!), int.parse(m[5]!), int.parse(m[4]!));
        }
      }
    }

    // Periode dari nama file (format TikTok Shop: 2025-09-30_-_2026-09-30).
    if (period.isEmpty && fileName.isNotEmpty) {
      final RegExpMatch? m = RegExp(
              r'(\d{4})-(\d{2})-(\d{2})\D+(\d{4})-(\d{2})-(\d{2})')
          .firstMatch(fileName);
      if (m != null) {
        start = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
        end = DateTime(int.parse(m[4]!), int.parse(m[5]!), int.parse(m[6]!));
        String d2(DateTime d) =>
            '${d.day.toString().padLeft(2, '0')}/'
            '${d.month.toString().padLeft(2, '0')}/${d.year}';
        period = '${d2(start)} - ${d2(end)}';
      }
    }

    // 3) baris data
    String raw(List<String> r, String f) {
      final int? i = col[f];
      return (i != null && i < r.length) ? r[i].trim() : '';
    }

    String s(List<String> r, String f) => _clean(raw(r, f));
    double n(List<String> r, String f) => _num(raw(r, f));

    final List<AdsReportRow> rows = <AdsReportRow>[];
    for (int i = headerIdx + 1; i < grid.length; i++) {
      final List<String> r = grid[i];
      final String name = s(r, 'name');
      final double cost = n(r, 'cost');
      if (name.isEmpty && cost == 0) continue;
      if (_norm(name).startsWith('total')) continue;
      rows.add(AdsReportRow(
        name: name.isEmpty ? '(tanpa nama)' : name,
        status: s(r, 'status'),
        type: s(r, 'type'),
        productId: s(r, 'productId'),
        bidding: s(r, 'bidding'),
        impressions: n(r, 'impressions'),
        clicks: n(r, 'clicks'),
        addToCart: n(r, 'addToCart'),
        orders: n(r, 'orders'),
        sold: col.containsKey('sold') ? n(r, 'sold') : n(r, 'orders'),
        gmv: n(r, 'gmv'),
        cost: cost,
      ));
    }
    if (rows.isEmpty) {
      throw AdsReportException('Header ditemukan tapi tidak ada baris iklan.');
    }
    return AdsReport(
      rows: rows,
      shopName: shop,
      periodText: period,
      start: start,
      end: end,
      missingColumns: missing,
      source: tiktok ? 'TikTok Shop' : '',
      note: tiktok
          ? 'Laporan TikTok Shop hanya berisi biaya, pesanan, dan pendapatan. '
              'CTR, konversi klik, dan CPC tidak tersedia, jadi penilaian '
              'berdasarkan ROAS dan biaya per pesanan.'
          : '',
    );
  }

  /// Buang penanda '#' (sel angka xlsx) untuk kolom teks; id panjang yang
  /// terbaca sebagai angka dicetak tanpa ".0" / notasi ilmiah.
  static String _clean(String s) {
    s = s.trim();
    if (!s.startsWith('#')) return s;
    final double? d = double.tryParse(s.substring(1));
    if (d == null) return s.substring(1);
    return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
  }

  /// Angka ala Indonesia/Inggris: "1.234.567", "1,234.5", "1.234,5",
  /// "Rp 52.201", "2.85%", "-" -> double. Sel bertanda '#' = angka murni.
  static double _num(String raw) {
    String s = raw.trim();
    if (s.isEmpty || s == '-') return 0;
    if (s.startsWith('#')) return double.tryParse(s.substring(1)) ?? 0;
    s = s.replaceAll(RegExp(r'[^0-9,.\-]'), '');
    if (s.isEmpty || s == '-') return 0;
    final bool dot = s.contains('.'), comma = s.contains(',');
    if (dot && comma) {
      if (s.lastIndexOf(',') > s.lastIndexOf('.')) {
        s = s.replaceAll('.', '').replaceAll(',', '.');
      } else {
        s = s.replaceAll(',', '');
      }
    } else if (comma) {
      s = RegExp(r'^-?\d{1,3}(,\d{3})+$').hasMatch(s)
          ? s.replaceAll(',', '')
          : s.replaceAll(',', '.');
    } else if (dot) {
      if (RegExp(r'^-?\d{1,3}(\.\d{3})+$').hasMatch(s)) {
        s = s.replaceAll('.', '');
      }
    }
    return double.tryParse(s) ?? 0;
  }
}

// ═══════════════════════════════════════════════════════════════════
//  BREAK-EVEN ROAS
// ═══════════════════════════════════════════════════════════════════

/// Hitung titik impas iklan dari data produk.
///   Margin Kotor   = Harga Jual - Modal (HPP) - Fee Marketplace - Biaya Lain
///   Break-Even ROAS = Harga Jual / Margin Kotor
class AdsBreakEven {
  const AdsBreakEven({
    required this.price,
    required this.hpp,
    required this.feeRp,
    required this.other,
    this.feePercent = 0,
  });

  factory AdsBreakEven.compute({
    required double price,
    required double hpp,
    required double feePercent,
    double other = 0,
  }) =>
      AdsBreakEven(
        price: price,
        hpp: hpp,
        feeRp: price * feePercent / 100.0,
        other: other,
        feePercent: feePercent,
      );

  final double price, hpp, feeRp, other, feePercent;

  double get margin => price - hpp - feeRp - other;

  /// Iklan baru masuk akal kalau margin positif.
  bool get valid => price > 0 && margin > 0;

  double get roas => valid ? price / margin : 0;

  /// Penjualan minimal per Rp1.000 biaya iklan agar tidak rugi.
  double get salesPer1000 => roas * 1000;

  /// ACOS maksimal (% biaya iklan terhadap omzet) sebelum rugi.
  double get maxAcos => valid ? margin / price * 100 : 0;

  /// ROAS yang sudah nyaman untuk mulai menaikkan budget (1,5x batas).
  double get scaleRoas => roas * 1.5;
}

// ═══════════════════════════════════════════════════════════════════
//  ANALISIS
// ═══════════════════════════════════════════════════════════════════

enum AdsVerdict { scaling, healthy, warning, loss, lowData, unrated }

class AdsInsight {
  const AdsInsight({
    required this.verdict,
    required this.title,
    required this.findings,
    required this.actions,
    this.netProfit,
  });

  final AdsVerdict verdict;
  final String title;
  final List<String> findings;
  final List<String> actions;

  /// null bila laba per produk belum diisi.
  final double? netProfit;
}

class AdsAnalyzer {
  AdsAnalyzer._();

  // ── Patokan kasar (rule of thumb) -- ubah di sini kalau perlu ─────
  static const double ctrLow = 1.0; // % klik / tayang
  static const double ctrGood = 2.0;
  static const double crLow = 2.0; // % order / klik
  static const double crGood = 5.0;
  static const double atcLow = 5.0; // % keranjang / klik
  static const double cartToOrderLow = 30.0; // % order / keranjang
  static const double minClicksToJudge = 50; // di bawah ini = data kurang
  // Laporan tanpa data klik (TikTok Shop): tanpa order dianggap boncos bila
  // biaya sudah sebesar ini.
  static const double minCostNoFunnel = 50000;

  /// [breakEvenRoas] = harga jual / profit per produk (sama dengan Panel 1
  /// di modul Ads). 0 = belum diketahui -> vonis untung/rugi ditahan.
  /// [profitPerUnit] opsional, untuk hitung laba bersih.
  static AdsInsight analyze(
    AdsReportRow r, {
    double breakEvenRoas = 0,
    double profitPerUnit = 0,
  }) {
    final List<String> findings = <String>[];
    final List<String> actions = <String>[];
    final double be = breakEvenRoas;
    final double? net =
        profitPerUnit > 0 ? r.sold * profitPerUnit - r.cost : null;

    // ── Vonis utama ─────────────────────────────────────────────────
    AdsVerdict v;
    String title;
    final bool hasSale = r.orders > 0 || r.sold > 0;
    final bool hasFunnel = r.impressions > 0 || r.clicks > 0;

    if (r.cost <= 0) {
      v = AdsVerdict.lowData;
      title = 'Belum ada biaya';
    } else if (!hasSale && !hasFunnel && r.cost < minCostNoFunnel) {
      v = AdsVerdict.lowData;
      title = 'Data belum cukup';
    } else if (!hasSale && !hasFunnel) {
      v = AdsVerdict.loss;
      title = 'Boncos: biaya keluar tanpa order';
    } else if (!hasSale && r.clicks < minClicksToJudge) {
      v = AdsVerdict.lowData;
      title = 'Data belum cukup';
    } else if (!hasSale) {
      v = AdsVerdict.loss;
      title = 'Boncos: klik tanpa order';
    } else if (be <= 0) {
      v = AdsVerdict.unrated;
      title = 'Isi break-even ROAS untuk vonis';
    } else if (r.roas >= be * 1.5) {
      v = AdsVerdict.scaling;
      title = 'Sangat sehat, siap scaling';
    } else if (r.roas >= be) {
      v = AdsVerdict.healthy;
      title = 'Sehat (di atas break-even)';
    } else if (r.roas >= be * 0.8) {
      v = AdsVerdict.warning;
      title = 'Waspada: mendekati break-even';
    } else {
      v = AdsVerdict.loss;
      title = 'Boncos: di bawah break-even';
    }

    // ── Temuan ──────────────────────────────────────────────────────
    if (r.cost > 0 && hasSale) {
      String line = 'ROAS ${_x(r.roas)}: tiap Rp1.000 biaya iklan menghasilkan '
          'penjualan ${_rp(r.roas * 1000)}';
      if (be > 0) {
        line += ' (batas impas ${_rp(be * 1000)} / ${_x(be)})';
      }
      findings.add(line);
      findings.add('ACOS ${r.acos.toStringAsFixed(1)}%'
          '${be > 0 ? ' (maksimal ${(100 / be).toStringAsFixed(0)}% agar tidak rugi)' : ''}');
    }
    if (r.impressions > 0) {
      final String lv = r.ctr >= ctrGood
          ? 'bagus'
          : (r.ctr >= ctrLow ? 'cukup' : 'rendah');
      findings.add('CTR ${r.ctr.toStringAsFixed(2)}% -> $lv (iklan menarik '
          'diklik?)');
    }
    if (r.clicks > 0) {
      final String lv = r.cr >= crGood
          ? 'bagus'
          : (r.cr >= crLow ? 'cukup' : 'rendah');
      findings.add('Konversi klik->order ${r.cr.toStringAsFixed(2)}% -> $lv '
          '(halaman produk meyakinkan?)');
    }
    if (r.addToCart > 0 && r.orders > 0) {
      findings.add('${r.cartToOrder.toStringAsFixed(0)}% keranjang jadi order');
    }
    if (net != null) {
      findings.add(net >= 0
          ? 'Estimasi laba bersih +${_rp(net)} (${r.sold.toStringAsFixed(0)} '
              'terjual x profit - biaya)'
          : 'Estimasi rugi -${_rp(net.abs())} (${r.sold.toStringAsFixed(0)} '
              'terjual x profit - biaya)');
    }

    // ── Saran ───────────────────────────────────────────────────────
    final bool ctrIsLow = r.impressions > 0 && r.ctr < ctrLow;
    final bool crIsLow = r.clicks >= minClicksToJudge && r.cr < crLow;

    switch (v) {
      case AdsVerdict.scaling:
        actions.add('Naikkan budget/target bertahap 15-20% tiap 2-3 hari, '
            'pantau CPA dan ROAS jangan sampai turun ke batas.');
        break;
      case AdsVerdict.healthy:
        actions.add('Pertahankan. Jaga CPA (${_rp(r.cpa)}) stabil dan '
            'naikkan budget pelan-pelan bila stok aman.');
        break;
      case AdsVerdict.warning:
      case AdsVerdict.loss:
        if (!hasSale) {
          actions.add('Cek harga vs kompetitor, stok/variasi, foto utama, '
              'dan ulasan. Kalau 2-3 hari lagi tetap 0 order, jeda iklan.');
        } else if (ctrIsLow) {
          actions.add('CTR rendah: perbaiki foto utama & judul, atau '
              'ganti/keluarkan keyword yang tidak relevan.');
        } else if (crIsLow) {
          actions.add('Klik banyak tapi jarang beli: perkuat deskripsi, '
              'ulasan, voucher/ongkir, dan cek harga.');
        } else {
          actions.add('Funnel cukup wajar, tapi biaya per order '
              '(${_rp(r.cpa)}) terlalu tinggi untuk margin ini: '
              'turunkan bid/budget atau naikkan harga/margin.');
        }
        if (r.isGmvMax) {
          actions.add('Ini GMV Max: kendalikan lewat target ROAS. Naikkan '
              'target ROAS ke sekitar ${_x(be > 0 ? be * 1.2 : r.roas)} '
              'supaya iklan lebih selektif.');
        }
        break;
      case AdsVerdict.lowData:
        actions.add('Biarkan jalan dulu sampai minimal '
            '${minClicksToJudge.toStringAsFixed(0)} klik sebelum dinilai.');
        break;
      case AdsVerdict.unrated:
        actions.add('Hitung Break-Even ROAS dulu (kartu "Hitung Break-Even '
            'ROAS" di atas, atau isi Harga Jual & Profit di Panel 1) agar '
            'untung/rugi bisa dinilai.');
        break;
    }
    if (v != AdsVerdict.lowData && v != AdsVerdict.loss) {
      if (ctrIsLow) {
        actions.add('CTR masih rendah: uji foto utama/judul yang lebih '
            'menarik untuk menekan biaya per klik.');
      }
      if (crIsLow) {
        actions.add('Konversi klik->order rendah: perbaiki halaman produk '
            'agar klik yang sudah dibayar lebih banyak jadi order.');
      }
    }
    if (r.addToCart > 0 &&
        r.atcRate >= atcLow &&
        r.cartToOrder < cartToOrderLow &&
        r.clicks >= minClicksToJudge) {
      actions.add('Banyak masuk keranjang tapi sedikit checkout: coba '
          'voucher toko / gratis ongkir.');
    }

    return AdsInsight(
      verdict: v,
      title: title,
      findings: findings,
      actions: actions,
      netProfit: net,
    );
  }

  /// Ringkasan teks siap salin (untuk clipboard).
  /// [beFor]/[profitFor] boleh beda tiap iklan (tiap produk margin-nya beda).
  static String summaryText(
    AdsReport report, {
    required double totalBreakEven,
    required double Function(AdsReportRow row) beFor,
    required double Function(AdsReportRow row) profitFor,
  }) {
    final AdsReportRow t = report.total;
    final AdsInsight ti = analyze(t, breakEvenRoas: totalBreakEven);
    final StringBuffer b = StringBuffer()..writeln('Ringkasan Laporan Iklan');
    if (report.shopName.isNotEmpty) b.writeln('Toko: ${report.shopName}');
    if (report.periodText.isNotEmpty) b.writeln('Periode: ${report.periodText}');
    b
      ..writeln('Biaya ${_rp(t.cost)} | Omzet ${_rp(t.gmv)} | '
          'ROAS ${_x(t.roas)} | Order ${t.orders.toStringAsFixed(0)}')
      ..writeln('Vonis: ${ti.title}');
    for (final AdsReportRow r in report.rows) {
      final AdsInsight i =
          analyze(r, breakEvenRoas: beFor(r), profitPerUnit: profitFor(r));
      b.writeln('- ${r.name}: ROAS ${_x(r.roas)}, biaya ${_rp(r.cost)} '
          '=> ${i.title}');
    }
    return b.toString().trim();
  }

  static String _x(double v) => '${v.toStringAsFixed(2)}x';

  static String _rp(double v) {
    final String d = v.abs().round().toString();
    final StringBuffer b = StringBuffer();
    for (int i = 0; i < d.length; i++) {
      if (i > 0 && (d.length - i) % 3 == 0) b.write('.');
      b.write(d[i]);
    }
    return 'Rp $b';
  }
}
