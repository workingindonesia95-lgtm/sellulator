// perbandingan.dart
//
// Letak file: lib/calculators/perbandingan.dart
//
// Layar "Bandingkan" + fungsi pembanding profit antar brand.
//
// Layout (lebar >= 1100: 3 kolom, splitter bisa diseret):
//   Kolom kiri   : Pilih Brand -> cari kategori -> status toko (fitur sesuai
//                  brand) -> saran & kategori terakhir dipakai.
//   Kolom tengah : 5 input harga seperti kalkulator Shopee (modal, harga jual,
//                  biaya proses / admin milik brand, biaya lain, affiliasi)
//                  -> saran harga jual + bar target profit -> biaya opsional
//                  (program & biaya tambahan).
//   Kolom kanan  : Hasil, peringkat profit + rincian per brand.
//   Lebar 720-1100: 2 kolom (kiri+tengah | hasil). Lebih sempit: 1 kolom.
//
// Bagian kiri dan tengah yang spesifik brand (kategori, status toko, saran
// harga, program, field proses / affiliasi) digambar oleh layar kalkulator tiap
// brand dalam mode tertanam, lewat `BrandCompare.bagian` (CmpBagian), jadi
// isinya sama persis dengan kalkulator brand itu.
//
// Aturan:
//   - Dipakai bersama semua brand: modal, harga jual, biaya lain, affiliasi.
//   - Status toko, kategori, program dan biaya tambahan seller / platform
//     dimiliki tiap brand dan disimpan sendiri oleh Bandingkan
//     (bandingkan_<brand>.json), tidak terhubung ke kalkulator brand.
//   - Brand yang tidak dipilih tidak tampil, tidak dihitung, dan layarnya
//     tidak dibuat sama sekali.
//
// Catatan: hitungan tiap brand hidup selama layar brand itu terpasang di pohon
// widget (bandingkanSemuaBrand hanya berguna di dalam layar ini).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

import '../app/palette.dart'
    show accent, cBg, cLine, cMute, cSub, cSurface, cSurface2, cText;
import 'akulaku_calculator.dart' show AkulakuCompare;
import 'blibli_calculator.dart' show BlibliCompare;
import '../widgets/ads_roas_panel.dart' show AdsRoasPanel;
import '../widgets/title_back_button.dart' show TitleBackSlot, titleBackDesktop;
import 'compare_brand.dart';
import 'lazada_calculator.dart' show LazadaCompare;
import 'shopee_calculator.dart' show ShopeeCompare;
import 'tiktokshop_calculator.dart' show TikTokCompare;

// ============================================================================
// FUNGSI PEMBANDING
// ============================================================================

/// Buat satu set brand dengan pengaturan awal (belum ada kategori).
List<BrandCompare> buatSemuaBrand() => [
  ShopeeCompare(),
  TikTokCompare(),
  LazadaCompare(),
  BlibliCompare(),
  AkulakuCompare(),
];

/// Hasil satu brand di dalam perbandingan.
class HasilBrand {
  const HasilBrand({
    required this.brand,
    required this.hargaJual,
    this.hasil,
  });

  final BrandCompare brand;
  final double hargaJual;

  /// null = belum bisa dihitung (kategori belum dipilih, dll.).
  final BrandHasil? hasil;

  bool get ok => hasil != null;
  double? get profit => hasil?.profit;
  double? get marginPct =>
      hasil == null || hargaJual <= 0 ? null : hasil!.profit / hargaJual * 100;
}

class HasilPerbandingan {
  const HasilPerbandingan({required this.urut});

  /// Brand yang bisa dihitung (profit terbesar dulu), lalu yang belum.
  final List<HasilBrand> urut;

  List<HasilBrand> get berhasil => urut.where((h) => h.ok).toList();
  List<HasilBrand> get belum => urut.where((h) => !h.ok).toList();

  HasilBrand? get terbaik {
    final b = berhasil;
    return b.isEmpty ? null : b.first;
  }

  HasilBrand? get terendah {
    final b = berhasil;
    return b.isEmpty ? null : b.last;
  }

  /// Selisih profit [h] terhadap brand terbaik (<= 0).
  double? selisihDariTerbaik(HasilBrand h) {
    final t = terbaik;
    if (t == null || !h.ok) return null;
    return h.profit! - t.profit!;
  }
}

