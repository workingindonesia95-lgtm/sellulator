import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../widgets/ads_roas_panel.dart';
import 'ads_report_reader.dart';

part 'ads_report_page.dart';

// ── Penghubung ke Sellulator (pengganti config/constants & common/dialogs) ──
/// Jenis keyboard apa adanya (Sellulator tidak memakai keypad kustom).
TextInputType omniKeyboardType(TextInputType t) => t;

/// Dialog info singkat bergaya iOS (ikon bertinta + judul + pesan + tombol OK).
Future<void> showOmniNotice(
  BuildContext context, {
  required String title,
  required String message,
  IconData icon = CupertinoIcons.info_circle,
  Color color = const Color(0xFF007AFF),
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => CupertinoAlertDialog(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 24, color: color),
          ),
          const SizedBox(height: 10),
          Text(title),
        ],
      ),
      content: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(message),
      ),
      actions: [
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

// Set false jika shell aplikasi sudah punya latar sendiri dan tidak ingin ditimpa.
const bool _kPaintBackground = true;

class AdsCalculatorModule extends StatefulWidget {
  const AdsCalculatorModule({
    super.key,
    this.showSectionSwitch = true,
    this.sectionController,
  });

  /// false = saklar Ads ROAS | Laporan Iklan tidak digambar di dalam modul
  /// (dipindah ke AppBar shell lewat [AdsSectionSwitch]).
  final bool showSectionSwitch;

  /// Penghubung tab utama (0 = Ads ROAS, 1 = Laporan Iklan) dengan
  /// [AdsSectionSwitch] di luar modul. Kalau null, modul memakai miliknya
  /// sendiri.
  final ValueNotifier<int>? sectionController;

  /// Lebar minimum (px) agar Ads ROAS & Laporan Iklan tampil berdampingan
  /// dalam satu halaman. Di bawah ini keduanya jadi dua tab. Shell bisa
  /// memakai angka ini untuk menyembunyikan [AdsSectionSwitch] di AppBar
  /// saat mode dua-panel aktif.
  static const double twoPaneMinWidth = 1100;

  /// true selama modul sedang menampilkan mode dua-panel. [AdsSectionSwitch]
  /// mendengarkan ini dan menyembunyikan dirinya sendiri (mis. yang dipasang
  /// di AppBar shell), karena kedua sisi sudah terlihat sekaligus.
  static final ValueNotifier<bool> twoPaneActive = ValueNotifier<bool>(false);

  @override
  State<AdsCalculatorModule> createState() => AdsCalculatorModuleState();
}

/// Saklar "Ads ROAS | Laporan Iklan" -- teks saja, gaya segmented iOS.
/// Bisa dipasang di mana saja (mis. title AppBar sejajar ikon menu) selama
/// [controller] yang sama diberikan ke [AdsCalculatorModule.sectionController].
class AdsSectionSwitch extends StatelessWidget {
  const AdsSectionSwitch(
      {super.key,
      required this.controller,
      this.compact = false,
      this.hanging = true});

  final ValueNotifier<int> controller;
  final bool compact;

  /// true (default) = gaya kapsul tipis senada trio tombol jendela
  /// (minimize/maximize/close) di AppBar: isi transparan halus, garis tepi
  /// tipis, sudut membulat penuh. false = pill iOS penuh (dipakai saat
  /// saklar digambar di dalam modul, bukan di AppBar).
  final bool hanging;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AdsCalculatorModule.twoPaneActive,
      builder: (context, twoPane, _) =>
          twoPane ? const SizedBox.shrink() : _buildSwitch(context),
    );
  }

  Widget _buildSwitch(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    const labels = <String>['Ads ROAS', 'Laporan Iklan'];
    // v-TabSenadaKontrolJendela: untuk mode AppBar (hanging) tinggi dalamnya
    // disamakan dengan tombol minimize/maximize/close (26/30) + padding 2
    // = kapsul 30/34, supaya sejajar dan sama tinggi dengan trio tombol
    // jendela di sisi kanan AppBar.
    final double h = hanging ? (compact ? 26 : 30) : (compact ? 30 : 36);

    return ValueListenableBuilder<int>(
      valueListenable: controller,
      builder: (context, section, _) {
        // v-TabSenadaKontrolJendela (permintaan user): mode AppBar (hanging)
        // sekarang berbentuk KAPSUL penuh senada trio tombol jendela di
        // kanan (lihat _OmniWindowControlButtons di dashboard_windows.dart):
        // isi sangat tipis (alpha 0.05) + garis tepi halus (alpha 0.09) +
        // sudut membulat penuh, tidak lagi "menggantung" dari tepi atas.
        // Penanda tab aktif (thumb) juga kapsul. Mode non-AppBar tetap pill
        // iOS seperti semula.
        final Color fg = ios.label;
        final BorderRadius capsuleRadius = BorderRadius.circular((h + 4) / 2);
        final BorderRadius thumbCapsule = BorderRadius.circular(h / 2);
        return Container(
          padding: const EdgeInsets.all(2),
          decoration: hanging
              ? BoxDecoration(
                  color: fg.withValues(alpha: 0.05),
                  borderRadius: capsuleRadius,
                  border: Border.all(
                      color: fg.withValues(alpha: 0.09), width: 1),
                )
              : _sq(ios.segTrack, 10),
          child: SizedBox(
            height: h,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedAlign(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment(section == 0 ? -1.0 : 1.0, 0),
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1.0,
                    child: Container(
                      decoration: hanging
                          ? BoxDecoration(
                              color: ios.segThumb,
                              borderRadius: thumbCapsule,
                              boxShadow: const [
                                BoxShadow(
                                    color: Color(0x24000000),
                                    blurRadius: 4,
                                    offset: Offset(0, 1.5)),
                              ],
                            )
                          : _sq(ios.segThumb, 8, shadows: const [
                              BoxShadow(
                                  color: Color(0x24000000),
                                  blurRadius: 4,
                                  offset: Offset(0, 1.5)),
                            ]),
                    ),
                  ),
                ),
                Row(
                  children: List<Widget>.generate(2, (int i) {
                    final bool active = section == i;
                    return Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (controller.value != i) {
                            unawaited(HapticFeedback.selectionClick());
                            controller.value = i;
                          }
                        },
                        child: Center(
                          child: OmniText(ot(labels[i]),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _ts(
                                  compact ? 13 : 14,
                                  active ? FontWeight.w600 : FontWeight.w500,
                                  active ? ios.label : ios.label2)),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}


/// Modul Ads = panel [AdsRoasPanel] (tab Ads ROAS di modul Satuan) yang
/// dipakai ulang apa adanya. Bedanya cuma sumber datanya:
///   - di modul Satuan: modal, harga jual & biaya admin OTOMATIS dari hasil
///     kalkulasi Satuan;
///   - di sini: ketiganya diisi MANUAL lewat kartu "Data Produk" di atas
///     panel, lalu diteruskan ke [AdsRoasPanel].
/// Seluruh rumus (BEP, ROAS Aman, ROAS Ideal, simulasi budget) tinggal di
/// ads_roas.dart supaya hanya ada satu sumber kebenaran.
class AdsCalculatorModuleState extends State<AdsCalculatorModule> {
  final TextEditingController inModal = TextEditingController();
  final TextEditingController inHargaJual = TextEditingController();
  final TextEditingController inBiayaAdmin = TextEditingController();

  // Satuan Biaya Admin: true = nominal Rp, false = persen (%) dari harga jual.
  bool _adminIsRp = true;

  // Menu utama modul Ads: 0 = Ads ROAS, 1 = Laporan Iklan (Excel/CSV Seller
  // Centre).
  late final ValueNotifier<int> _sectionCtl;
  late final bool _ownsSectionCtl;
  int get _adsSection => _sectionCtl.value;

  @override
  void initState() {
    super.initState();
    _ownsSectionCtl = widget.sectionController == null;
    _sectionCtl = widget.sectionController ?? ValueNotifier<int>(0);
    _sectionCtl.addListener(_onSectionChanged);
    // v-AutoSimpan: pulihkan isian terakhir (data tidak hilang saat pindah
    // modul atau menutup aplikasi). Dilakukan sebelum listener dipasang.
    _restoreInputs();
    if (!AdsPersist.loaded) {
      AdsPersist.ensureLoaded().then((_) {
        if (!mounted) return;
        if (inModal.text.isEmpty &&
            inHargaJual.text.isEmpty &&
            inBiayaAdmin.text.isEmpty) {
          _adminIsRp = true;
          _restoreInputs();
          setState(() {});
        }
      });
    }
    inModal.addListener(_onInputChanged);
    inHargaJual.addListener(_onInputChanged);
    inBiayaAdmin.addListener(_onInputChanged);
  }

  void _publishTwoPane(bool v) {
    if (AdsCalculatorModule.twoPaneActive.value == v) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AdsCalculatorModule.twoPaneActive.value = v;
    });
  }

  @override
  void dispose() {
    if (AdsCalculatorModule.twoPaneActive.value) {
      scheduleMicrotask(() => AdsCalculatorModule.twoPaneActive.value = false);
    }
    inModal.removeListener(_onInputChanged);
    inHargaJual.removeListener(_onInputChanged);
    inBiayaAdmin.removeListener(_onInputChanged);
    unawaited(AdsPersist.flushNow());
    inModal.dispose();
    inHargaJual.dispose();
    inBiayaAdmin.dispose();
    _sectionCtl.removeListener(_onSectionChanged);
    if (_ownsSectionCtl) _sectionCtl.dispose();
    super.dispose();
  }

  void _onSectionChanged() {
    if (mounted) setState(() {});
  }

  void _onInputChanged() {
    _saveInputs();
    if (mounted) setState(() {});
  }

  // --- v-AutoSimpan: data produk -----------------------------------------
  static const String _persistKey = 'module';

  void _saveInputs() {
    AdsPersist.write(
      _persistKey,
      jsonEncode(<String, Object>{
        'modal': inModal.text,
        'harga': inHargaJual.text,
        'admin': inBiayaAdmin.text,
        'adminRp': _adminIsRp,
      }),
    );
  }

  void _restoreInputs() {
    final String? raw = AdsPersist.read(_persistKey);
    if (raw == null) return;
    try {
      final Map<String, dynamic> m = jsonDecode(raw) as Map<String, dynamic>;
      _adminIsRp = (m['adminRp'] as bool?) ?? true;
      inModal.text = (m['modal'] as String?) ?? '';
      inHargaJual.text = (m['harga'] as String?) ?? '';
      inBiayaAdmin.text = (m['admin'] as String?) ?? '';
    } catch (_) {}
  }

  // --- Biaya Admin: mode Rp / % -------------------------------------------
  double _adminPct() {
    final double v =
        double.tryParse(inBiayaAdmin.text.replaceAll(',', '.')) ?? 0.0;
    return v.clamp(0.0, 100.0).toDouble();
  }

  /// Biaya admin dalam Rupiah, apa pun satuan yang dipilih.
  double _adminRp() {
    if (_adminIsRp) return _readRupiah(inBiayaAdmin);
    return _readRupiah(inHargaJual) * _adminPct() / 100.0;
  }

  String _fmtPct(double v) => v
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  /// Ganti satuan. Nilai yang sudah diketik ikut dikonversi memakai harga
  /// jual; kalau harga jual masih kosong, kolom dikosongkan.
  void _setAdminMode(bool rp) {
    if (rp == _adminIsRp) return;
    final double price = _readRupiah(inHargaJual);
    String text = '';
    if (inBiayaAdmin.text.isNotEmpty && price > 0) {
      text = rp
          ? _adsInt((price * _adminPct() / 100.0).round()) // % -> Rp
          : _fmtPct(_readRupiah(inBiayaAdmin) / price * 100.0); // Rp -> %
    }
    setState(() => _adminIsRp = rp);
    inBiayaAdmin.text = text; // listener ikut menyimpan
    _saveInputs();
  }

  double _readRupiah(TextEditingController c) {
    final String clean = c.text.replaceAll(RegExp(r'[^0-9]'), '');
    return clean.isEmpty ? 0.0 : double.tryParse(clean) ?? 0.0;
  }

  void _fillDemo() {
    // Skenario produk harian (harga terjangkau) -- angka sama dengan contoh
    // lama modul Ads.
    setState(() => _adminIsRp = true);
    inModal.text = '13.000';
    inHargaJual.text = '25.000';
    inBiayaAdmin.text = '3.000';
    _saveInputs();
  }

  void _resetInputs() {
    inModal.clear();
    inHargaJual.clear();
    inBiayaAdmin.clear();
    setState(() => _adminIsRp = true);
    _saveInputs();
  }

  List<Widget> _inputFields() => <Widget>[
        _IosField(
          label: 'Modal (HPP)',
          prefix: 'Rp',
          controller: inModal,
          hint: '60.000',
          keyboardType: omniKeyboardType(TextInputType.number),
          inputFormatters: <TextInputFormatter>[_AdsRupiahFormatter()],
        ),
        _IosField(
          label: 'Harga Jual',
          prefix: 'Rp',
          controller: inHargaJual,
          hint: '100.000',
          keyboardType: omniKeyboardType(TextInputType.number),
          inputFormatters: <TextInputFormatter>[_AdsRupiahFormatter()],
        ),
        _IosField(
          label: 'Biaya Admin',
          labelTrailing:
              _AdsUnitToggle(isRp: _adminIsRp, onChanged: _setAdminMode),
          prefix: _adminIsRp ? 'Rp' : null,
          suffix: _adminIsRp ? null : '%',
          controller: inBiayaAdmin,
          hint: _adminIsRp ? '10.000' : '10',
          keyboardType: omniKeyboardType(_adminIsRp
              ? TextInputType.number
              : const TextInputType.numberWithOptions(decimal: true)),
          inputFormatters: _adminIsRp
              ? <TextInputFormatter>[_AdsRupiahFormatter()]
              : <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
        ),
      ];

  Widget _demoButton() => _IosTintButton(
      text: 'Contoh',
      icon: Icons.auto_awesome_rounded,
      kind: _ToneKind.blue,
      onTap: _fillDemo);

  Widget _resetButton() => _IosTintButton(
      text: 'Reset',
      icon: CupertinoIcons.arrow_counterclockwise,
      kind: _ToneKind.red,
      onTap: _resetInputs);

  Widget _buildInputCard({bool compact = false, double scale = 1.0}) {
    final _Ios ios = _Ios.of(context);
    if (compact) {
      // Layar lebar (Windows): header di atas, tiga isian + tombol sejajar
      // di bawahnya.
      final List<Widget> f = _inputFields();
      return _IosCard(
        padding: EdgeInsets.fromLTRB(16, 12 * scale, 16, 14 * scale),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const _IosIconTile(
                  icon: CupertinoIcons.cube_box,
                  kind: _ToneKind.blue,
                  size: 30),
              const SizedBox(width: 10),
              OmniText(ot('Data Produk'),
                  style: _ts(15, FontWeight.w700, ios.label)),
              const SizedBox(width: 8),
              Flexible(
                child: OmniText(ot('Isi manual modal, harga jual & biaya admin'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _ts(12.5, FontWeight.w500, ios.label2)),
              ),
            ]),
            SizedBox(height: 10 * scale),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: f[0]),
                const SizedBox(width: 12),
                Expanded(child: f[1]),
                const SizedBox(width: 12),
                Expanded(child: f[2]),
                const SizedBox(width: 12),
                SizedBox(width: 108 * scale, child: _demoButton()),
                const SizedBox(width: 8),
                SizedBox(width: 108 * scale, child: _resetButton()),
              ],
            ),
          ],
        ),
      );
    }
    return _IosCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _IosSectionHeader(
            icon: CupertinoIcons.cube_box,
            kind: _ToneKind.blue,
            title: 'Data Produk',
            subtitle:
                'Isi manual modal, harga jual, dan biaya admin per produk.',
          ),
          const SizedBox(height: 16),
          _IosGrid(
              minItemWidth: 130, maxColumns: 3, children: _inputFields()),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: _demoButton()),
            const SizedBox(width: 8),
            Expanded(child: _resetButton()),
          ]),
        ],
      ),
    );
  }

  // Kunci global supaya state panel ROAS & laporan (angka yang diketik,
  // file yang sudah dimuat) tidak hilang saat jendela dilebarkan/dikecilkan
  // dan susunan berpindah antara dua-panel <-> tab.
  final GlobalKey _roasKey = GlobalKey();
  final GlobalKey _reportKey = GlobalKey();

  Widget _buildRoasPane(BuildContext ctx, {required bool twoPane}) {
    final _Ios ios = _Ios.of(ctx);
    return SafeArea(
      top: false,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool wide = constraints.maxWidth >= 900;
          // HP direbahkan: panel memakai font/padding versi landscape.
          final bool landscape =
              MediaQuery.orientationOf(context) == Orientation.landscape &&
                  !wide &&
                  !twoPane;
          final double keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
          final double dockBottomRoom =
              wide ? 24 : (keyboardBottom > 0 ? keyboardBottom + 28 : 108);
          final double side =
              wide ? 12 : (constraints.maxWidth < 420 ? 12 : 16);
          // Layar lebar: font/isian diperbesar mengikuti tinggi panel supaya
          // ruang kosong di bawah terisi (textScaler, tetap tajam).
          final double scale = (wide && constraints.maxHeight.isFinite)
              ? (constraints.maxHeight / 850).clamp(1.0, 1.15).toDouble()
              : 1.0;

          final Widget scroll = SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
                side, wide ? 10 * scale : 10, side, dockBottomRoom),
            child: Center(
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(maxWidth: wide ? double.infinity : 680),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildInputCard(
                        compact: constraints.maxWidth >= 760, scale: scale),
                    SizedBox(height: wide ? 12 * scale : 14),
                    AdsRoasPanel(
                      key: _roasKey,
                      modal: _readRupiah(inModal),
                      price: _readRupiah(inHargaJual),
                      totalPlatformFee: _adminRp(),
                      persistKey: 'roas',
                      brandColor: ios.tone(_ToneKind.orange, raw: true).accent,
                      landscape: landscape,
                      // Layar lebar: dua kartu sama tinggi sampai dasar
                      // (24 jarak bawah panel + 24 padding gulir).
                      fillViewport: wide,
                      fillBottomReserve: 48,
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          );
          if (scale == 1.0) return scroll;
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(
                  MediaQuery.textScalerOf(context).scale(1.0) * scale),
            ),
            child: scroll,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);

    final Widget body = LayoutBuilder(builder: (context, c) {
      // Jendela lebar (Windows/tablet landscape): Ads ROAS dan Laporan Iklan
      // tampil BERDAMPINGAN dalam satu halaman, masing-masing bisa digulir
      // sendiri. Lebih sempit: dua tab seperti sebelumnya.
      final bool twoPane = c.maxWidth >= AdsCalculatorModule.twoPaneMinWidth;
      _publishTwoPane(twoPane);
      final bool wide = c.maxWidth >= 900;
      final bool shortScreen = c.maxHeight.isFinite && c.maxHeight < 480;

      final Widget main;
      if (twoPane) {
        main = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 11, child: _buildRoasPane(context, twoPane: true)),
            Container(width: 0.5, color: ios.sep),
            Expanded(
              flex: 9,
              child: LayoutBuilder(builder: (ctx, bc) {
                // Sama seperti panel kiri: isi diperbesar mengikuti tinggi.
                final double rs = bc.maxHeight.isFinite
                    ? (bc.maxHeight / 1000).clamp(1.0, 1.05).toDouble()
                    : 1.0;
                return MediaQuery(
                  data: MediaQuery.of(ctx).copyWith(
                    textScaler: TextScaler.linear(
                        MediaQuery.textScalerOf(ctx).scale(1.0) * rs),
                  ),
                  child: _AdsReportPage(key: _reportKey),
                );
              }),
            ),
          ],
        );
      } else {
        // IndexedStack menjaga panel ROAS DAN laporan tetap hidup (data yang
        // sudah dimuat tidak hilang saat pindah tab).
        main = IndexedStack(
          index: _adsSection,
          children: [
            _buildRoasPane(context, twoPane: false),
            // v-LaporanMandiri: tab Laporan Iklan berdiri sendiri.
            _AdsReportPage(key: _reportKey),
          ],
        );
      }

      final Widget content = Column(
        children: [
          if (widget.showSectionSwitch && !twoPane)
            Padding(
              padding: EdgeInsets.fromLTRB(
                  wide ? 24 : 16, shortScreen ? 6 : 10, wide ? 24 : 16, 4),
              child: Align(
                alignment: wide ? Alignment.centerLeft : Alignment.center,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 340 : 680),
                  child: AdsSectionSwitch(
                      controller: _sectionCtl,
                      compact: wide || shortScreen,
                      hanging: false),
                ),
              ),
            ),
          Expanded(child: main),
        ],
      );
      // Column+Expanded butuh tinggi pasti; kalau induk memberi tinggi
      // tak terbatas, pakai tinggi layar.
      return c.maxHeight.isFinite
          ? content
          : SizedBox(height: MediaQuery.sizeOf(context).height, child: content);
    });
    return _kPaintBackground ? ColoredBox(color: ios.bg, child: body) : body;
  }
}

