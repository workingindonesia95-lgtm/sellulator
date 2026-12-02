// alat_bantu.dart — menu "Alat Bantu" Sellulator: 3 alat hitung mandiri.
//   1. Kalkulator Retur  : dampak tingkat retur terhadap laba bersih + batas retur aman
//   2. Simulator Voucher : laba per pesanan sebelum/sesudah voucher toko + balik modal voucher
//   3. Berat Volum       : berat volumetrik vs aktual, berat ditagih kurir, estimasi ongkir
//
// Cara pasang di dashboard:
//   - kAlatBantuTools berisi daftar alat (id, judul, subjudul, ikon, builder halaman).
//   - AlatBantuMenu() = grid kartu siap pakai yang membuka tiap halaman; atau
//     pakai kAlatBantuTools sendiri untuk mengisi menu dashboard yang sudah ada.
// Semua alat berdiri sendiri (tanpa data xlsx), jadi tidak perlu aset baru.

import 'dart:math' show max, min;
import 'dart:ui' show FontFeature;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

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
// DAFTAR ALAT + MENU
// ============================================================================
class AlatBantuTool {
  const AlatBantuTool(
    this.id,
    this.title,
    this.subtitle,
    this.icon,
    this.builder,
  );
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final WidgetBuilder builder;
}

final List<AlatBantuTool> kAlatBantuTools = [
  AlatBantuTool(
    'retur',
    'Kalkulator Retur',
    'Dampak retur ke laba & batas retur aman',
    CupertinoIcons.arrow_uturn_left,
    (_) => const ReturCalculatorScreen(),
  ),
  AlatBantuTool(
    'voucher',
    'Simulator Voucher',
    'Laba sebelum/sesudah voucher toko',
    CupertinoIcons.tag,
    (_) => const VoucherSimulatorScreen(),
  ),
  AlatBantuTool(
    'berat_volum',
    'Berat Volum',
    'Berat volumetrik, berat ditagih & ongkir',
    CupertinoIcons.cube_box,
    (_) => const BeratVolumScreen(),
  ),
];

/// Grid kartu alat bantu; ketuk -> membuka halaman alatnya.
class AlatBantuMenu extends StatelessWidget {
  const AlatBantuMenu({super.key});

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final t in kAlatBantuTools)
          SizedBox(
            width: 260,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: t.builder)),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cSurface,
                  border: Border.all(color: cLine),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    _IconBox(t.icon),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.title,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: cText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            t.subtitle,
                            style: TextStyle(fontSize: 11.5, color: cMute),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ============================================================================
// FORMAT & PARSE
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

/// Angka desimal koma, buang nol di belakang (2,50 -> 2,5).
String _n(double v, [int d = 2]) {
  var s = v.toStringAsFixed(d);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    s = s.replaceFirst(RegExp(r'\.$'), '');
  }
  return s.replaceAll('.', ',');
}

String _pc(double v) => '${_n(v)}%';

/// Baca input: "1.250" -> 1250 (titik ribuan), "12,5" / "12.5" -> 12.5.
double _p(String s) {
  var t = s.trim().replaceAll(RegExp(r'[^0-9.,]'), '');
  if (t.isEmpty) return 0;
  if (t.contains(',')) {
    t = t.replaceAll('.', '').replaceAll(',', '.');
  } else if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(t)) {
    t = t.replaceAll('.', '');
  }
  return double.tryParse(t) ?? 0;
}

Color get _good => isDark ? Colors.green.shade300 : Colors.green.shade700;
Color get _bad => isDark ? Colors.red.shade300 : Colors.red.shade600;
Color get _warn => isDark ? Colors.orange.shade300 : Colors.orange.shade800;

/// Warna status laba: rugi merah, tipis oranye, aman hijau.
Color _statusColor(double profit, double marginPct) {
  if (profit < 0) return _bad;
  if (profit == 0 || marginPct < 8) return _warn;
  return _good;
}

// ============================================================================
// KOMPONEN UMUM
// ============================================================================
class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: accent.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, color: accent, size: 21),
  );
}