/// Panggil hitungan SEMUA brand (masing-masing dengan pengaturannya sendiri)
/// pada harga yang sama, lalu urutkan dari yang paling profit.
HasilPerbandingan bandingkanSemuaBrand(
  List<BrandCompare> brands, {
  required double hargaJual,
  required double modal,
  double biayaLain = 0,
}) {
  final semua = <HasilBrand>[];
  for (final b in brands) {
    BrandHasil? h;
    try {
      h = hargaJual > 0 ? b.hitung(hargaJual, modal, biayaLain) : null;
    } catch (_) {
      h = null; // satu brand error tidak boleh menggagalkan yang lain
    }
    semua.add(HasilBrand(brand: b, hargaJual: hargaJual, hasil: h));
  }
  final ok = semua.where((h) => h.ok).toList()
    ..sort((a, b) => b.profit!.compareTo(a.profit!));
  final belum = semua.where((h) => !h.ok).toList();
  return HasilPerbandingan(urut: [...ok, ...belum]);
}

// ============================================================================
// LAYAR BANDINGKAN
// ============================================================================

const Color _kHijau = Color(0xFF22A55B);
const Color _kMerah = Color(0xFFE5484D);
const Color _kOranye = Color(0xFFFF9500);

/// Lebar kolom kiri dan tengah sebagai fraksi dari total (kolom kanan = sisa).
const List<double> _kFraksiAwal = <double>[0.26, 0.40];

/// Layout 4 kolom (kiri, tengah, Ads ROAS, hasil).
const List<double> _kFraksiAwal4 = <double>[0.22, 0.30, 0.22];

class PerbandinganScreen extends StatefulWidget {
  const PerbandinganScreen({super.key});

  @override
  State<PerbandinganScreen> createState() => _PerbandinganScreenState();
}

class _PerbandinganScreenState extends State<PerbandinganScreen> {
  final List<BrandCompare> _brands = buatSemuaBrand();
  // Input bersama semua brand.
  final _modal = TextEditingController();
  final _sell = TextEditingController();
  final _extra = TextEditingController();
  final _aff = TextEditingController();
  // Awalnya kosong: brand baru tampil setelah dipilih (dipanggil).
  final Set<String> _aktif = <String>{};
  String _fokus = 'shopee';
  final ValueNotifier<List<double>> _kolom = ValueNotifier<List<double>>(
    _kFraksiAwal,
  );
  final ValueNotifier<List<double>> _kolom4 = ValueNotifier<List<double>>(
    _kFraksiAwal4,
  );
  late final Listenable _semua = Listenable.merge([
    ..._brands,
    _modal,
    _sell,
    _extra,
    _aff,
  ]);

  bool _dimuat = false; // pengaturan tersimpan sudah dipulihkan
  Timer? _simpanTimer;

  // Desktop: tombol kembali ada di sisi kiri title bar (TitleBackSlot), jadi
  // layar ini tak perlu AppBar / header sendiri (isi layar naik).
  static final bool _desktop = titleBackDesktop;
  final TitleBackSlot _titleBack = TitleBackSlot();

  @override
  void initState() {
    super.initState();
    for (final b in _brands) {
      b.sambung(modal: _modal, sell: _sell, extra: _extra, aff: _aff);
    }
    unawaited(_muatAwal());
    _semua.addListener(_jadwalSimpan);
  }

  Future<void> _muatAwal() async {
    final saved = await CmpStore.baca();
    final harga = saved['harga'];
    if (harga is Map) {
      _modal.text = '${harga['modal'] ?? ''}';
      _sell.text = '${harga['sell'] ?? ''}';
      _extra.text = '${harga['extra'] ?? ''}';
      _aff.text = '${harga['aff'] ?? ''}';
    }
    final aktif = saved['aktif'];
    if (aktif is List) {
      _aktif
        ..clear()
        ..addAll(
          aktif.map((e) => '$e').where((id) => _brands.any((b) => b.id == id)),
        );
    }
    final fokus = saved['fokus'];
    if (fokus is String && _brands.any((b) => b.id == fokus)) _fokus = fokus;
    final kol = saved['kolom'];
    if (kol is List && kol.length == _kFraksiAwal.length) {
      final x = <double>[
        for (final e in kol)
          if (e is num) e.toDouble(),
      ];
      if (x.length == _kFraksiAwal.length &&
          x.every((v) => v > 0.15 && v < 0.6) &&
          x.fold<double>(0, (p, v) => p + v) < 0.85) {
        _kolom.value = x;
      }
    }
    if (!mounted) return;
    setState(() => _dimuat = true);
  }