// ═══════════════════════════════════════════════════════════════════════
//  iOS DESIGN SYSTEM (privat untuk file ini)
//  Palet mengikuti iOS system colors + grouped background. Warna TEKS
//  memakai varian "accessible" (lebih gelap di mode terang, lebih terang
//  di mode gelap) supaya kontras >= 4.5:1 -- tidak ada lagi angka hijau
//  di atas gradient ungu atau teks abu-abu samar.
// ═══════════════════════════════════════════════════════════════════════

enum _ToneKind { neutral, blue, green, red, orange, indigo, teal, purple }

class _IosTone {
  const _IosTone(this.accent, this.text, this.tint);
  final Color accent; // isi ikon / lingkaran
  final Color text; // teks di atas tint (kontras tinggi)
  final Color tint; // latar lembut
}

class _Ios {
  const _Ios(this.dark);
  final bool dark;

  factory _Ios.of(BuildContext context) => _Ios(omniIsDark(context));

  Color get bg => dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
  Color get card => dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
  Color get field => dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);
  Color get track => dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
  Color get label => dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  Color get label2 => dark ? const Color(0xFFAEAEB2) : const Color(0xFF5C5C61);
  Color get label3 => const Color(0xFF8E8E93);
  Color get sep => dark ? const Color(0xFF3A3A3C) : const Color(0xFFD9D9DE);
  Color get hairline =>
      dark ? const Color(0x1FFFFFFF) : const Color(0x10000000);
  Color get blue => dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
  Color get segTrack =>
      dark ? const Color(0x3D767680) : const Color(0x1F767680);
  Color get segThumb =>
      dark ? const Color(0xFF636366) : const Color(0xFFFFFFFF);

  /// Warna ikon versi soft (pastel, sedikit didesaturasi) -- tidak ngejreng.
  Color softIcon(_ToneKind k) => Color.lerp(tone(k, raw: true).accent,
      const Color(0xFF8E8E93), dark ? 0.15 : 0.22)!;

  _IosTone tone(_ToneKind kind, {bool raw = false}) {
    // Palet sengaja diringkas: indigo/teal/purple dilebur ke biru sistem
    // supaya layar tidak ramai. Hijau/merah/oranye tetap dipakai HANYA
    // untuk makna (untung / rugi / waspada).
    // [raw]=true dipakai khusus ikon: warna asli tetap ada tapi versi soft.
    final _ToneKind k = (!raw &&
            (kind == _ToneKind.indigo ||
                kind == _ToneKind.teal ||
                kind == _ToneKind.purple))
        ? _ToneKind.blue
        : kind;
    if (dark) {
      switch (k) {
        case _ToneKind.blue:
          return const _IosTone(
              Color(0xFF0A84FF), Color(0xFF64B0FF), Color(0x290A84FF));
        case _ToneKind.green:
          return const _IosTone(
              Color(0xFF30D158), Color(0xFF5DE07F), Color(0x2930D158));
        case _ToneKind.red:
          return const _IosTone(
              Color(0xFFFF453A), Color(0xFFFF8078), Color(0x29FF453A));
        case _ToneKind.orange:
          return const _IosTone(
              Color(0xFFFF9F0A), Color(0xFFFFB340), Color(0x29FF9F0A));
        case _ToneKind.indigo:
          return const _IosTone(
              Color(0xFF5E5CE6), Color(0xFFA5A3FF), Color(0x335E5CE6));
        case _ToneKind.teal:
          return const _IosTone(
              Color(0xFF64D2FF), Color(0xFF7BD8FF), Color(0x2664D2FF));
        case _ToneKind.purple:
          return const _IosTone(
              Color(0xFFBF5AF2), Color(0xFFD892F8), Color(0x29BF5AF2));
        case _ToneKind.neutral:
          return const _IosTone(
              Color(0xFF98989D), Color(0xFFD1D1D6), Color(0x3D787880));
      }
    }
    switch (k) {
      case _ToneKind.blue:
        return const _IosTone(
            Color(0xFF007AFF), Color(0xFF0060CC), Color(0x1F007AFF));
      case _ToneKind.green:
        return const _IosTone(
            Color(0xFF34C759), Color(0xFF177A31), Color(0x1F34C759));
      case _ToneKind.red:
        return const _IosTone(
            Color(0xFFFF3B30), Color(0xFFBF2017), Color(0x1AFF3B30));
      case _ToneKind.orange:
        return const _IosTone(
            Color(0xFFFF9500), Color(0xFF8F4700), Color(0x1FFF9500));
      case _ToneKind.indigo:
        return const _IosTone(
            Color(0xFF5856D6), Color(0xFF3F3DB0), Color(0x1A5856D6));
      case _ToneKind.teal:
        return const _IosTone(
            Color(0xFF32ADE6), Color(0xFF0A6790), Color(0x1A32ADE6));
      case _ToneKind.purple:
        return const _IosTone(
            Color(0xFFAF52DE), Color(0xFF8034A8), Color(0x1AAF52DE));
      case _ToneKind.neutral:
        return const _IosTone(
            Color(0xFF8E8E93), Color(0xFF3C3C43), Color(0x1F787880));
    }
  }
}