class _ToolScaffold extends StatelessWidget {
  const _ToolScaffold({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.left,
    required this.right,
  });
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    return Scaffold(
      backgroundColor: cBg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Kembali',
                    icon: Icon(CupertinoIcons.back, color: cText, size: 22),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 4),
                  _IconBox(icon),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: cText,
                          ),
                        ),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 12, color: cMute),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 760;
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1000),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: left),
                                  const SizedBox(width: 16),
                                  Expanded(child: right),
                                ],
                              )
                            : Column(
                                children: [
                                  left,
                                  const SizedBox(height: 16),
                                  right,
                                ],
                              ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({this.title, required this.children});
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: cSurface,
      border: Border.all(color: cLine),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: cSub,
            ),
          ),
          const SizedBox(height: 12),
        ],
        ...children,
      ],
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field(
    this.label,
    this.c,
    this.onChanged, {
    this.prefix,
    this.suffix,
    this.hint,
  });
  final String label;
  final TextEditingController c;
  final VoidCallback onChanged;
  final String? prefix;
  final String? suffix;
  final String? hint;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontSize: 12, color: cSub)),
      const SizedBox(height: 6),
      TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
        onChanged: (_) => onChanged(),
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: cText,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: cSurface2,
          prefixText: prefix,
          suffixText: suffix,
          hintText: hint,
          hintStyle: TextStyle(color: cMute),
          prefixStyle: TextStyle(color: cMute),
          suffixStyle: TextStyle(color: cMute),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    ],
  );
}

Widget _pair(Widget a, Widget b) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(child: a),
    const SizedBox(width: 12),
    Expanded(child: b),
  ],
);

const Widget _gap = SizedBox(height: 12);

class _Seg extends StatelessWidget {
  const _Seg({
    required this.labels,
    required this.index,
    required this.onChanged,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: cSurface2,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == index ? cSurface : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: i == index ? accent : cSub,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.color, this.bold = false});
  final String label;
  final String value;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: cSub,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: color ?? cText,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _Hero extends StatelessWidget {
  const _Hero(this.label, this.value, this.sub, this.color);
  final String label;
  final String value;
  final String sub;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.10),
      border: Border.all(color: color.withValues(alpha: 0.35)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: cSub,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(sub, style: TextStyle(fontSize: 12, color: cSub)),
      ],
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, color: cText, height: 1.35),
    ),
  );
}

/// Baris tabel skenario: label | nilai 1 | nilai 2 (nilai 2 berwarna).
class _TRow extends StatelessWidget {
  const _TRow(this.a, this.b, this.c, {this.color, this.head = false});
  final String a;
  final String b;
  final String c;
  final Color? color;
  final bool head;