  Map<String, dynamic> _json() => {
    'harga': {
      'modal': _modal.text,
      'sell': _sell.text,
      'extra': _extra.text,
      'aff': _aff.text,
    },
    'aktif': _aktif.toList(),
    'fokus': _fokus,
    'kolom': _kolom.value,
  };

  void _jadwalSimpan() {
    if (!_dimuat) return;
    _simpanTimer?.cancel();
    _simpanTimer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(CmpStore.tulis(_json())),
    );
  }

  @override
  void dispose() {
    _titleBack.release();
    _semua.removeListener(_jadwalSimpan);
    if (_dimuat) {
      _simpanTimer?.cancel();
      unawaited(CmpStore.tulis(_json())); // simpan perubahan terakhir
    }
    _kolom.dispose();
    _kolom4.dispose();
    _modal.dispose();
    _sell.dispose();
    _extra.dispose();
    _aff.dispose();
    for (final b in _brands) {
      b.dispose();
    }
    super.dispose();
  }

  // ---------- state brand ----------
  List<BrandCompare> get _brandAktif => [
    for (final b in _brands)
      if (_aktif.contains(b.id)) b,
  ];

  /// Brand yang sedang dibuka di panel pengaturan.
  BrandCompare? get _brandFokus {
    final a = _brandAktif;
    if (a.isEmpty) return null;
    for (final b in a) {
      if (b.id == _fokus) return b;
    }
    return a.first;
  }

  /// Panggil brand: tampilkan dan jadikan fokus (layarnya baru dibuat saat ini).
  void _aktifkan(BrandCompare b, {bool fokus = true}) {
    setState(() {
      _aktif.add(b.id);
      if (fokus) _fokus = b.id;
    });
    _jadwalSimpan();
  }

  /// Sembunyikan brand. Layarnya dilepas; pengaturannya tetap tersimpan.
  void _sembunyi(BrandCompare b) {
    setState(() => _aktif.remove(b.id));
    _jadwalSimpan();
  }

  void _setFokus(BrandCompare b) => _aktifkan(b);

  void _toggleAktif(BrandCompare b) =>
      _aktif.contains(b.id) ? _sembunyi(b) : _aktifkan(b);

  void _aktifkanSemua() {
    for (final b in _brands) {
      if (!_aktif.contains(b.id)) _aktifkan(b, fokus: false);
    }
  }

  void _sembunyiSemua() {
    setState(_aktif.clear);
    _jadwalSimpan();
  }

  // ---------- build ----------
  @override
  Widget build(BuildContext context) {
    _titleBack.ensure(this);
    return Scaffold(
      backgroundColor: cBg,
      appBar: _desktop ? null : AppBar(title: const Text('Bandingkan Profit')),
      body: !_dimuat
          ? const Center(child: CircularProgressIndicator())
          : _isi(),
    );
  }

  Widget _isi() {
    return ListenableBuilder(
              listenable: _semua,
              builder: (context, _) {
                final sell = cmpParseRp(_sell.text);
                final modal = cmpParseRp(_modal.text);
                final extra = cmpParseRp(_extra.text);
                final hasil = bandingkanSemuaBrand(
                  _brandAktif,
                  hargaJual: sell,
                  modal: modal,
                  biayaLain: extra,
                );
                final fokus = _brandFokus;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Layar kalkulator tiap brand aktif tetap terpasang (tak
                      // terlihat) supaya hitungannya hidup. Ia tidak
                      // menggambar apa pun; bagiannya dipasang di kolom di
                      // bawah lewat BrandCompare.bagian. Ditaruh di luar
                      // LayoutBuilder agar tidak dibuat ulang saat layout
                      // berganti.
                      Offstage(
                        child: Column(
                          children: [
                            for (final b in _brandAktif) b.editor(context),
                          ],
                        ),
                      ),
                      LayoutBuilder(
                        builder: (context, c) {
                          final kiri = _kolomKiri(fokus);
                          final tengah = _kolomTengah(fokus);
                          final roas = _panelRoas(fokus, hasil, sell, modal);
                          final kanan = _panelHasil(hasil, sell, modal, extra);
                          // >= 1480: 4 kolom (kiri, tengah, Ads ROAS, hasil).
                          if (c.maxWidth >= 1480) {
                            return _kolomResizable(<Widget>[
                              _scrollKolom(kiri),
                              _scrollKolom(tengah),
                              _scrollKolom([roas]),
                              _scrollKolom([kanan]),
                            ]);
                          }
                          // >= 1100: 3 kolom, Ads ROAS di bawah hasil.
                          if (c.maxWidth >= 1100) {
                            return _kolomResizable(<Widget>[
                              _scrollKolom(kiri),
                              _scrollKolom(tengah),
                              _scrollKolom([
                                kanan,
                                const SizedBox(height: 12),
                                roas,
                              ]),
                            ]);
                          }
                          if (c.maxWidth >= 720) {
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 11,
                                  child: _scrollKolom([
                                    ...kiri,
                                    const SizedBox(height: 12),
                                    ...tengah,
                                  ]),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 9,
                                  child: _scrollKolom([
                                    kanan,
                                    const SizedBox(height: 12),
                                    roas,
                                  ]),
                                ),
                              ],
                            );
                          }
                          return _scrollKolom([
                            ...kiri,
                            const SizedBox(height: 12),
                            ...tengah,
                            const SizedBox(height: 12),
                            roas,
                            const SizedBox(height: 12),
                            kanan,
                          ]);
                        },
                      ),
                    ],
                  ),
                );
              },
    );
  }

  Widget _scrollKolom(List<Widget> children) => SingleChildScrollView(
    physics: const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    ),
    child: Column(children: children),
  );

  // ---------- splitter kolom (seperti Compare lama) ----------
  Widget _kolomResizable(List<Widget> cols) {
    const double handleW = 13;
    final int n = cols.length;
    final bool empat = n == 4;
    final List<double> mins = empat
        ? <double>[280, 360, 300, 300]
        : <double>[300, 400, 320];
    final List<double> awal = empat ? _kFraksiAwal4 : _kFraksiAwal;
    final ValueNotifier<List<double>> kolom = empat ? _kolom4 : _kolom;
    final double minSum = mins.reduce((a, b) => a + b);
    return LayoutBuilder(
      builder: (context, constraints) {
        final double total = constraints.maxWidth - handleW * (n - 1);
        final bool canResize = total >= minSum;

        List<double> lebar(List<double> fr) {
          final w = <double>[];
          double used = 0;
          if (!canResize || fr.length != n - 1) {
            for (int i = 0; i < n - 1; i++) {
              final x = total * awal[i];
              w.add(x);
              used += x;
            }
            w.add(total - used);
            return w;
          }
          double minsAfter = minSum;
          for (int i = 0; i < n - 1; i++) {
            minsAfter -= mins[i];
            final x = (fr[i] * total)
                .clamp(mins[i], math.max(mins[i], total - used - minsAfter))
                .toDouble();
            w.add(x);
            used += x;
          }
          w.add(total - used);
          return w;
        }

        void seret(int k, double dx) {
          final w = lebar(kolom.value);
          final pair = w[k] + w[k + 1];
          final nw = (w[k] + dx).clamp(mins[k], pair - mins[k + 1]).toDouble();
          w[k] = nw;
          w[k + 1] = pair - nw;
          kolom.value = <double>[for (int i = 0; i < n - 1; i++) w[i] / total];
        }

        return ValueListenableBuilder<List<double>>(
          valueListenable: kolom,
          builder: (context, fr, _) {
            final w = lebar(fr);
            final row = <Widget>[];
            for (int i = 0; i < n; i++) {
              row.add(SizedBox(width: w[i], child: cols[i]));
              if (i < n - 1) {
                row.add(
                  _Splitter(
                    width: handleW,
                    onDrag: canResize ? (dx) => seret(i, dx) : null,
                    onDragEnd: _jadwalSimpan,
                    onReset: canResize
                        ? () {
                            kolom.value = awal;
                            _jadwalSimpan();
                          }
                        : null,
                  ),
                );
              }
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: row,
            );
          },
        );
      },
    );
  }

  // ---------- pembantu tampilan ----------
  Widget _panel({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(14),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: cSurface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: cLine, width: 0.7),
    ),
    // Material transparan: SwitchListTile / ListTile di dalam editor brand
    // butuh Material di bawah dekorasi panel, kalau tidak muncul error
    // "ListTile background color or ink splashes may be invisible".
    child: Material(type: MaterialType.transparency, child: child),
  );

  Widget _judul(String t, {String? sub, Widget? trailing}) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: cText,
              ),
            ),
            if (sub != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(sub, style: TextStyle(fontSize: 11.5, color: cSub)),
              ),
          ],
        ),
      ),
      ?trailing,
    ],
  );

  // ---------- kolom kiri: brand, kategori, status toko ----------
  List<Widget> _kolomKiri(BrandCompare? f) => [
    _panelBrand(),
    const SizedBox(height: 12),
    _panelKategori(f),
  ];

  // ---------- kolom tengah: harga, saran harga jual, biaya opsional ----------
  List<Widget> _kolomTengah(BrandCompare? f) {
    final bg = f?.bagian;
    return [
      _panelHarga(f),
      const SizedBox(height: 12),
      _panelSaran(f),
      if (f != null && bg?.opsional != null) ...[
        const SizedBox(height: 12),
        _panelOpsional(f, bg!),
      ],
    ];
  }

  /// Analisis Ads ROAS untuk brand yang sedang dibuka (fokus). Ikut berganti
  /// sendiri: warna, modal, harga, biaya platform dan pengaturan ROAS yang
  /// tersimpan semuanya milik brand fokus (key & persistKey per brand).
  /// Laba sebelum iklan = laba brand itu di hasil compare: harga = harga
  /// jual bersama, modal = modal + biaya lain, biaya platform = total
  /// rincian biaya brand tersebut.
  Widget _panelRoas(
    BrandCompare? f,
    HasilPerbandingan hasil,
    double sell,
    double modal,
  ) {
    final extra = cmpParseRp(_extra.text);
    if (f == null) {
      return _panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _cap('Ads ROAS'),
            _petunjuk('Pilih brand untuk memakai Ads ROAS.'),
          ],
        ),
      );
    }
    BrandHasil? r;
    for (final h in hasil.urut) {
      if (h.brand.id == f.id) r = h.hasil;
    }
    Widget isi;
    if (modal <= 0 || sell <= 0) {
      isi = _petunjuk(
        modal <= 0
            ? 'Isi harga modal dan harga jual untuk memakai Ads ROAS.'
            : 'Isi harga jual untuk memakai Ads ROAS.',
      );
    } else if (r == null) {
      isi = _petunjuk('Pilih kategori ${f.nama} dulu untuk memakai Ads ROAS.');
    } else {
      final totalFee = r.rincian.fold<double>(0, (a, e) => a + e.amount);
      isi = AdsRoasPanel(
        key: ValueKey('roas-${f.id}'),
        modal: modal + extra,
        price: sell,
        totalPlatformFee: totalFee,
        brandColor: f.warna,
        landscape: false,
        persistKey: 'bandingkan_ads_roas_${f.id}',
        followPrice: true,
      );
    }
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_cap('Ads ROAS', trailing: _namaBrand(f)), isi],
      ),
    );
  }

  /// Judul kecil huruf besar di dalam panel (gaya kalkulator brand).
  Widget _cap(String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            t.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              letterSpacing: 0.5,
              fontWeight: FontWeight.w700,
              color: cSub,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _namaBrand(BrandCompare b) => Text(
    b.nama,
    style: TextStyle(
      fontSize: 11.5,
      fontWeight: FontWeight.w800,
      color: b.warna,
    ),
  );

  Widget _petunjuk(String t) => Text(
    t,
    style: TextStyle(fontSize: 12, height: 1.3, color: cMute),
  );

  /// Isi sementara selama data brand belum siap (atau gagal dibaca).
  Widget _muatBrand(BrandCompare f) {
    final err = f.error;
    if (err != null) {
      return Text(
        err,
        style: TextStyle(fontSize: 12.5, color: cSub, height: 1.35),
      );
    }
    return Row(
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Text(
          'Memuat data ${f.nama}…',
          style: TextStyle(fontSize: 12.5, color: cSub),
        ),
      ],
    );
  }

  Widget _panelBrand() {
    TextButton aksi(String t, VoidCallback f) => TextButton(
      onPressed: f,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(t, style: const TextStyle(fontSize: 11.5)),
    );
    return _panel(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _judul(
            'Pilih Brand',
            sub: _aktif.isEmpty
                ? 'Belum ada brand dipilih.'
                : '${_aktif.length} dari ${_brands.length} dibandingkan.',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_aktif.length < _brands.length)
                  aksi('Semua', _aktifkanSemua),
                if (_aktif.isNotEmpty) aksi('Kosongkan', _sembunyiSemua),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final b in _brands) _chipBrand(b)],
          ),
          const SizedBox(height: 8),
          Text(
            'Ketuk nama brand untuk mengatur kategori & biayanya. Ketuk ikon '
            'di kirinya untuk menambah atau menyembunyikan brand dari '
            'perbandingan; pengaturannya tetap tersimpan.',
            style: TextStyle(fontSize: 10.5, color: cSub, height: 1.3),
          ),
        ],
      ),
    );
  }

  /// Chip brand: ikon = tambah / sembunyikan, nama = buka pengaturannya
  /// (brand yang dibuka berwarna penuh).
  Widget _chipBrand(BrandCompare b) {
    final aktif = _aktif.contains(b.id);
    final fokus = aktif && _brandFokus?.id == b.id;
    final Color fg = fokus ? Colors.white : (aktif ? cText : cSub);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        color: fokus
            ? b.warna
            : (aktif ? b.warna.withAlpha(34) : Colors.transparent),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: aktif ? b.warna : cLine,
          width: aktif ? 1.4 : 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: aktif ? 'Sembunyikan ${b.nama}' : 'Bandingkan ${b.nama}',
            child: InkWell(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(20),
              ),
              onTap: () => _toggleAktif(b),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
                child: Icon(
                  aktif ? Icons.check_circle : Icons.add_circle_outline,
                  size: 16,
                  color: fokus ? Colors.white : (aktif ? b.warna : cSub),
                ),
              ),
            ),
          ),
          InkWell(
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(20),
            ),
            onTap: () => _aktifkan(b),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 7, 13, 7),
              child: Text(
                b.nama,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Cari kategori -> status toko -> saran & kategori terakhir dipakai.
  Widget _panelKategori(BrandCompare? f) {
    if (f == null) {
      return _panel(
        padding: const EdgeInsets.all(12),
        child: Text(
          'Pilih minimal satu brand di panel "Pilih Brand" untuk mulai '
          'membandingkan.',
          style: TextStyle(fontSize: 12.5, color: cSub),
        ),
      );
    }
    final bg = f.bagian;
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(radius: 5, backgroundColor: f.warna),
              const SizedBox(width: 8),
              Expanded(
                child: _judul(
                  'Kategori & status ${f.nama}',
                  sub: 'Disimpan terpisah dari kalkulator ${f.nama}.',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (bg == null)
            _muatBrand(f)
          else ...[
            if (bg.cari != null) ...[_cap('Cari kategori'), bg.cari!],
            if (bg.status != null) ...[
              const SizedBox(height: 14),
              _cap('Status toko'),
              bg.status!,
            ],
            if (bg.daftar != null) ...[
              const SizedBox(height: 14),
              _cap('Saran & terakhir dipakai'),
              bg.daftar!,
            ],
          ],
        ],
      ),
    );
  }

  /// Kolom input gaya kalkulator Shopee: label kecil di atas, kotak isian
  /// abu-abu tanpa garis.
  Widget _inp(
    String label,
    TextEditingController c, {
    String? prefix,
    String? suffix,
    String? hint,
    bool desimal = false,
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
          keyboardType: desimal
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.number,
          inputFormatters: [
            desimal
                ? FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))
                : FilteringTextInputFormatter.digitsOnly,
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

  /// 5 input harga: modal, harga jual, biaya proses / admin (terkunci, milik
  /// brand yang dibuka), biaya lain, affiliasi. Modal, harga jual, biaya lain
  /// dan affiliasi dipakai bersama semua brand.
  Widget _panelHarga(BrandCompare? f) {
    final bg = f?.bagian;
    final proses = bg?.proses;
    final aff =
        bg?.aff ??
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _inp(
              'Affiliasi',
              _aff,
              suffix: '%',
              hint: '0',
              desimal: true,
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Komisi affiliasi dari harga jual',
                style: TextStyle(fontSize: 11, height: 1.25, color: cMute),
              ),
            ),
          ],
        );
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _judul(
            'Harga (dipakai semua brand)',
            sub: 'Modal, harga jual, biaya lain dan affiliasi sama untuk '
                'semua brand.',
            trailing: f == null ? null : _namaBrand(f),
          ),
          const SizedBox(height: 12),
          _inp('Harga modal / HPP per pcs', _modal, prefix: 'Rp '),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _inp('Harga jual', _sell, prefix: 'Rp '),
                    if (proses != null) ...[
                      const SizedBox(height: 12),
                      proses,
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _inp('Biaya lain per pcs', _extra, prefix: 'Rp '),
                    const SizedBox(height: 12),
                    aff,
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Saran harga jual + bar target profit milik brand yang dibuka.
  Widget _panelSaran(BrandCompare? f) {
    final saran = f?.bagian?.saran;
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _cap(
            'Saran harga jual & target profit',
            trailing: f == null ? null : _namaBrand(f),
          ),
          if (f == null)
            _petunjuk('Pilih brand untuk melihat saran harga jual.')
          else if (saran != null)
            saran
          else
            _muatBrand(f),
        ],
      ),
    );
  }

  /// Program & biaya tambahan (seller / platform) milik brand yang dibuka.
  Widget _panelOpsional(BrandCompare f, CmpBagian bg) => _panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _cap(
          bg.opsionalJudul ?? 'Program & biaya tambahan',
          trailing: _namaBrand(f),
        ),
        bg.opsional!,
      ],
    ),
  );

  // ---------- kolom kanan: hasil ----------
  Widget _panelHasil(
    HasilPerbandingan hasil,
    double sell,
    double modal,
    double extra,
  ) {
    final t = hasil.terbaik;
    Widget isi;
    if (hasil.urut.isEmpty) {
      isi = Text(
        'Pilih brand yang ingin dibandingkan di panel "Pilih Brand".',
        style: TextStyle(fontSize: 12.5, color: cSub),
      );
    } else if (sell <= 0) {
      isi = Text(
        'Isi harga jual untuk melihat brand mana yang paling profit.',
        style: TextStyle(fontSize: 12.5, color: cSub),
      );
    } else {
      var rank = 0;
      isi = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (t != null && hasil.berhasil.length > 1)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kHijau.withAlpha(28),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kHijau, width: 0.8),
              ),
              child: Text(
                'Paling profit: ${t.brand.nama} (${cmpRp(t.profit!)} per pcs). '
                'Unggul ${cmpRp(t.profit! - hasil.terendah!.profit!)} dari '
                '${hasil.terendah!.brand.nama}.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: cText,
                  height: 1.35,
                ),
              ),
            ),
          for (final h in hasil.urut)
            _kartuHasil(
              h,
              h.ok ? ++rank : null,
              hasil,
              sell,
              modal,
              extra,
            ),
        ],
      );
    }
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _judul('Rincian Hasil Compare', sub: 'Urut dari profit terbesar.'),
          const SizedBox(height: 12),
          isi,
        ],
      ),
    );
  }

  Widget _kartuHasil(
    HasilBrand h,
    int? rank,
    HasilPerbandingan hasil,
    double sell,
    double modal,
    double extra,
  ) {
    final b = h.brand;
    final r = h.hasil;
    final terbaik = rank == 1 && hasil.berhasil.length > 1;
    final deco = BoxDecoration(
      color: cSurface2,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color: terbaik ? _kHijau : cLine,
        width: terbaik ? 1.4 : 0.7,
      ),
    );
    if (r == null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: deco,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _setFokus(b),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(radius: 5, backgroundColor: b.warna),
                const SizedBox(width: 10),
                Text(
                  b.nama,
                  style: TextStyle(fontWeight: FontWeight.w700, color: cText),
                ),
                const Spacer(),
                Text(
                  b.siap ? 'Pilih kategori' : 'Memuat…',
                  style: TextStyle(fontSize: 12, color: cSub),
                ),
              ],
            ),
          ),
        ),
        ),
      );
    }
    final warna = r.profit >= 0 ? _kHijau : _kMerah;
    final selisih = hasil.selisihDariTerbaik(h);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: deco,
      child: Material(
        type: MaterialType.transparency,
        child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey('hasil-${b.id}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          title: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: terbaik ? _kHijau : cLine,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '$rank',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: terbaik ? Colors.white : cText,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(radius: 4, backgroundColor: b.warna),
                        const SizedBox(width: 6),
                        Text(
                          b.nama,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: cText,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      r.kategori,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: cSub),
                    ),
                    Text(
                      'Omset ${cmpRp(sell - r.potongan)}  ·  Biaya admin ${cmpRp(r.potongan)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: cSub),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    cmpRp(r.profit),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: warna,
                    ),
                  ),
                  Text(
                    '${h.marginPct!.toStringAsFixed(1)}%'
                    '${(selisih != null && selisih < 0) ? '  ${cmpRp(selisih)}' : ''}',
                    style: TextStyle(fontSize: 11, color: cSub),
                  ),
                ],
              ),
            ],
          ),
          children: [_rincian(r, sell, modal, extra)],
        ),
        ),
      ),
    );
  }

  Widget _rincian(BrandHasil h, double sell, double modal, double extra) {
    Widget baris(String l, String v, {bool tebal = false, Color? warna}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.5),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: tebal ? FontWeight.w700 : FontWeight.w400,
                    color: cText,
                  ),
                ),
              ),
              Text(
                v,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
                  color: warna ?? cText,
                ),
              ),
            ],
          ),
        );
    Widget kotak(String label, String nilai, double pct, Color warna) =>
        Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: cSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: cLine, width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: cSub)),
            const SizedBox(height: 2),
            Text(
              nilai,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: warna,
              ),
            ),
            Text(
              '${pct.toStringAsFixed(1)}% dari harga jual',
              style: TextStyle(fontSize: 10.5, color: cSub),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            kotak(
              'Omset',
              cmpRp(sell - h.potongan),
              sell > 0 ? (sell - h.potongan) / sell * 100 : 0,
              cText,
            ),
            const SizedBox(width: 8),
            kotak(
              'Total biaya admin',
              cmpRp(h.potongan),
              sell > 0 ? h.potongan / sell * 100 : 0,
              _kOranye,
            ),
          ],
        ),
        const SizedBox(height: 10),
        baris('Harga jual', cmpRp(sell)),
        for (final r in h.rincian)
          baris(
            r.label,
            r.amount < 0 ? '+${cmpRp(-r.amount)}' : '-${cmpRp(r.amount)}',
            warna: r.amount < 0 ? _kHijau : null,
          ),
        baris('Total biaya admin', '-${cmpRp(h.potongan)}', tebal: true),
        baris('Omset (harga jual - biaya admin)', cmpRp(sell - h.potongan), tebal: true),
        baris('Modal + biaya lain', '-${cmpRp(modal + extra)}'),
        const Divider(height: 18),
        baris(
          'Laba bersih per pcs',
          cmpRp(h.profit),
          tebal: true,
          warna: h.profit >= 0 ? _kHijau : _kMerah,
        ),
        baris(
          'Margin',
          '${(sell > 0 ? h.profit / sell * 100 : 0).toStringAsFixed(1)}%',
          warna: accent,
        ),
      ],
    );
  }
}

/// Handle splitter vertikal: cursor resize, garis menebal saat hover/drag.
/// Seret = ubah lebar kolom, klik dua kali = kembali ke lebar awal.
class _Splitter extends StatefulWidget {
  const _Splitter({
    required this.width,
    this.onDrag,
    this.onDragEnd,
    this.onReset,
  });

  final double width;
  final void Function(double dx)? onDrag;
  final VoidCallback? onDragEnd;
  final VoidCallback? onReset;

  @override
  State<_Splitter> createState() => _SplitterState();
}

class _SplitterState extends State<_Splitter> {
  bool _hover = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onDrag != null;
    final active = enabled && (_hover || _dragging);
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.resizeColumn : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: enabled
            ? (_) => setState(() => _dragging = true)
            : null,
        onHorizontalDragUpdate: enabled
            ? (d) => widget.onDrag?.call(d.delta.dx)
            : null,
        onHorizontalDragEnd: enabled
            ? (_) {
                setState(() => _dragging = false);
                widget.onDragEnd?.call();
              }
            : null,
        onDoubleTap: widget.onReset,
        child: SizedBox(
          width: widget.width,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: active ? 3 : 1,
              decoration: BoxDecoration(
                color: active ? accent : cLine,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