double _ico(BuildContext c, double v) =>
    v * MediaQuery.textScalerOf(c).scale(1.0).clamp(0.85, 1.6).toDouble();

TextStyle _ts(double size, FontWeight weight, Color color,
    {double? height, double letterSpacing = 0, bool tabular = false}) {
  return TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
    // Tracking ala SF Pro: makin besar font, makin rapat.
    letterSpacing: letterSpacing != 0
        ? letterSpacing
        : (size >= 28
            ? -0.6
            : size >= 22
                ? -0.45
                : size >= 17
                    ? -0.28
                    : size >= 14
                        ? -0.1
                        : 0.0),
    fontFeatures: tabular
        ? const <ui.FontFeature>[ui.FontFeature.tabularFigures()]
        : null,
  );
}

// Sudut "continuous" (squircle) ala iOS. Radius dikali ~1.9 supaya
// terlihat setara dengan BorderRadius.circular(r) biasa.
ShapeBorder _sqBorder(double r, {BorderSide side = BorderSide.none}) =>
    ContinuousRectangleBorder(
        borderRadius: BorderRadius.circular(r * 1.9), side: side);

ShapeDecoration _sq(Color color, double r,
        {BorderSide side = BorderSide.none, List<BoxShadow>? shadows}) =>
    ShapeDecoration(
        color: color, shape: _sqBorder(r, side: side), shadows: shadows);