  @override
  Widget build(BuildContext context) {
    final st = TextStyle(
      fontSize: head ? 11.5 : 12.5,
      fontWeight: head ? FontWeight.w700 : FontWeight.w600,
      color: head ? cMute : cText,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(flex: 4, child: Text(a, style: st)),
          Expanded(
            flex: 3,
            child: Text(b, style: st, textAlign: TextAlign.right),
          ),
          Expanded(
            flex: 3,
            child: Text(
              c,
              style: st.copyWith(color: head ? cMute : color),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 1. KALKULATOR RETUR
// ============================================================================
class ReturCalculatorScreen extends StatefulWidget {
  const ReturCalculatorScreen({super.key});

  @override
  State<ReturCalculatorScreen> createState() => _ReturState();
}

class _ReturState extends State<ReturCalculatorScreen> {
  final _modal = TextEditingController();
  final _laba = TextEditingController();
  final _order = TextEditingController(text: '100');
  final _rate = TextEditingController(text: '5');
  final _ongkir = TextEditingController();
  final _lain = TextEditingController();
  final _resell = TextEditingController(text: '70');
  final _plat = TextEditingController();

  @override
  void dispose() {
    for (final c in [_modal, _laba, _order, _rate, _ongkir, _lain, _resell, _plat]) {
      c.dispose();
    }
    super.dispose();
  }

  void _u() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final modal = _p(_modal.text);
    final laba = _p(_laba.text);
    final order = _p(_order.text);
    final rate = _p(_rate.text).clamp(0.0, 100.0).toDouble();
    final resell = _p(_resell.text).clamp(0.0, 100.0).toDouble();
    final ongkir = _p(_ongkir.text);
    final lain = _p(_lain.text);
    final plat = _p(_plat.text);

    // Kerugian satu paket retur: ongkir balik + biaya lain + biaya platform yang
    // tidak dikembalikan + modal barang yang tidak bisa dijual lagi.
    final rugiBarang = modal * (1 - resell / 100);
    final rugiRetur = ongkir + lain + plat + rugiBarang;

    double labaBersih(double r) {
      final n = order * r / 100; // jumlah retur pada tingkat r
      return (order - n) * laba - n * rugiRetur;
    }

    final ret = order * rate / 100;
    final tanpa = order * laba;
    final dengan = labaBersih(rate);
    final turun = tanpa - dengan;
    final turunPct = tanpa > 0 ? turun * 100 / tanpa : 0.0;
    final batas = (laba + rugiRetur) > 0 && laba > 0
        ? laba * 100 / (laba + rugiRetur)
        : 0.0;
    final ready = laba > 0 && order > 0;
    final col = !ready ? cMute : (dengan < 0 ? _bad : (turunPct > 30 ? _warn : _good));

    final left = Column(
      children: [
        _Card(
          title: 'DATA PRODUK',
          children: [
            _pair(
              _Field('Harga modal / pcs', _modal, _u, prefix: 'Rp '),
              _Field('Laba bersih / pcs', _laba, _u, prefix: 'Rp '),
            ),
            _gap,
            _pair(
              _Field('Jumlah pesanan', _order, _u, suffix: 'pesanan'),
              _Field('Tingkat retur', _rate, _u, suffix: '%'),
            ),
            const SizedBox(height: 8),
            Text(
              'Laba bersih / pcs: ambil dari Kalkulator Shopee / Lazada (tanpa retur).',
              style: TextStyle(fontSize: 11, color: cMute),
            ),
          ],
        ),
        _Card(
          title: 'BIAYA PER RETUR',
          children: [
            _pair(
              _Field('Ongkir retur', _ongkir, _u, prefix: 'Rp '),
              _Field('Biaya lain (packing/QC)', _lain, _u, prefix: 'Rp '),
            ),
            _gap,
            _pair(
              _Field('Barang bisa dijual lagi', _resell, _u, suffix: '%'),
              _Field('Biaya platform tak kembali', _plat, _u, prefix: 'Rp '),
            ),
          ],
        ),
      ],
    );

    final right = Column(
      children: [
        _Hero(
          'LABA BERSIH SETELAH RETUR',
          ready ? _rp(dengan) : 'Rp0',
          ready
              ? 'dari ${_n(order, 0)} pesanan · ${_n(ret, 1)} retur'
              : 'isi laba bersih & jumlah pesanan',
          col,
        ),
        if (ready)
          _Card(
            title: 'RINCIAN',
            children: [
              _Line('Laba jika tanpa retur', _rp(tanpa)),
              _Line('Kerugian per retur', _rp(rugiRetur), color: _bad),
              _Line('  · barang tidak bisa dijual', _rp(rugiBarang)),
              _Line('Total kerugian retur', _rp(ret * rugiRetur), color: _bad),
              _Line('Laba hilang karena order diretur', _rp(ret * laba), color: _bad),
              const Divider(height: 16),
              _Line('Penurunan laba', '${_rp(turun)} (${_pc(turunPct)})',
                  color: col, bold: true),
              _Line('Laba rata-rata / pesanan', _rp(dengan / order)),
            ],
          ),
        if (ready)
          _Note(
            'Batas retur aman: ${_pc(batas)}. Di atas angka ini, laba bersih menjadi minus.'
            '${rate >= batas ? ' Tingkat retur ${_pc(rate)} sudah melewati batas.' : ''}',
            rate >= batas ? _bad : _good,
          ),
        if (ready)
          _Card(
            title: 'SKENARIO TINGKAT RETUR',
            children: [
              const _TRow('Retur', 'Laba bersih', 'Vs tanpa retur', head: true),
              for (final r in const [0.0, 2.0, 5.0, 10.0, 15.0, 20.0])
                _TRow(
                  _pc(r),
                  _rp(labaBersih(r)),
                  tanpa > 0 ? _pc((labaBersih(r) - tanpa) * 100 / tanpa) : '-',
                  color: labaBersih(r) < 0 ? _bad : (r == 0 ? cText : _warn),
                ),
            ],
          ),
      ],
    );

    return _ToolScaffold(
      title: 'Kalkulator Retur',
      subtitle: 'Hitung dampak retur terhadap laba bersih',
      icon: CupertinoIcons.arrow_uturn_left,
      left: left,
      right: right,
    );
  }
}

// ============================================================================
// 2. SIMULATOR VOUCHER
// ============================================================================
class _VRes {
  const _VRes(this.disc, this.net, this.fee, this.profit, this.margin);
  final double disc; // potongan voucher
  final double net; // yang dibayar pembeli (harga setelah diskon seller)
  final double fee; // biaya platform
  final double profit; // laba per pesanan
  final double margin; // % dari harga setelah diskon
}

class VoucherSimulatorScreen extends StatefulWidget {
  const VoucherSimulatorScreen({super.key});

  @override
  State<VoucherSimulatorScreen> createState() => _VoucherState();
}

class _VoucherState extends State<VoucherSimulatorScreen> {
  final _sell = TextEditingController();
  final _modal = TextEditingController();
  final _fee = TextEditingController(text: '10');
  final _flat = TextEditingController(text: '1250');
  final _extra = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _val = TextEditingController(text: '10');
  final _cap = TextEditingController();
  final _min = TextEditingController();
  final _kuota = TextEditingController(text: '100');
  final _order0 = TextEditingController(text: '100');
  int _type = 0; // 0 persen, 1 nominal

  @override
  void dispose() {
    for (final c in [
      _sell, _modal, _fee, _flat, _extra, _qty, _val, _cap, _min, _kuota, _order0,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _u() => setState(() {});

  /// Hitung satu pesanan dengan voucher [value] (persen atau Rp). value 0 = tanpa voucher.
  /// Komisi platform dihitung dari harga SETELAH diskon seller (sama seperti Shopee).
  _VRes _calc(bool isPct, double value) {
    final sell = _p(_sell.text);
    final modal = _p(_modal.text);
    final feePct = _p(_fee.text);
    final flat = _p(_flat.text);
    final extra = _p(_extra.text);
    final qty = max(1.0, _p(_qty.text));
    final minB = _p(_min.text);
    final cap = _p(_cap.text);
    final basket = sell * qty;
    var disc = 0.0;
    if (value > 0 && basket >= minB) {
      disc = isPct ? basket * value / 100 : value;
      if (isPct && cap > 0) disc = min(disc, cap);
      disc = min(disc, basket);
    }
    final net = basket - disc;
    final fee = basket > 0 ? net * feePct / 100 + flat : 0.0;
    final profit = net - fee - modal * qty - extra * qty;
    return _VRes(disc, net, fee, profit, net > 0 ? profit * 100 / net : 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final isPct = _type == 0;
    final val = _p(_val.text);
    final qty = max(1.0, _p(_qty.text));
    final basket = _p(_sell.text) * qty;
    final minB = _p(_min.text);
    final kuota = _p(_kuota.text);
    final order0 = _p(_order0.text);

    final base = _calc(false, 0);
    final cur = _calc(isPct, val);
    final ready = basket > 0 && _p(_modal.text) > 0;
    final blocked = val > 0 && minB > basket;
    final pakai = base.profit - cur.profit; // laba tergerus per pesanan
    final erosi = base.profit > 0 ? pakai * 100 / base.profit : 0.0;
    final col = !ready ? cMute : _statusColor(cur.profit, cur.margin);

    String? be;
    if (ready && val > 0 && !blocked) {
      if (base.profit <= 0) {
        be = 'Tanpa voucher pun belum untung. Naikkan harga atau turunkan modal dulu.';
      } else if (cur.profit <= 0) {
        be = 'Dengan voucher ini setiap pesanan rugi, berapa pun jumlah ordernya.';
      } else if (order0 > 0) {
        final need = base.profit * order0 / cur.profit;
        be = 'Agar total laba sama dengan tanpa voucher (${_n(order0, 0)} pesanan), '
            'voucher harus mendatangkan ±${_n(need, 0)} pesanan '
            '(+${_pc((need / order0 - 1) * 100)}).';
      }
    }

    final scen = <(String, bool, double)>[
      ('Diskon 5%', true, 5),
      ('Diskon 10%', true, 10),
      ('Diskon 15%', true, 15),
      ('Diskon 20%', true, 20),
      ('Potongan Rp5.000', false, 5000),
      ('Potongan Rp10.000', false, 10000),
      ('Potongan Rp20.000', false, 20000),
    ];

    final left = Column(
      children: [
        _Card(
          title: 'PRODUK & BIAYA PLATFORM',
          children: [
            _pair(
              _Field('Harga jual / pcs', _sell, _u, prefix: 'Rp '),
              _Field('Harga modal / pcs', _modal, _u, prefix: 'Rp '),
            ),
            _gap,
            _pair(
              _Field('Biaya platform (admin+layanan)', _fee, _u, suffix: '%'),
              _Field('Biaya tetap / pesanan', _flat, _u, prefix: 'Rp '),
            ),
            _gap,
            _pair(
              _Field('Biaya lain / pcs', _extra, _u, prefix: 'Rp '),
              _Field('Pcs per pesanan', _qty, _u),
            ),
            const SizedBox(height: 8),
            Text(
              'Isi % biaya platform dari Rincian Penghasilan di Kalkulator Shopee / Lazada.',
              style: TextStyle(fontSize: 11, color: cMute),
            ),
          ],
        ),
        _Card(
          title: 'VOUCHER TOKO',
          children: [
            _Seg(
              labels: const ['Diskon %', 'Potongan Rp'],
              index: _type,
              onChanged: (i) => setState(() {
                _type = i;
                _val.text = i == 0 ? '10' : '10000';
              }),
            ),
            _gap,
            _pair(
              _Field(
                isPct ? 'Besar diskon' : 'Besar potongan',
                _val,
                _u,
                prefix: isPct ? null : 'Rp ',
                suffix: isPct ? '%' : null,
              ),
              _Field(
                'Maks. potongan',
                _cap,
                _u,
                prefix: 'Rp ',
                hint: isPct ? 'tanpa batas' : 'hanya untuk %',
              ),
            ),
            _gap,
            _pair(
              _Field('Minimal belanja', _min, _u, prefix: 'Rp '),
              _Field('Kuota voucher', _kuota, _u),
            ),
            _gap,
            _Field('Pesanan per periode tanpa voucher', _order0, _u),
          ],
        ),
      ],
    );

    final right = Column(
      children: [
        _Hero(
          'LABA PER PESANAN DENGAN VOUCHER',
          ready ? _rp(cur.profit) : 'Rp0',
          ready
              ? 'margin ${_pc(cur.margin)} dari harga setelah diskon'
              : 'isi harga jual dan modal',
          col,
        ),
        if (blocked)
          _Note(
            'Total belanja ${_rp(basket)} belum mencapai minimal belanja ${_rp(minB)}, '
            'jadi voucher tidak berlaku. Naikkan pcs per pesanan untuk mencoba.',
            _warn,
          ),
        if (ready)
          _Card(
            title: 'SEBELUM VS SESUDAH',
            children: [
              const _TRow('', 'Tanpa voucher', 'Dengan voucher', head: true),
              _TRow('Bayar pembeli', _rp(base.net), _rp(cur.net)),
              _TRow('Biaya platform', _rp(base.fee), _rp(cur.fee)),
              _TRow(
                'Laba / pesanan',
                _rp(base.profit),
                _rp(cur.profit),
                color: _statusColor(cur.profit, cur.margin),
              ),
              _TRow(
                'Margin',
                _pc(base.margin),
                _pc(cur.margin),
                color: _statusColor(cur.profit, cur.margin),
              ),
              const Divider(height: 16),
              _Line('Potongan voucher', _rp(cur.disc)),
              _Line('Laba tergerus / pesanan', _rp(pakai), color: pakai > 0 ? _warn : null),
              _Line('Porsi laba yang hilang', _pc(erosi), color: erosi > 50 ? _bad : null),
              if (kuota > 0 && pakai > 0)
                _Line(
                  'Biaya jika kuota habis (${_n(kuota, 0)}x)',
                  _rp(pakai * kuota),
                  bold: true,
                  color: _warn,
                ),
            ],
          ),
        if (be != null) _Note(be, cur.profit <= 0 || base.profit <= 0 ? _bad : _good),
        if (ready)
          _Card(
            title: 'BANDINGKAN SKENARIO VOUCHER',
            children: [
              const _TRow('Voucher', 'Laba / pesanan', 'Margin', head: true),
              for (final s in scen)
                () {
                  final r = _calc(s.$2, s.$3);
                  return _TRow(
                    s.$1,
                    _rp(r.profit),
                    _pc(r.margin),
                    color: _statusColor(r.profit, r.margin),
                  );
                }(),
            ],
          ),
      ],
    );

    return _ToolScaffold(
      title: 'Simulator Voucher',
      subtitle: 'Cek laba sebelum membuat voucher toko',
      icon: CupertinoIcons.tag,
      left: left,
      right: right,
    );
  }
}

// ============================================================================
// 3. BERAT VOLUM
// ============================================================================
class BeratVolumScreen extends StatefulWidget {
  const BeratVolumScreen({super.key});

  @override
  State<BeratVolumScreen> createState() => _BeratVolumState();
}

class _BeratVolumState extends State<BeratVolumScreen> {
  final _pj = TextEditingController();
  final _lb = TextEditingController();
  final _tg = TextEditingController();
  final _bt = TextEditingController();
  final _tarif = TextEditingController();
  int _unit = 0; // 0 gram, 1 kg
  int _div = 0; // indeks pembagi
  int _round = 0; // 0 toleransi 300 g, 1 selalu ke atas
  static const _divs = [6000, 5000, 4000];

  @override
  void dispose() {
    for (final c in [_pj, _lb, _tg, _bt, _tarif]) {
      c.dispose();
    }
    super.dispose();
  }

  void _u() => setState(() {});

  /// Berat ditagih (kg): minimal 1 kg. Toleransi: sisa <= 0,3 kg dibuang.
  double _bill(double x) {
    if (x <= 0) return 0;
    if (_round == 1) return max(1.0, (x - 1e-9).ceilToDouble());
    final k = x.floorToDouble();
    final f = x - k;
    return max(1.0, f > 0.3 + 1e-9 ? k + 1 : k);
  }

  @override
  Widget build(BuildContext context) {
    final pj = _p(_pj.text), lb = _p(_lb.text), tg = _p(_tg.text);
    final vol = pj * lb * tg / _divs[_div];
    final raw = _p(_bt.text);
    final act = _unit == 0 ? raw / 1000 : raw;
    final big = max(vol, act);
    final billed = _bill(big);
    final tarif = _p(_tarif.text);
    final ongkir = billed * tarif;
    final ready = big > 0;
    final byVol = vol > act;
    final extraKg = billed - (_bill(act));

    final left = Column(
      children: [
        _Card(
          title: 'UKURAN KEMASAN',
          children: [
            _pair(
              _Field('Panjang', _pj, _u, suffix: 'cm'),
              _Field('Lebar', _lb, _u, suffix: 'cm'),
            ),
            _gap,
            _Field('Tinggi', _tg, _u, suffix: 'cm'),
          ],
        ),
        _Card(
          title: 'BERAT AKTUAL',
          children: [
            _Seg(
              labels: const ['Gram', 'Kilogram'],
              index: _unit,
              onChanged: (i) => setState(() => _unit = i),
            ),
            _gap,
            _Field('Berat paket', _bt, _u, suffix: _unit == 0 ? 'g' : 'kg'),
          ],
        ),
        _Card(
          title: 'PENGATURAN KURIR',
          children: [
            Text('Pembagi volume', style: TextStyle(fontSize: 12, color: cSub)),
            const SizedBox(height: 6),
            _Seg(
              labels: const ['6000 · reguler', '5000', '4000 · kargo'],
              index: _div,
              onChanged: (i) => setState(() => _div = i),
            ),
            _gap,
            Text('Pembulatan', style: TextStyle(fontSize: 12, color: cSub)),
            const SizedBox(height: 6),
            _Seg(
              labels: const ['Toleransi 300 g', 'Selalu ke atas'],
              index: _round,
              onChanged: (i) => setState(() => _round = i),
            ),
            _gap,
            _Field(
              'Tarif per kg (opsional)',
              _tarif,
              _u,
              prefix: 'Rp ',
              hint: 'untuk estimasi ongkir',
            ),
            const SizedBox(height: 8),
            Text(
              'Pembagi & pembulatan beda tiap kurir; cek aturan kurir yang dipakai.',
              style: TextStyle(fontSize: 11, color: cMute),
            ),
          ],
        ),
      ],
    );

    final right = Column(
      children: [
        _Hero(
          'BERAT DITAGIH KURIR',
          ready ? '${_n(billed, 0)} kg' : '0 kg',
          ready
              ? (byVol ? 'mengikuti berat volum' : 'mengikuti berat aktual')
              : 'isi ukuran dan berat paket',
          ready ? (byVol ? _warn : _good) : cMute,
        ),
        if (ready)
          _Card(
            title: 'RINCIAN',
            children: [
              _Line(
                'Berat volum',
                '${_n(vol)} kg',
                color: byVol ? _warn : null,
                bold: byVol,
              ),
              _Line(
                'Berat aktual',
                '${_n(act)} kg',
                color: !byVol ? _good : null,
                bold: !byVol,
              ),
              _Line('Dipakai (yang terbesar)', '${_n(big)} kg'),
              const Divider(height: 16),
              _Line('Ditagih (dibulatkan)', '${_n(billed, 0)} kg', bold: true),
              if (tarif > 0)
                _Line('Estimasi ongkir', _rp(ongkir), bold: true, color: accent),
            ],
          ),
        if (ready && byVol && act > 0 && extraKg > 0)
          _Note(
            'Paket ini kena tarif volum: ditagih ${_n(billed, 0)} kg, padahal berat aktual '
            '${_n(act)} kg. Mengecilkan kemasan bisa menghemat ±${_n(extraKg, 0)} kg'
            '${tarif > 0 ? ' (${_rp(extraKg * tarif)})' : ''} per paket.',
            _warn,
          ),
        if (ready && !byVol)
          _Note('Berat aktual lebih besar dari berat volum, kemasan sudah efisien.', _good),
        if (ready)
          _Card(
            title: 'RUMUS',
            children: [
              Text(
                'Berat volum = (panjang × lebar × tinggi) ÷ ${_divs[_div]}\n'
                '= (${_n(pj)} × ${_n(lb)} × ${_n(tg)}) ÷ ${_divs[_div]} = ${_n(vol)} kg',
                style: TextStyle(fontSize: 12.5, color: cSub, height: 1.4),
              ),
            ],
          ),
      ],
    );

    return _ToolScaffold(
      title: 'Berat Volum',
      subtitle: 'Hitung berat volumetrik & ongkir kurir',
      icon: CupertinoIcons.cube_box,
      left: left,
      right: right,
    );
  }
}