// ── Tooltip ringkas ───────────────────────────────────────────────────
// Satu peta label -> penjelasan SINGKAT (1 kalimat). Label yang tidak ada
// di peta tidak diberi tooltip. Desktop: muncul saat kursor diam di label.
// HP: ketuk label (atau tahan lama untuk yang ada di dalam kartu yang bisa
// diketuk).
const Map<String, String> _kAdsTips = <String, String>{
  'Harga Jual': 'Harga produk yang dibayar pembeli.',
  'Harga jual': 'Harga produk yang dibayar pembeli.',
  'Profit Normal': 'Untung bersih per produk terjual, sebelum biaya iklan.',
  'Target Sisa Profit':
      'Untung per produk yang ingin tetap kamu simpan setelah biaya iklan.',
  'Biaya Admin':
      'Potongan marketplace per order: komisi, layanan, dan program.',
  'Budget Iklan': 'Dana iklan yang dipakai per hari.',
  'Budget': 'Dana iklan pada skala ini.',
  'Target ROAS': 'Omset yang dituju per Rp1 biaya iklan. 5x = Rp5 per Rp1.',
  'Biaya Iklan': 'Uang yang sudah terpakai untuk iklan.',
  'Omset Iklan': 'Penjualan yang datang dari iklan.',
  'Omset': 'Perkiraan omset pada budget ini.',
  'Omzet': 'Penjualan dari iklan ini.',
  'Biaya': 'Biaya iklan produk ini.',
  'Impresi': 'Berapa kali iklan tampil.',
  'Klik': 'Berapa kali iklan diklik.',
  'Order': 'Jumlah pesanan dari iklan.',
  'Modal (HPP)': 'Harga pokok: biaya beli atau produksi per unit.',
  'Biaya lain (opsional)': 'Packing, ongkir yang kamu tanggung, dll per produk.',
  'Biaya lain': 'Packing, ongkir yang kamu tanggung, dll per produk.',
  'Fee marketplace': 'Potongan marketplace: admin, layanan, dan program.',
  'Margin kotor': 'Harga jual dikurangi modal, fee, dan biaya lain.',
  'Break-even ROAS': 'ROAS minimum agar iklan tidak rugi.',
  'Break-even ROAS kamu': 'ROAS minimum agar iklan tidak rugi.',
  'Batas Rugi / BEP': 'ROAS minimum agar iklan tidak rugi.',
  'Batas aman': 'ROAS minimum agar tidak rugi (BEP).',
  'Saran Target ROAS': 'ROAS yang perlu dicapai agar sisa profit sesuai target.',
  'Target Omset': 'Budget × Target ROAS.',
  'Estimasi Order': 'Target omset dibagi harga jual.',
  'ROAS Aktual': 'Omset iklan dibagi biaya iklan, dari data yang kamu isi.',
  'ROAS': 'Omset iklan dibagi biaya iklan.',
  'Laba Bersih': 'Untung setelah dikurangi biaya iklan.',
  'CTR': 'Persen tayangan yang diklik.',
  'CIR / ACOS': 'Biaya iklan dibanding omset. Makin kecil makin aman.',
  'ACOS': 'Biaya iklan dibanding omset. Makin kecil makin aman.',
  'CPA': 'Biaya iklan untuk satu order.',
  'CR': 'Persen klik yang jadi order.',
  'Konversi': 'Persen klik yang jadi order.',
  'CPC': 'Biaya rata-rata per satu klik.',
  'Nilai/Order': 'Rata-rata omset per order.',
  'Batas CPA': 'Biaya per order maksimal agar masih untung.',
  'Sisa Laba / Order': 'Profit per order dikurangi CPA aktual.',
  'Total Biaya': 'Biaya dari semua iklan.',
  'Total Omzet Iklan': 'Penjualan dari semua iklan.',
  'Estimasi Laba Bersih': 'Order × profit per produk, dikurangi biaya iklan.',
  'Skala': 'Kelipatan dari budget sekarang.',
  'Est. Laba': 'Perkiraan untung jika ROAS tetap.',
};

String? _adsTipFor(String label) {
  final String? exact = _kAdsTips[label];
  if (exact != null) return exact;
  if (label.startsWith('Fee marketplace')) return _kAdsTips['Fee marketplace'];
  return null;
}

class _IosTip extends StatelessWidget {
  const _IosTip({
    required this.label,
    required this.child,
    this.tap = true,
    this.anchorKey,
  });

  final String label;
  final Widget child;

  /// false = di HP hanya muncul lewat tekan-tahan (untuk label di dalam
  /// kartu yang juga bereaksi terhadap ketukan).
  final bool tap;

  /// Kalau diisi, ujung lancip popover menunjuk widget ber-key ini (mis.
  /// ikon ⓘ), bukan seluruh [child].
  final GlobalKey? anchorKey;

  @override
  Widget build(BuildContext context) {
    final String? msg = _adsTipFor(label);
    if (msg == null) return child;
    return _IosPopover(
      title: ot(label),
      message: ot(msg),
      tap: tap,
      anchorKey: anchorKey,
      child: child,
    );
  }
}

bool _adsIsWindows() {
  if (kIsWeb) return false;
  try {
    return Platform.isWindows;
  } catch (_) {
    return false;
  }
}

// ── Popover iOS (kartu kaca + ujung lancip menempel di ikon) ──────────
// Windows: muncul saat mouse menyentuh target (hover), hilang saat mouse
// pergi; klik = kunci/tutup. Platform lain: ketuk (atau tekan-tahan kalau
// [tap] false) untuk membuka, ketuk di luar untuk menutup.
class _IosPopover extends StatefulWidget {
  const _IosPopover({
    super.key,
    required this.child,
    this.title,
    this.message,
    this.contentBuilder,
    this.maxWidth = 240,
    this.maxHeight,
    this.tap = true,
    this.preferAbove = true,
    this.anchorKey,
  });

  final Widget child;
  final String? title;
  final String? message;
  final Widget Function(BuildContext context, VoidCallback close)?
      contentBuilder;
  final double maxWidth;
  final double? maxHeight;
  final bool tap;
  final bool preferAbove;
  final GlobalKey? anchorKey;

  @override
  State<_IosPopover> createState() => _IosPopoverState();
}

class _IosPopoverState extends State<_IosPopover> with WidgetsBindingObserver {
  final GlobalKey _selfKey = GlobalKey();
  OverlayEntry? _entry;
  OverlayState? _overlay;
  Timer? _openTimer;
  Timer? _closeTimer;
  Timer? _autoTimer;
  bool _pinned = false;

  bool get _hover => _adsIsWindows();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeMetrics() => _close();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _close();
    super.dispose();
  }

  void toggle() {
    if (_entry != null) {
      if (_hover && !_pinned) {
        _pinned = true;
        _entry!.markNeedsBuild();
      } else {
        _close();
      }
    } else {
      _pinned = true;
      _show();
    }
  }

  void _show() {
    if (_entry != null || !mounted) return;
    _overlay = Overlay.of(context, rootOverlay: true);
    _entry = OverlayEntry(builder: _buildLayer);
    _overlay!.insert(_entry!);
    _autoTimer?.cancel();
    if (!_hover && widget.contentBuilder == null) {
      _autoTimer = Timer(const Duration(seconds: 4), _close);
    }
  }

  void _close() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    _autoTimer?.cancel();
    _pinned = false;
    final OverlayEntry? e = _entry;
    _entry = null;
    if (e != null) {
      e.remove();
      e.dispose();
    }
  }

  void _scheduleClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 160), () {
      if (!_pinned) _close();
    });
  }

  Widget _buildLayer(BuildContext ctx) {
    final RenderObject? ro =
        (widget.anchorKey ?? _selfKey).currentContext?.findRenderObject();
    final RenderBox? ob = _overlay?.context.findRenderObject() as RenderBox?;
    if (ro is! RenderBox || !ro.attached || ob == null || !ob.attached) {
      return const SizedBox.shrink();
    }
    final Rect target =
        ob.globalToLocal(ro.localToGlobal(Offset.zero)) & ro.size;
    final _Ios ios = _Ios.of(ctx);
    final Color glass = ios.dark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.80)
        : Colors.white.withValues(alpha: 0.82);

    return Positioned.fill(
      child: LayoutBuilder(builder: (c, cons) {
        const double arrowH = 8;
        const double gap = 3;
        const double margin = 12;
        const double radius = 14;
        final Size screen = cons.biggest;
        final double w = math.min(widget.maxWidth, screen.width - margin * 2);
        final double spaceAbove = target.top - margin - gap;
        final double spaceBelow = screen.height - target.bottom - margin - gap;
        final double need = (widget.maxHeight ?? 90) + arrowH;
        final bool above = widget.preferAbove
            ? (spaceAbove >= need || spaceAbove >= spaceBelow)
            : !(spaceBelow >= need || spaceBelow >= spaceAbove);
        final double avail = (above ? spaceAbove : spaceBelow) - arrowH;
        final double left = (target.center.dx - w / 2)
            .clamp(margin, math.max(margin, screen.width - margin - w))
            .toDouble();
        final double arrowX = (target.center.dx - left)
            .clamp(radius + 8, math.max(radius + 8, w - radius - 8))
            .toDouble();

        final Widget inner = widget.contentBuilder != null
            ? widget.contentBuilder!(ctx, _close)
            : Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.title != null) ...[
                      OmniText(widget.title!,
                          style: _ts(13, FontWeight.w700, ios.label)),
                      const SizedBox(height: 3),
                    ],
                    if (widget.message != null)
                      OmniText(widget.message!,
                          style: _ts(12.5, FontWeight.w400, ios.label2,
                              height: 1.35)),
                  ],
                ),
              );

        final _PopoverClipper clipper =
            _PopoverClipper(above: above, arrowX: arrowX, arrowH: arrowH, r: radius);

        Widget pop = PhysicalShape(
          clipper: clipper,
          color: Colors.transparent,
          shadowColor: Colors.black,
          elevation: 12,
          child: ClipPath(
            clipper: clipper,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: CustomPaint(
                foregroundPainter: _PopoverBorderPainter(
                    clipper: clipper, color: ios.hairline),
                child: Container(
                  color: glass,
                  padding: EdgeInsets.only(
                      top: above ? 0 : arrowH, bottom: above ? arrowH : 0),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxHeight: math.max(60.0, math.min(
                              widget.maxHeight ?? double.infinity, avail))),
                      child: inner,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        pop = TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          builder: (context, v, child) => Opacity(
            opacity: v,
            child: Transform.scale(
              scale: 0.94 + 0.06 * v,
              alignment: Alignment((arrowX / w) * 2 - 1, above ? 1 : -1),
              child: child,
            ),
          ),
          child: pop,
        );

        return Stack(
          children: [
            if (_pinned || !_hover)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: const SizedBox.expand(),
                ),
              ),
            Positioned(
              left: left,
              width: w,
              top: above ? null : target.bottom + gap,
              bottom: above ? screen.height - target.top + gap : null,
              child: MouseRegion(
                onEnter: (_) => _closeTimer?.cancel(),
                onExit: (_) {
                  if (_hover && !_pinned) _scheduleClose();
                },
                child: pop,
              ),
            ),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body = KeyedSubtree(key: _selfKey, child: widget.child);
    if (_hover) {
      return MouseRegion(
        onEnter: (_) {
          _closeTimer?.cancel();
          _openTimer?.cancel();
          _openTimer = Timer(const Duration(milliseconds: 220), _show);
        },
        onExit: (_) {
          _openTimer?.cancel();
          if (!_pinned) _scheduleClose();
        },
        child: widget.contentBuilder != null || !widget.tap
            ? body
            : GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: toggle,
                child: body),
      );
    }
    if (widget.contentBuilder != null) return body;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.tap ? toggle : null,
      onLongPress: widget.tap ? null : toggle,
      child: body,
    );
  }
}

// Bentuk popover: persegi membulat + segitiga lancip (arrow) di sisi
// atas/bawah, dipakai untuk clip, bayangan, dan garis tepi sekaligus.
class _PopoverClipper extends CustomClipper<Path> {
  const _PopoverClipper({
    required this.above,
    required this.arrowX,
    required this.arrowH,
    required this.r,
  });

  final bool above;
  final double arrowX;
  final double arrowH;
  final double r;

  @override
  Path getClip(Size size) {
    const double aw = 9;
    final double top = above ? 0 : arrowH;
    final double bottom = above ? size.height - arrowH : size.height;
    final Path body = Path()
      ..addRRect(RRect.fromLTRBR(0, top, size.width, bottom, Radius.circular(r)));
    final Path tri = Path();
    if (above) {
      tri
        ..moveTo(arrowX - aw, bottom - 0.5)
        ..lineTo(arrowX, size.height)
        ..lineTo(arrowX + aw, bottom - 0.5)
        ..close();
    } else {
      tri
        ..moveTo(arrowX - aw, top + 0.5)
        ..lineTo(arrowX, 0)
        ..lineTo(arrowX + aw, top + 0.5)
        ..close();
    }
    return Path.combine(PathOperation.union, body, tri);
  }

  @override
  bool shouldReclip(covariant _PopoverClipper old) =>
      old.above != above ||
      old.arrowX != arrowX ||
      old.arrowH != arrowH ||
      old.r != r;
}

class _PopoverBorderPainter extends CustomPainter {
  const _PopoverBorderPainter({required this.clipper, required this.color});

  final _PopoverClipper clipper;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
        clipper.getClip(size),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = color);
  }

  @override
  bool shouldRepaint(covariant _PopoverBorderPainter old) =>
      old.color != color || old.clipper.shouldReclip(clipper);
}

// ── Interaksi ─────────────────────────────────────────────────────────
class _IosPressable extends StatefulWidget {
  const _IosPressable({
    required this.onTap,
    required this.child,
    this.pressedScale = 0.97,
  });

  final VoidCallback? onTap;
  final Widget child;
  final double pressedScale;

  @override
  State<_IosPressable> createState() => _IosPressableState();
}

class _IosPressableState extends State<_IosPressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor:
          widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap == null
            ? null
            : () {
                unawaited(HapticFeedback.selectionClick());
                widget.onTap!();
              },
        child: AnimatedScale(
          scale: _down ? widget.pressedScale : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _down ? 0.72 : 1.0,
            duration: const Duration(milliseconds: 110),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

// ── Kartu & header ────────────────────────────────────────────────────
class _IosCard extends StatelessWidget {
  const _IosCard({
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Container(
      padding: padding,
      decoration: _sq(
        ios.card,
        24,
        side: BorderSide(color: ios.hairline, width: 0.5),
        shadows: ios.dark
            ? null
            : const [
                BoxShadow(
                    color: Color(0x0D000000),
                    blurRadius: 28,
                    offset: Offset(0, 10)),
                BoxShadow(
                    color: Color(0x0A000000),
                    blurRadius: 3,
                    offset: Offset(0, 1)),
              ],
      ),
      child: child,
    );
  }
}

class _IosIconTile extends StatelessWidget {
  const _IosIconTile({required this.icon, required this.kind, this.size = 32});

  final IconData icon;
  final _ToneKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Gaya "glass" ala iOS 26: kaca tembus pandang bertint lembut
    // (gradasi tipis + garis tepi halus), ikon berwarna pastel.
    final _Ios ios = _Ios.of(context);
    final _IosTone t = ios.tone(kind, raw: true);
    final double sz = _ico(context, size);
    return Container(
      width: sz,
      height: sz,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            t.accent.withValues(alpha: ios.dark ? 0.32 : 0.22),
            t.accent.withValues(alpha: ios.dark ? 0.14 : 0.08),
          ],
        ),
        shape: _sqBorder(
          sz * 0.3,
          side: BorderSide(
              color: ios.dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : t.accent.withValues(alpha: 0.18),
              width: 0.75),
        ),
      ),
      child: Icon(icon, size: sz * 0.54, color: ios.softIcon(kind)),
    );
  }
}

class _IosSectionHeader extends StatelessWidget {
  const _IosSectionHeader({
    required this.icon,
    required this.kind,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final _ToneKind kind;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _IosIconTile(icon: icon, kind: kind, size: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OmniText(ot(title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(17, FontWeight.w700, ios.label,
                      letterSpacing: -0.2, height: 1.2)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                OmniText(ot(subtitle!),
                    style: _ts(13, FontWeight.w500, ios.label2, height: 1.25)),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _IosGroupLabel extends StatelessWidget {
  const _IosGroupLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: OmniText(ot(text),
          style: _ts(12.5, FontWeight.w600, ios.label2, letterSpacing: 0.2)),
    );
  }
}

// ── Tombol ────────────────────────────────────────────────────────────
class _IosPrimaryButton extends StatelessWidget {
  const _IosPrimaryButton(
      {required this.text, required this.icon, required this.onTap});

  final String text;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return _IosPressable(
      onTap: onTap,
      pressedScale: 0.985,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(ios.blue, Colors.white, 0.14)!, ios.blue],
          ),
          shape: _sqBorder(14),
          shadows: [
            BoxShadow(
                color: ios.blue.withValues(alpha: 0.32),
                blurRadius: 16,
                offset: const Offset(0, 6)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: _ico(context, 19), color: Colors.white),
            const SizedBox(width: 8),
            Flexible(
              child: OmniText(ot(text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(16.5, FontWeight.w600, Colors.white)),
            ),
          ],
        ),
      ),
    );
  }
}

class _IosTintButton extends StatelessWidget {
  const _IosTintButton({
    required this.text,
    required this.icon,
    required this.kind,
    required this.onTap,
  });

  final String text;
  final IconData icon;
  final _ToneKind kind;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final _ToneKind k =
        (kind == _ToneKind.red || kind == _ToneKind.neutral)
            ? kind
            : _ToneKind.blue;
    final _IosTone t = _Ios.of(context).tone(k);
    return _IosPressable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        alignment: Alignment.center,
        decoration: _sq(t.tint, 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: _ico(context, 16), color: t.text),
            const SizedBox(width: 6),
            Flexible(
              child: OmniText(ot(text),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(14.5, FontWeight.w600, t.text)),
            ),
          ],
        ),
      ),
    );
  }
}

class _IosChip extends StatelessWidget {
  const _IosChip({required this.text, required this.kind});

  final String text;
  final _ToneKind kind;

  @override
  Widget build(BuildContext context) {
    final _IosTone t = _Ios.of(context).tone(kind);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: _sq(t.tint, 12),
      child: OmniText(text,
          maxLines: 1, style: _ts(12.5, FontWeight.w700, t.text)),
    );
  }
}

// ── Input ─────────────────────────────────────────────────────────────
class _IosField extends StatefulWidget {
  const _IosField({
    required this.label,
    required this.controller,
    required this.hint,
    required this.keyboardType,
    this.inputFormatters,
    this.prefix,
    this.suffix,
    this.labelTrailing,
  });

  final String label;
  final TextEditingController controller;
  final String hint;
  final TextInputType keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final String? prefix;
  final String? suffix;

  /// Widget kecil di ujung kanan baris label (mis. toggle % / Rp).
  final Widget? labelTrailing;

  @override
  State<_IosField> createState() => _IosFieldState();
}

class _IosFieldState extends State<_IosField> {
  final FocusNode _focus = FocusNode();
  final GlobalKey _infoKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    final bool focused = _focus.hasFocus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _IosTip(
                    label: widget.label,
                    anchorKey: _infoKey,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: OmniText(ot(widget.label),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _ts(12.5, FontWeight.w600, ios.label2)),
                        ),
                        if (_adsTipFor(widget.label) != null) ...[
                          const SizedBox(width: 4),
                          KeyedSubtree(
                            key: _infoKey,
                            child: Icon(CupertinoIcons.info_circle,
                                size: _ico(context, 13), color: ios.label3),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.labelTrailing != null) widget.labelTrailing!,
            ],
          ),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _focus.requestFocus,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: _sq(
              ios.field,
              13,
              side: BorderSide(
                  color: focused ? ios.blue : Colors.transparent, width: 1.5),
              shadows: focused
                  ? [
                      BoxShadow(
                          color: ios.blue.withValues(alpha: 0.20),
                          blurRadius: 0,
                          spreadRadius: 3.5),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                if (widget.prefix != null) ...[
                  OmniText(widget.prefix!,
                      style: _ts(15, FontWeight.w600, ios.label3)),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focus,
                    keyboardType: widget.keyboardType,
                    inputFormatters: widget.inputFormatters,
                    cursorColor: ios.blue,
                    style: _ts(16, FontWeight.w600, ios.label, tabular: true),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                      hintText: widget.hint,
                      hintStyle: _ts(16, FontWeight.w500, ios.label3),
                    ),
                  ),
                ),
                if (widget.suffix != null) ...[
                  const SizedBox(width: 6),
                  OmniText(widget.suffix!,
                      style: _ts(15, FontWeight.w600, ios.label3)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// Grid responsif: jumlah kolom mengikuti lebar yang tersedia, item
// terakhir yang tidak penuh ikut melebar (tidak ada sel kosong).
class _IosGrid extends StatelessWidget {
  const _IosGrid({
    required this.children,
    this.minItemWidth = 140,
    this.maxColumns = 4,
  }) : gap = 12;

  final List<Widget> children;
  final double minItemWidth;
  final double gap;
  final int maxColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final double w = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : minItemWidth * 2 + gap;
      int cols = ((w + gap) / (minItemWidth + gap)).floor();
      cols = math.max(1, math.min(cols, math.min(maxColumns, children.length)));
      final List<Widget> rows = <Widget>[];
      for (int i = 0; i < children.length; i += cols) {
        final int end = math.min(i + cols, children.length);
        if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
        rows.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int j = i; j < end; j++) ...[
              if (j > i) SizedBox(width: gap),
              Expanded(child: children[j]),
            ],
          ],
        ));
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
    });
  }
}

// ── Tile metrik ───────────────────────────────────────────────────────
class _IosMetricTile extends StatelessWidget {
  const _IosMetricTile({
    required this.label,
    required this.value,
    required this.kind,
    required this.icon,
    this.sub,
    this.valueSize = 24,
  });

  final String label;
  final String value;
  final _ToneKind kind;
  final IconData icon;
  final String? sub;
  final double valueSize;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    final bool alert = kind == _ToneKind.red;
    final _IosTone t = ios.tone(alert ? _ToneKind.red : _ToneKind.neutral);
    final Color labelColor = alert ? t.text : ios.label2;
    final Color valueColor = alert ? t.text : ios.label;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: _sq(alert ? t.tint : ios.field, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Icon(icon,
                size: _ico(context, 15),
                color: alert ? labelColor : ios.softIcon(kind)),
            const SizedBox(width: 6),
            Expanded(
              child: _IosTip(
                  label: label,
                  child: OmniText(ot(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(12.5, FontWeight.w600, labelColor))),
            ),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: OmniText(value,
                maxLines: 1,
                style: _ts(valueSize, FontWeight.w700, valueColor,
                    height: 1.1, letterSpacing: -0.4, tabular: true)),
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            OmniText(ot(sub!),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _ts(12, FontWeight.w500, ios.label2)),
          ],
        ],
      ),
    );
  }
}

class _IosStatTile extends StatelessWidget {
  const _IosStatTile({
    required this.label,
    required this.value,
    required this.kind,
    required this.icon,
  });

  final String label;
  final String value;
  final _ToneKind kind;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: _sq(ios.field, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            _IosIconTile(icon: icon, kind: kind, size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: _IosTip(
                  label: label,
                  child: OmniText(ot(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(13, FontWeight.w600, ios.label2))),
            ),
          ]),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: OmniText(value,
                maxLines: 1,
                style: _ts(22, FontWeight.w700, ios.label,
                    height: 1.1, letterSpacing: -0.3, tabular: true)),
          ),
        ],
      ),
    );
  }
}

// Daftar inset ala Settings iOS (baris + pemisah hairline).
class _IosInsetList extends StatelessWidget {
  const _IosInsetList({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Container(
      decoration: _sq(ios.field, 14),
      child: Column(
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(height: 0.5, thickness: 0.5, indent: 52, color: ios.sep),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _IosListRow extends StatelessWidget {
  const _IosListRow({
    required this.icon,
    required this.kind,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final _ToneKind kind;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          _IosIconTile(icon: icon, kind: kind, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: _IosTip(
                label: label,
                child: OmniText(ot(label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _ts(15, FontWeight.w500, ios.label))),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: OmniText(value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _ts(15, FontWeight.w700, ios.label, tabular: true)),
          ),
        ],
      ),
    );
  }
}
