// ads_report_page.dart
//
// Menu "Laporan Iklan" -- halaman penuh (bukan dialog) di dalam modul Ads.
// `part of` ads_module.dart supaya bisa memakai komponen privat _Ios*,
// _ToneKind, _ts, _sq, dst.
//
// Layout:
//   - Lebar >= 860 (Windows / tablet landscape): dua panel.
//       kiri  = sumber file + break-even + ringkasan keseluruhan
//       kanan = daftar iklan (urut & buka detail)
//   - Lebih sempit (Android portrait): satu kolom, urutan yang sama.
part of 'ads_module.dart';

// ═══════════════════════════════════════════════════════════════════
//  Helper tampilan
// ═══════════════════════════════════════════════════════════════════
String _adsInt(num v) {
  final String d = v.abs().round().toString();
  final StringBuffer b = StringBuffer();
  for (int i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) b.write('.');
    b.write(d[i]);
  }
  return v < 0 ? '-$b' : b.toString();
}

String _adsRp(num v) => 'Rp ${_adsInt(v)}';

_ToneKind _adsVerdictKind(AdsVerdict v) {
  switch (v) {
    case AdsVerdict.scaling:
      return _ToneKind.indigo;
    case AdsVerdict.healthy:
      return _ToneKind.green;
    case AdsVerdict.warning:
      return _ToneKind.orange;
    case AdsVerdict.loss:
      return _ToneKind.red;
    case AdsVerdict.lowData:
    case AdsVerdict.unrated:
      return _ToneKind.neutral;
  }
}

IconData _adsVerdictIcon(AdsVerdict v) {
  switch (v) {
    case AdsVerdict.scaling:
      return CupertinoIcons.flame_fill;
    case AdsVerdict.healthy:
      return CupertinoIcons.checkmark_circle_fill;
    case AdsVerdict.warning:
      return CupertinoIcons.exclamationmark_triangle_fill;
    case AdsVerdict.loss:
      return CupertinoIcons.xmark_circle_fill;
    case AdsVerdict.lowData:
    case AdsVerdict.unrated:
      return CupertinoIcons.hourglass;
  }
}

String _adsVerdictShort(AdsVerdict v) {
  switch (v) {
    case AdsVerdict.scaling:
      return 'Scaling';
    case AdsVerdict.healthy:
      return 'Sehat';
    case AdsVerdict.warning:
      return 'Waspada';
    case AdsVerdict.loss:
      return 'Boncos';
    case AdsVerdict.lowData:
      return 'Data kurang';
    case AdsVerdict.unrated:
      return 'Belum dinilai';
  }
}

enum _AdsSort { cost, roasHigh, roasLow, orders }

// Kartu iklan: terangkat + bayangan saat kursor di atasnya (desktop),
// menekan sedikit saat disentuh (HP).
class _AdsHoverCard extends StatefulWidget {
  const _AdsHoverCard({
    required this.child,
    required this.color,
    required this.border,
    required this.onTap,
  });

  final Widget child;
  final Color color;
  final Color border;
  final VoidCallback onTap;

  @override
  State<_AdsHoverCard> createState() => _AdsHoverCardState();
}

class _AdsHoverCardState extends State<_AdsHoverCard> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    final bool lift = _hover && !_down;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, lift ? -3.0 : 0.0, 0),
          padding: const EdgeInsets.all(14),
          decoration: _sq(
            widget.color,
            22,
            side: BorderSide(
                color: widget.border, width: _hover ? 1.4 : 1.0),
            shadows: lift
                ? [
                    BoxShadow(
                        color: Colors.black
                            .withValues(alpha: ios.dark ? 0.55 : 0.14),
                        blurRadius: 24,
                        offset: const Offset(0, 12)),
                    BoxShadow(
                        color: Colors.black
                            .withValues(alpha: ios.dark ? 0.35 : 0.06),
                        blurRadius: 4,
                        offset: const Offset(0, 2)),
                  ]
                : [
                    BoxShadow(
                        color: Colors.black
                            .withValues(alpha: ios.dark ? 0.30 : 0.07),
                        blurRadius: 8,
                        offset: const Offset(0, 2)),
                  ],
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _AdsPill extends StatelessWidget {
  const _AdsPill(
      {required this.text, required this.active, required this.onTap});

  final String text;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return _IosPressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: _sq(active ? ios.blue : ios.field, 10),
        child: OmniText(ot(text),
            maxLines: 1,
            style: _ts(12.5, FontWeight.w600,
                active ? Colors.white : ios.label2)),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
//  Kalkulator Break-Even ROAS (dipakai umum & per iklan)
// ═══════════════════════════════════════════════════════════════════
class _AdsRupiahFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final String d = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.isEmpty) return const TextEditingValue(text: '');
    if (d.length > 12) return oldValue;
    final String s = _adsInt(int.parse(d));
    return TextEditingValue(
        text: s, selection: TextSelection.collapsed(offset: s.length));
  }
}

// Segmented mini ala iOS untuk memilih satuan fee: % atau Rp.
class _AdsUnitToggle extends StatelessWidget {
  const _AdsUnitToggle({required this.isRp, required this.onChanged});

  final bool isRp;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);

    Widget seg(String text, bool rp) {
      final bool active = isRp == rp;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (active) return;
          unawaited(HapticFeedback.selectionClick());
          onChanged(rp);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minWidth: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          alignment: Alignment.center,
          decoration: _sq(
            active ? ios.segThumb : Colors.transparent,
            7,
            shadows: active
                ? const [
                    BoxShadow(
                        color: Color(0x24000000),
                        blurRadius: 3,
                        offset: Offset(0, 1)),
                  ]
                : null,
          ),
          child: OmniText(text,
              maxLines: 1,
              style: _ts(12.5, active ? FontWeight.w700 : FontWeight.w500,
                  active ? ios.label : ios.label2)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: _sq(ios.segTrack, 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [seg('%', false), seg('Rp', true)],
      ),
    );
  }
}

class _AdsBeCalc extends StatefulWidget {
  const _AdsBeCalc({super.key, required this.onApply, this.applyLabel});

  /// Dipanggil saat user menekan "Pakai Angka Ini".
  final void Function(double breakEvenRoas, double margin) onApply;
  final String? applyLabel;

  @override
  State<_AdsBeCalc> createState() => _AdsBeCalcState();
}

class _AdsBeCalcState extends State<_AdsBeCalc> {
  final TextEditingController _price = TextEditingController();
  final TextEditingController _hpp = TextEditingController();
  final TextEditingController _fee = TextEditingController();
  final TextEditingController _other = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (final TextEditingController c in <TextEditingController>[
      _price,
      _hpp,
      _fee,
      _other
    ]) {
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _price.dispose();
    _hpp.dispose();
    _fee.dispose();
    _other.dispose();
    super.dispose();
  }

  double _rp(TextEditingController c) =>
      double.tryParse(c.text.replaceAll('.', '')) ?? 0.0;

  /// false = fee diisi dalam persen (%), true = nominal rupiah (Rp).
  bool _feeIsRp = false;

  double get _pct => double.tryParse(_fee.text.replaceAll(',', '.')) ?? 0.0;

  AdsBreakEven get _r {
    final double price = _rp(_price);
    if (_feeIsRp) {
      final double feeRp = _rp(_fee);
      return AdsBreakEven(
        price: price,
        hpp: _rp(_hpp),
        feeRp: feeRp,
        other: _rp(_other),
        feePercent: price > 0 ? feeRp / price * 100.0 : 0.0,
      );
    }
    return AdsBreakEven.compute(
        price: price,
        hpp: _rp(_hpp),
        feePercent: _pct,
        other: _rp(_other));
  }

  // 12.50 -> "12.5", 10.00 -> "10"
  String _fmtPct(double v) => v
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');

  /// Ganti satuan fee. Nilai yang sudah diketik ikut dikonversi memakai
  /// harga jual; kalau harga jual masih kosong, kolom dikosongkan.
  void _setFeeMode(bool rp) {
    if (rp == _feeIsRp) return;
    final double price = _rp(_price);
    String text = '';
    if (_fee.text.isNotEmpty && price > 0) {
      text = rp
          ? _adsInt((price * _pct / 100.0).round()) // % -> Rp
          : _fmtPct(_rp(_fee) / price * 100.0); // Rp -> %
    }
    setState(() => _feeIsRp = rp);
    _fee.text = text;
  }

  void _fillExample() {
    _price.text = '32.500';
    _hpp.text = '2.500';
    _fee.text = '10';
    _other.text = '';
    if (mounted) setState(() => _feeIsRp = false);
  }

  Widget _note(_Ios ios, String text, IconData icon, _ToneKind kind) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: _ico(context, 15), color: ios.softIcon(kind)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OmniText(ot(text),
                style: _ts(13.5, FontWeight.w500, ios.label, height: 1.3)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    final AdsBreakEven r = _r;
    final bool hasPrice = r.price > 0;
    String? feeHint;
    if (hasPrice && r.feeRp > 0) {
      feeHint = _feeIsRp
          ? '≈ ${_fmtPct(r.feePercent)}% dari harga jual'
          : '≈ ${_adsRp(r.feeRp)} per produk';
    }

    final List<Widget> result = <Widget>[];
    if (r.valid) {
      result.addAll(<Widget>[
        _IosInsetList(children: [
          _IosListRow(
              icon: CupertinoIcons.tag,
              kind: _ToneKind.blue,
              label: 'Harga jual',
              value: _adsRp(r.price)),
          _IosListRow(
              icon: CupertinoIcons.cube_box,
              kind: _ToneKind.orange,
              label: 'Modal (HPP)',
              value: '- ${_adsRp(r.hpp)}'),
          _IosListRow(
              icon: CupertinoIcons.cart,
              kind: _ToneKind.purple,
              label: 'Fee marketplace (${_fmtPct(r.feePercent)}%)',
              value: '- ${_adsRp(r.feeRp)}'),
          if (r.other > 0)
            _IosListRow(
                icon: Icons.local_shipping_outlined,
                kind: _ToneKind.teal,
                label: 'Biaya lain',
                value: '- ${_adsRp(r.other)}'),
          _IosListRow(
              icon: CupertinoIcons.money_dollar_circle,
              kind: _ToneKind.green,
              label: 'Margin kotor',
              value: _adsRp(r.margin)),
        ]),
        const SizedBox(height: 12),
        _IosMetricTile(
          label: 'Break-even ROAS kamu',
          value: '${r.roas.toStringAsFixed(2)}x',
          kind: _ToneKind.indigo,
          icon: CupertinoIcons.flag,
          sub: 'Harga jual ÷ margin kotor',
          valueSize: 30,
        ),
        const SizedBox(height: 12),
        _note(
            ios,
            'Tiap Rp1.000 biaya iklan harus menghasilkan penjualan minimal '
            '${_adsRp(r.salesPer1000)}. Di bawah itu boncos, di atas itu cuan.',
            CupertinoIcons.info_circle,
            _ToneKind.blue),
        _note(
            ios,
            'Biaya iklan maksimal per order ${_adsRp(r.margin)} '
            '(ACOS maksimal ${r.maxAcos.toStringAsFixed(0)}%).',
            CupertinoIcons.money_dollar_circle,
            _ToneKind.orange),
        _note(
            ios,
            'ROAS di atas ${r.scaleRoas.toStringAsFixed(2)}x (1,5× batas) '
            'sudah aman untuk mulai menaikkan budget.',
            CupertinoIcons.arrow_up_right,
            _ToneKind.green),
        const SizedBox(height: 6),
        _IosPrimaryButton(
            text: widget.applyLabel ?? 'Pakai Angka Ini',
            icon: CupertinoIcons.checkmark,
            onTap: () => widget.onApply(r.roas, r.margin)),
      ]);
    } else if (hasPrice && r.margin <= 0) {
      final _IosTone red = ios.tone(_ToneKind.red);
      result.add(Container(
        padding: const EdgeInsets.all(12),
        decoration: _sq(red.tint, 14),
        child: OmniText(
            ot('Margin kotor ${r.margin < 0 ? '-' : ''}${_adsRp(r.margin.abs())}: '
                'setelah modal dan fee, produk ini sudah tidak untung sebelum '
                'beriklan. Naikkan harga atau turunkan biaya dulu; iklan hanya '
                'akan menambah rugi.'),
            style: _ts(13.5, FontWeight.w600, red.text, height: 1.3)),
      ));
    } else {
      result.add(OmniText(
          ot('Isi harga jual, modal, dan fee untuk melihat batas aman iklanmu.'),
          style: _ts(12.5, FontWeight.w500, ios.label3, height: 1.3)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _IosField(
          label: 'Harga Jual',
          prefix: 'Rp',
          controller: _price,
          hint: '32.500',
          keyboardType: omniKeyboardType(TextInputType.number),
          inputFormatters: <TextInputFormatter>[_AdsRupiahFormatter()],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _IosField(
                label: 'Modal (HPP)',
                prefix: 'Rp',
                controller: _hpp,
                hint: '2.500',
                keyboardType: omniKeyboardType(TextInputType.number),
                inputFormatters: <TextInputFormatter>[_AdsRupiahFormatter()],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _IosField(
                label: 'Biaya lain (opsional)',
                prefix: 'Rp',
                controller: _other,
                hint: '0',
                keyboardType: omniKeyboardType(TextInputType.number),
                inputFormatters: <TextInputFormatter>[_AdsRupiahFormatter()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _IosField(
          label: 'Fee marketplace',
          labelTrailing:
              _AdsUnitToggle(isRp: _feeIsRp, onChanged: _setFeeMode),
          prefix: _feeIsRp ? 'Rp' : null,
          suffix: _feeIsRp ? null : '%',
          controller: _fee,
          hint: _feeIsRp ? '3.250' : '10',
          keyboardType: omniKeyboardType(_feeIsRp
              ? TextInputType.number
              : const TextInputType.numberWithOptions(decimal: true)),
          inputFormatters: _feeIsRp
              ? <TextInputFormatter>[_AdsRupiahFormatter()]
              : <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
        ),
        if (feeHint != null) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: OmniText(ot(feeHint),
                style: _ts(12, FontWeight.w600, ios.label2)),
          ),
        ],
        const SizedBox(height: 6),
        OmniText(
            ot('Fee = admin + biaya layanan + program marketplace (gratis ongkir, '
                'dll). Pilih % atau Rp sesuai yang tertera di Seller Centre. '
                'Biaya lain = packing, ongkir yang kamu tanggung, dsb.'),
            style: _ts(12, FontWeight.w500, ios.label3, height: 1.3)),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 190,
            child: _IosTintButton(
                text: 'Isi Contoh',
                icon: Icons.auto_awesome_rounded,
                kind: _ToneKind.blue,
                onTap: _fillExample),
          ),
        ),
        const SizedBox(height: 14),
        ...result,
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
//  Halaman
// ═══════════════════════════════════════════════════════════════════
class _AdsReportPage extends StatefulWidget {
  // v-LaporanMandiri: tab ini berdiri sendiri -- tidak lagi bergantung pada
  // Kalkulator. Break-Even ROAS & margin diisi sendiri di sini (kolom
  // Break-even ROAS, tombol "Hitung di sini", atau per iklan). Ketiga
  // parameter di bawah OPSIONAL: kalau diisi, dipakai sebagai nilai awal /
  // tombol "Isi ke Audit"; kalau dikosongkan, tab jalan sepenuhnya mandiri.
  const _AdsReportPage({
    super.key,
    this.breakEvenRoas = 0.0,
    this.profitPerUnit = 0.0,
    this.onApply,
  });

  final double breakEvenRoas;
  final double profitPerUnit;
  final void Function(AdsReportRow row)? onApply;

  @override
  State<_AdsReportPage> createState() => _AdsReportPageState();
}

class _AdsReportPageState extends State<_AdsReportPage> {
  final TextEditingController _beCtrl = TextEditingController();
  final ScrollController _mainScroll = ScrollController();
  final ScrollController _leftScroll = ScrollController();
  final ScrollController _rightScroll = ScrollController();

  AdsReport? _report;
  String? _error;
  String _fileName = '';
  bool _loading = false;
  AdsReportRow? _open;
  _AdsSort _sort = _AdsSort.cost;

  bool _beEdited = false; // user mengetik sendiri -> jangan ditimpa nilai awal dari luar
  bool _settingBe = false;

  // Hasil "Hitung Break-Even ROAS" (umum untuk semua iklan) + override per
  // iklan (tiap produk margin-nya beda).
  double _appliedMargin = 0.0;
  bool _beOpen = false;
  final Map<AdsReportRow, double> _rowBe = <AdsReportRow, double>{};
  final Map<AdsReportRow, double> _rowMargin = <AdsReportRow, double>{};
  final Set<AdsReportRow> _rowCalcOpen = <AdsReportRow>{};

  @override
  void initState() {
    super.initState();
    _setBe(widget.breakEvenRoas);
    _beOpen = widget.breakEvenRoas <= 0;
    _beCtrl.addListener(() {
      if (_settingBe) return;
      _beEdited = true;
      _appliedMargin = 0.0; // BE diketik manual -> margin hasil kalkulator basi
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant _AdsReportPage old) {
    super.didUpdateWidget(old);
    if (!_beEdited && widget.breakEvenRoas != old.breakEvenRoas) {
      _setBe(widget.breakEvenRoas);
    }
  }

  @override
  void dispose() {
    _beCtrl.dispose();
    _mainScroll.dispose();
    _leftScroll.dispose();
    _rightScroll.dispose();
    super.dispose();
  }

  void _setBe(double v) {
    _settingBe = true;
    _beCtrl.text = v > 0 ? v.toStringAsFixed(2) : '';
    _settingBe = false;
  }

  double get _be => double.tryParse(_beCtrl.text.replaceAll(',', '.')) ?? 0.0;

  double get _globalProfit =>
      _appliedMargin > 0 ? _appliedMargin : widget.profitPerUnit;

  double _beFor(AdsReportRow r) => _rowBe[r] ?? _be;
  double _profitFor(AdsReportRow r) => _rowMargin[r] ?? _globalProfit;

  AdsInsight _insight(AdsReportRow r) => AdsAnalyzer.analyze(r,
      breakEvenRoas: _beFor(r), profitPerUnit: _profitFor(r));

  /// Break-even gabungan semua iklan: total omzet / total biaya iklan maksimal
  /// (tiap iklan punya batas sendiri). 0 kalau ada iklan yang belum punya BE.
  double _totalBe(AdsReport rep) {
    double budget = 0;
    for (final AdsReportRow r in rep.rows) {
      if (r.gmv <= 0) continue;
      final double be = _beFor(r);
      if (be <= 0) return 0;
      budget += r.gmv / be;
    }
    return budget > 0 ? rep.total.gmv / budget : 0;
  }

  /// Laba bersih gabungan; null kalau ada iklan yang margin-nya belum diketahui.
  double? _totalNet(AdsReport rep) {
    double net = 0;
    for (final AdsReportRow r in rep.rows) {
      final double p = _profitFor(r);
      if (p <= 0) {
        if (r.sold > 0 || r.cost > 0) return null;
        continue;
      }
      net += r.sold * p - r.cost;
    }
    return net;
  }

  void _applyGlobalBe(double be, double margin) {
    _setBe(be);
    setState(() {
      _beEdited = true;
      _appliedMargin = margin;
      _beOpen = false;
    });
  }

  List<AdsReportRow> _sortedRows(AdsReport report) {
    final List<AdsReportRow> l = List<AdsReportRow>.of(report.rows);
    switch (_sort) {
      case _AdsSort.cost:
        l.sort((AdsReportRow a, AdsReportRow b) => b.cost.compareTo(a.cost));
        break;
      case _AdsSort.roasHigh:
        l.sort((AdsReportRow a, AdsReportRow b) => b.roas.compareTo(a.roas));
        break;
      case _AdsSort.roasLow:
        // iklan tanpa biaya ditaruh paling bawah
        double key(AdsReportRow r) => r.cost > 0 ? r.roas : double.infinity;
        l.sort((AdsReportRow a, AdsReportRow b) => key(a).compareTo(key(b)));
        break;
      case _AdsSort.orders:
        l.sort((AdsReportRow a, AdsReportRow b) => b.orders.compareTo(a.orders));
        break;
    }
    return l;
  }

  // ── aksi ───────────────────────────────────────────────────────────
  Future<void> _pick() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final FilePickerResult? res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['csv', 'tsv', 'txt', 'xlsx', 'xls'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final PlatformFile f = res.files.single;
      final Uint8List? bytes = f.bytes;
      if (bytes == null) {
        throw AdsReportException('File tidak bisa dibaca. Coba pilih ulang.');
      }
      final AdsReport report = AdsReportParser.parse(bytes, fileName: f.name);
      if (!mounted) return;
      setState(() {
        _report = report;
        _fileName = f.name;
        _open = report.rows.length == 1 ? report.rows.first : null;
        _sort = _AdsSort.cost;
        _rowBe.clear();
        _rowMargin.clear();
        _rowCalcOpen.clear();
        _loading = false;
      });
    } on AdsReportException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Gagal membaca file: $e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _copy(AdsReport report) async {
    await Clipboard.setData(ClipboardData(
        text: AdsAnalyzer.summaryText(report,
            totalBreakEven: _totalBe(report),
            beFor: _beFor,
            profitFor: _profitFor)));
    if (mounted) {
      unawaited(showOmniNotice(context,
          title: 'Ringkasan Disalin',
          message: 'Hasil pembacaan laporan sudah disalin ke clipboard.',
          icon: CupertinoIcons.doc_on_doc,
          color: const Color(0xFF34C759)));
    }
  }

  // ── potongan UI kecil ──────────────────────────────────────────────
  Widget _lines(_Ios ios, List<String> items, IconData icon, _ToneKind kind) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final String s in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, size: _ico(context, 15), color: ios.softIcon(kind)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OmniText(ot(s),
                      style:
                          _ts(13.5, FontWeight.w500, ios.label, height: 1.3)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _statGrid(AdsReportRow r) {
    return _IosGrid(
      minItemWidth: 140,
      maxColumns: 4,
      children: [
        _IosStatTile(
            label: 'ROAS',
            value: '${r.roas.toStringAsFixed(2)}x',
            kind: _ToneKind.indigo,
            icon: CupertinoIcons.arrow_up_right),
        _IosStatTile(
            label: 'ACOS',
            value: r.gmv > 0 ? '${r.acos.toStringAsFixed(1)}%' : '-',
            kind: _ToneKind.purple,
            icon: CupertinoIcons.percent),
        _IosStatTile(
            label: 'CTR',
            value: r.impressions > 0 ? '${r.ctr.toStringAsFixed(2)}%' : '-',
            kind: _ToneKind.blue,
            icon: CupertinoIcons.scope),
        _IosStatTile(
            label: 'Konversi',
            value: r.clicks > 0 ? '${r.cr.toStringAsFixed(2)}%' : '-',
            kind: _ToneKind.green,
            icon: Icons.filter_alt_outlined),
        _IosStatTile(
            label: 'CPC',
            value: r.clicks > 0 ? _adsRp(r.cpc) : '-',
            kind: _ToneKind.teal,
            icon: Icons.touch_app_outlined),
        _IosStatTile(
            label: 'CPA',
            value: r.orders > 0 ? _adsRp(r.cpa) : '-',
            kind: _ToneKind.orange,
            icon: CupertinoIcons.creditcard),
        _IosStatTile(
            label: 'Nilai/Order',
            value: r.orders > 0 ? _adsRp(r.aov) : '-',
            kind: _ToneKind.neutral,
            icon: CupertinoIcons.bag),
        _IosStatTile(
            label: 'Order',
            value: _adsInt(r.orders),
            kind: _ToneKind.green,
            icon: CupertinoIcons.doc_text),
      ],
    );
  }

  // ── kartu: sumber file + break-even ───────────────────────────────
  Widget _sourceCard(_Ios ios, AdsReport report) {
    final String meta = <String>[
      if (report.source.isNotEmpty) report.source,
      if (report.shopName.isNotEmpty) report.shopName,
      if (report.periodText.isNotEmpty) report.periodText,
      '${report.rows.length} iklan',
    ].join(' • ');

    return _IosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const _IosIconTile(
                  icon: CupertinoIcons.doc_text,
                  kind: _ToneKind.purple,
                  size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OmniText(_fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(15, FontWeight.w700, ios.label)),
                    const SizedBox(height: 2),
                    OmniText(meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(12.5, FontWeight.w500, ios.label2,
                            height: 1.25)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _IosTintButton(
              text: _loading ? 'Membaca file...' : 'Ganti File',
              icon: CupertinoIcons.folder,
              kind: _ToneKind.purple,
              onTap: () => unawaited(_pick())),
          if (_error != null) ...[
            const SizedBox(height: 10),
            _errorBox(ios),
          ],
          if (report.missingColumns.isNotEmpty) ...[
            const SizedBox(height: 10),
            OmniText(
                ot('Kolom tidak ditemukan: ${report.missingColumns.join(', ')} '
                    '(dianggap 0).'),
                style: _ts(12, FontWeight.w600,
                    ios.tone(_ToneKind.orange).text, height: 1.3)),
          ],
          if (report.note.isNotEmpty) ...[
            const SizedBox(height: 10),
            OmniText(ot(report.note),
                style: _ts(12, FontWeight.w500, ios.label2, height: 1.3)),
          ],
          const SizedBox(height: 14),
          _IosField(
            label: 'Break-even ROAS',
            suffix: 'x',
            controller: _beCtrl,
            hint: '2.78',
            keyboardType: omniKeyboardType(
                const TextInputType.numberWithOptions(decimal: true)),
          ),
          const SizedBox(height: 6),
          OmniText(
              ot(widget.breakEvenRoas > 0
                  ? 'Terisi otomatis dari Kalkulator (Harga Jual ÷ Profit). Boleh '
                      'diubah; tanpa ini iklan tidak bisa divonis untung/rugi.'
                  : 'Isi sendiri, atau hitung lewat tombol di bawah dari harga '
                      'jual, modal & fee. Tanpa ini iklan tidak bisa divonis '
                      'untung/rugi.'),
              style: _ts(12, FontWeight.w500, ios.label3, height: 1.3)),
          const SizedBox(height: 8),
          _IosPressable(
            onTap: () => setState(() => _beOpen = true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: OmniText(ot('Belum tahu angkanya? Hitung di sini'),
                  style: _ts(13.5, FontWeight.w600, ios.blue)),
            ),
          ),
        ],
      ),
    );
  }

  // ── kartu: penjelasan + kalkulator Break-Even ROAS ────────────────
  Widget _beExplain(_Ios ios, {bool trailingGap = true}) {
    Widget rule(String head, String body, IconData icon, _ToneKind kind) {
      final _IosTone t = ios.tone(kind);
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _IosIconTile(icon: icon, kind: kind, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '${ot(head)}  ',
                      style: _ts(13.5, FontWeight.w700, t.text)),
                  TextSpan(
                      text: ot(body),
                      style: _ts(13.5, FontWeight.w500, ios.label)),
                ]),
                style: const TextStyle(height: 1.3),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OmniText(
            ot('Break-Even ROAS (BEP ROAS) adalah batas ROAS minimum agar '
                'iklanmu tidak rugi. ROAS sendiri = omzet dari iklan ÷ biaya '
                'iklan. Makin tebal margin produkmu, makin kecil batasnya, '
                'makin aman iklanmu.'),
            style: _ts(13.5, FontWeight.w500, ios.label2, height: 1.35)),
        const SizedBox(height: 12),
        rule('ROAS di atas batas', 'iklanmu cuan / profit.',
            CupertinoIcons.arrow_up_right, _ToneKind.green),
        rule('ROAS sama dengan batas', 'impas, cuma balik modal.',
            CupertinoIcons.minus, _ToneKind.orange),
        rule('ROAS di bawah batas', 'boncos, walau ada penjualan.',
            CupertinoIcons.arrow_down_right, _ToneKind.red),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _sq(ios.field, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OmniText(ot('Rumus'),
                  style: _ts(12.5, FontWeight.w700, ios.label2)),
              const SizedBox(height: 4),
              OmniText(
                  ot('Margin Kotor = Harga Jual − Modal (HPP) − Fee marketplace\n'
                      'Break-Even ROAS = Harga Jual ÷ Margin Kotor'),
                  style: _ts(13.5, FontWeight.w600, ios.label, height: 1.4)),
              const SizedBox(height: 8),
              OmniText(
                  ot('Contoh: harga Rp32.500, modal Rp2.500, fee 10% (Rp3.250) → '
                      'margin Rp26.750 → batas 1,21×. Dashboard iklan menunjukkan '
                      'ROAS 2,0× = untung besar; ROAS 1,1× = boncos.'),
                  style: _ts(12.5, FontWeight.w500, ios.label2, height: 1.35)),
            ],
          ),
        ),
        if (trailingGap) const SizedBox(height: 16),
      ],
    );
  }

  Widget _beHelperCard(_Ios ios) {
    final double be = _be;
    return _IosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _IosPressable(
            onTap: () => setState(() => _beOpen = !_beOpen),
            pressedScale: 0.99,
            child: Row(
              children: [
                const _IosIconTile(
                    icon: CupertinoIcons.plus_slash_minus,
                    kind: _ToneKind.orange,
                    size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OmniText(ot('Hitung Break-Even ROAS'),
                          style: _ts(16, FontWeight.w700, ios.label,
                              letterSpacing: -0.2)),
                      const SizedBox(height: 2),
                      OmniText(
                          ot(be > 0
                              ? 'Batas impas saat ini ${be.toStringAsFixed(2)}x'
                              : 'Batas ROAS agar iklan tidak rugi'),
                          style: _ts(12.5, FontWeight.w500, ios.label2)),
                    ],
                  ),
                ),
                Icon(
                    _beOpen
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: _ico(context, 24),
                    color: ios.label3),
              ],
            ),
          ),
          if (_beOpen) ...[
            const SizedBox(height: 14),
            _beExplain(ios),
            _AdsBeCalc(onApply: _applyGlobalBe),
          ],
        ],
      ),
    );
  }

  // ── break-even khusus satu iklan (produk beda = margin beda) ─────
  Widget _rowBeSection(_Ios ios, AdsReportRow r) {
    final double? own = _rowBe[r];
    final bool calcOpen = _rowCalcOpen.contains(r);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (own != null) ...[
          OmniText(
              ot('Memakai break-even khusus iklan ini: ${own.toStringAsFixed(2)}x'),
              style: _ts(12.5, FontWeight.w600, ios.tone(_ToneKind.indigo).text)),
          const SizedBox(height: 6),
        ],
        Row(
          children: [
            Expanded(
              child: _IosTintButton(
                  text: calcOpen
                      ? 'Tutup'
                      : (own == null
                          ? 'Atur modal & harga iklan ini'
                          : 'Ubah break-even iklan ini'),
                  icon: CupertinoIcons.slider_horizontal_3,
                  kind: _ToneKind.orange,
                  onTap: () => setState(() {
                        if (calcOpen) {
                          _rowCalcOpen.remove(r);
                        } else {
                          _rowCalcOpen.add(r);
                        }
                      })),
            ),
            if (own != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: _IosTintButton(
                    text: 'Pakai angka umum',
                    icon: CupertinoIcons.arrow_counterclockwise,
                    kind: _ToneKind.neutral,
                    onTap: () => setState(() {
                          _rowBe.remove(r);
                          _rowMargin.remove(r);
                        })),
              ),
            ],
          ],
        ),
        if (calcOpen) ...[
          const SizedBox(height: 12),
          _AdsBeCalc(
            key: ObjectKey(r),
            applyLabel: 'Pakai untuk Iklan Ini',
            onApply: (double be, double margin) => setState(() {
              _rowBe[r] = be;
              _rowMargin[r] = margin;
              _rowCalcOpen.remove(r);
            }),
          ),
        ],
      ],
    );
  }

  Widget _errorBox(_Ios ios) {
    final _IosTone t = ios.tone(_ToneKind.red);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _sq(t.tint, 14),
      child: OmniText(ot(_error ?? ''),
          style: _ts(13.5, FontWeight.w600, t.text, height: 1.3)),
    );
  }

  // ── kartu: ringkasan keseluruhan ──────────────────────────────────
  Widget _overviewCard(_Ios ios, AdsReport report) {
    final AdsReportRow t = report.total;
    final AdsInsight ins = AdsAnalyzer.analyze(t, breakEvenRoas: _totalBe(report));
    final double? net = _totalNet(report);
    final _ToneKind kind = _adsVerdictKind(ins.verdict);
    final _IosTone tone = ios.tone(kind);

    double leaked = 0;
    final Map<AdsVerdict, int> counts = <AdsVerdict, int>{};
    for (final AdsReportRow r in report.rows) {
      final AdsVerdict v = _insight(r).verdict;
      counts[v] = (counts[v] ?? 0) + 1;
      if (v == AdsVerdict.loss) leaked += r.cost;
    }

    return _IosCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: _sq(tone.tint, 16),
            child: Row(
              children: [
                Icon(_adsVerdictIcon(ins.verdict),
                    size: _ico(context, 30), color: tone.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OmniText(ot('Vonis keseluruhan'),
                          style: _ts(12.5, FontWeight.w600, tone.text)),
                      const SizedBox(height: 2),
                      OmniText(ot(ins.title),
                          style: _ts(17, FontWeight.w700, tone.text,
                              height: 1.2)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_totalBe(report) <= 0) ...[
            const SizedBox(height: 10),
            _IosTintButton(
                text: 'Bingung Break-Even ROAS? Hitung di sini',
                icon: CupertinoIcons.plus_slash_minus,
                kind: _ToneKind.orange,
                onTap: () => setState(() => _beOpen = true)),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final AdsVerdict v in AdsVerdict.values)
                if ((counts[v] ?? 0) > 0)
                  _IosChip(
                      text: '${counts[v]} ${ot(_adsVerdictShort(v))}',
                      kind: _adsVerdictKind(v)),
            ],
          ),
          const SizedBox(height: 12),
          _IosInsetList(children: [
            _IosListRow(
                icon: CupertinoIcons.money_dollar_circle,
                kind: _ToneKind.red,
                label: 'Total Biaya',
                value: _adsRp(t.cost)),
            _IosListRow(
                icon: CupertinoIcons.tag,
                kind: _ToneKind.green,
                label: 'Total Omzet Iklan',
                value: _adsRp(t.gmv)),
            if (net != null)
              _IosListRow(
                  icon: CupertinoIcons.money_dollar_circle,
                  kind: net >= 0 ? _ToneKind.green : _ToneKind.red,
                  label: 'Estimasi Laba Bersih',
                  value: '${net >= 0 ? '+ ' : '- '}${_adsRp(net.abs())}'),
          ]),
          const SizedBox(height: 12),
          _statGrid(t),
          if (report.days > 0) ...[
            const SizedBox(height: 10),
            OmniText(
                ot('Rata-rata per hari (${report.days} hari): biaya '
                    '${_adsRp(t.cost / report.days)} • omzet '
                    '${_adsRp(t.gmv / report.days)} • '
                    '${(t.orders / report.days).toStringAsFixed(1)} order'),
                style: _ts(12.5, FontWeight.w500, ios.label2, height: 1.3)),
          ],
          if (leaked > 0 && t.cost > 0) ...[
            const SizedBox(height: 10),
            OmniText(
                ot('Iklan boncos menghabiskan ${_adsRp(leaked)} '
                    '(${(leaked / t.cost * 100).toStringAsFixed(0)}% dari total biaya).'),
                style: _ts(13, FontWeight.w600, ios.tone(_ToneKind.red).text,
                    height: 1.3)),
          ],
          if (ins.findings.isNotEmpty) ...[
            const SizedBox(height: 14),
            const _IosGroupLabel(text: 'Temuan'),
            const SizedBox(height: 8),
            _lines(ios, ins.findings, CupertinoIcons.chart_bar, _ToneKind.blue),
          ],
          if (ins.actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            const _IosGroupLabel(text: 'Saran'),
            const SizedBox(height: 8),
            _lines(
                ios, ins.actions, CupertinoIcons.lightbulb, _ToneKind.orange),
          ],
        ],
      ),
    );
  }

  Widget _actionsRow(AdsReport report) {
    final void Function(AdsReportRow row)? apply = widget.onApply;
    return Row(
      children: [
        if (apply != null) ...[
          Expanded(
            child: _IosTintButton(
                text: 'Isi Total ke Audit',
                icon: CupertinoIcons.arrow_down_circle,
                kind: _ToneKind.blue,
                onTap: () => apply(report.total)),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: _IosTintButton(
              text: 'Salin Ringkasan',
              icon: CupertinoIcons.doc_on_doc,
              kind: _ToneKind.green,
              onTap: () => unawaited(_copy(report))),
        ),
      ],
    );
  }

  // ── daftar iklan ──────────────────────────────────────────────────
  Widget _listHeader(_Ios ios, int count) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _IosGroupLabel(text: 'Per Iklan ($count)'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _AdsPill(
                text: 'Biaya terbesar',
                active: _sort == _AdsSort.cost,
                onTap: () => setState(() => _sort = _AdsSort.cost)),
            _AdsPill(
                text: 'ROAS tertinggi',
                active: _sort == _AdsSort.roasHigh,
                onTap: () => setState(() => _sort = _AdsSort.roasHigh)),
            _AdsPill(
                text: 'ROAS terendah',
                active: _sort == _AdsSort.roasLow,
                onTap: () => setState(() => _sort = _AdsSort.roasLow)),
            _AdsPill(
                text: 'Order terbanyak',
                active: _sort == _AdsSort.orders,
                onTap: () => setState(() => _sort = _AdsSort.orders)),
          ],
        ),
      ],
    );
  }

  Widget _miniMetric(_Ios ios, String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _IosTip(
              label: label,
              tap: false,
              child: OmniText(ot(label),
                  style: _ts(11.5, FontWeight.w500, ios.label2))),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: OmniText(value,
                maxLines: 1,
                style: _ts(13.5, FontWeight.w700, ios.label, tabular: true)),
          ),
        ],
      ),
    );
  }

  Widget _adDetail(
      _Ios ios, AdsReportRow r, AdsInsight ins, _ToneKind kind) {
    final Widget insight = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OmniText(ot(ins.title),
            style: _ts(14.5, FontWeight.w700, ios.tone(kind).text)),
        const SizedBox(height: 8),
        if (ins.findings.isNotEmpty)
          _lines(ios, ins.findings, CupertinoIcons.chart_bar, _ToneKind.blue),
        if (ins.actions.isNotEmpty)
          _lines(ios, ins.actions, CupertinoIcons.lightbulb, _ToneKind.orange),
      ],
    );
    final void Function(AdsReportRow row)? applyFn = widget.onApply;
    final Widget apply = applyFn == null
        ? const SizedBox.shrink()
        : _IosTintButton(
            text: 'Isi ke Panel Audit',
            icon: CupertinoIcons.arrow_down_circle,
            kind: _ToneKind.blue,
            onTap: () => applyFn(r));

    final Widget layout = LayoutBuilder(builder: (BuildContext ctx, BoxConstraints c) {
      if (c.maxWidth >= 620) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: _statGrid(r)),
                const SizedBox(width: 16),
                Expanded(flex: 6, child: insight),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(width: 240, child: apply),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statGrid(r),
          const SizedBox(height: 12),
          insight,
          const SizedBox(height: 4),
          apply,
        ],
      );
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        layout,
        const SizedBox(height: 10),
        _rowBeSection(ios, r),
      ],
    );
  }

  Widget _adCard(_Ios ios, AdsReportRow r, int no) {
    final AdsInsight ins = _insight(r);
    final _ToneKind kind = _adsVerdictKind(ins.verdict);
    final bool open = identical(_open, r);
    final String sub = <String>[
      if (r.status.isNotEmpty) r.status,
      if (r.bidding.isNotEmpty) r.bidding,
    ].join(' • ');

    // Kartu putih bersih ala iOS; status cukup dari chip di kanan.
    return _AdsHoverCard(
      color: ios.card,
      border: ios.dark ? const Color(0x1FFFFFFF) : const Color(0x14000000),
      onTap: () => setState(() => _open = open ? null : r),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Nomor urut sesuai urutan data di file (tetap walau diurutkan).
              Container(
                width: 32,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: _sq(ios.field, 10),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: OmniText('$no',
                      maxLines: 1,
                      style: _ts(14, FontWeight.w700, ios.label2, tabular: true)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OmniText(r.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(15, FontWeight.w700, ios.label,
                            height: 1.25)),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      OmniText(ot(sub),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _ts(12, FontWeight.w500, ios.label2)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _IosChip(text: ot(_adsVerdictShort(ins.verdict)), kind: kind),
              const SizedBox(width: 4),
              Icon(open ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                  size: _ico(context, 18), color: ios.label2),
            ],
          ),
          const SizedBox(height: 12),
          Container(height: 0.5, color: ios.sep),
          const SizedBox(height: 10),
          Row(
            children: [
              _miniMetric(ios, 'Biaya', _adsRp(r.cost)),
              _miniMetric(ios, 'Omzet', _adsRp(r.gmv)),
              _miniMetric(ios, 'ROAS', '${r.roas.toStringAsFixed(2)}x'),
              _miniMetric(ios, 'Order', _adsInt(r.orders)),
            ],
          ),
          if (open) ...[
            const SizedBox(height: 12),
            _adDetail(ios, r, ins, kind),
          ],
        ],
      ),
    );
  }

  List<Widget> _adCards(_Ios ios, AdsReport report) {
    final List<AdsReportRow> rows = _sortedRows(report);
    return <Widget>[
      _listHeader(ios, rows.length),
      const SizedBox(height: 10),
      for (final AdsReportRow r in rows) ...[
        _adCard(ios, r, report.rows.indexOf(r) + 1),
        const SizedBox(height: 10),
      ],
    ];
  }

  // ── keadaan awal (belum ada file) ──────────────────────────────────
  Widget _pickCard(_Ios ios) {
    return _IosCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(
            child: _IosIconTile(
                icon: CupertinoIcons.doc_text,
                kind: _ToneKind.purple,
                size: 56),
          ),
          const SizedBox(height: 16),
          OmniText(ot('Baca Laporan Iklan'),
              textAlign: TextAlign.center,
              style: _ts(22, FontWeight.w700, ios.label, letterSpacing: -0.3)),
          const SizedBox(height: 6),
          OmniText(
              ot('Muat file laporan iklan dari Seller Centre. Semua iklan '
                  'dibaca sekaligus lalu dinilai: sehat, waspada, atau '
                  'boncos, lengkap dengan saran perbaikan.'),
              textAlign: TextAlign.center,
              style: _ts(14, FontWeight.w500, ios.label2, height: 1.35)),
          const SizedBox(height: 14),
          const Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              _IosChip(text: '.xlsx', kind: _ToneKind.neutral),
              _IosChip(text: '.csv', kind: _ToneKind.neutral),
              _IosChip(text: '.tsv', kind: _ToneKind.neutral),
            ],
          ),
          const SizedBox(height: 18),
          _IosPrimaryButton(
              text: _loading ? 'Membaca file...' : 'Pilih File Laporan',
              icon: CupertinoIcons.folder,
              onTap: () => unawaited(_pick())),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _errorBox(ios),
          ],
          const SizedBox(height: 12),
          OmniText(
              ot('Contoh: file "Data Keseluruhan Iklan" hasil unduhan '
                  'dashboard iklan Shopee. File .xls lama: simpan ulang '
                  'dulu sebagai .xlsx.'),
              textAlign: TextAlign.center,
              style: _ts(12, FontWeight.w500, ios.label3, height: 1.3)),
        ],
      ),
    );
  }

  // Desktop (Windows): dua kolom supaya halaman tidak memanjang ke bawah.
  //   kiri  = pilih file + penjelasan break-even
  //   kanan = kalkulator break-even (selalu terbuka)
  Widget _emptyStateWide(_Ios ios, double bottom) {
    final double be = _be;
    void applyWide(double roas, double margin) {
      _applyGlobalBe(roas, margin);
      unawaited(showOmniNotice(context,
          title: 'Break-Even Tersimpan',
          message: 'Batas ROAS ${roas.toStringAsFixed(2)}x akan dipakai '
              'saat membaca laporan.',
          icon: CupertinoIcons.checkmark_circle,
          color: const Color(0xFF34C759)));
    }

    return Scrollbar(
      controller: _mainScroll,
      child: SingleChildScrollView(
        controller: _mainScroll,
        padding: EdgeInsets.fromLTRB(24, 16, 24, bottom),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _pickCard(ios),
                      const SizedBox(height: 12),
                      _IosCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const _IosIconTile(
                                    icon: CupertinoIcons.info_circle,
                                    kind: _ToneKind.blue,
                                    size: 34),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: OmniText(
                                      ot('Apa itu Break-Even ROAS?'),
                                      style: _ts(16, FontWeight.w700,
                                          ios.label,
                                          letterSpacing: -0.2)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            _beExplain(ios, trailingGap: false),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 6,
                  child: _IosCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const _IosIconTile(
                                icon: CupertinoIcons.plus_slash_minus,
                                kind: _ToneKind.orange,
                                size: 34),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  OmniText(ot('Hitung Break-Even ROAS'),
                                      style: _ts(16, FontWeight.w700,
                                          ios.label,
                                          letterSpacing: -0.2)),
                                  const SizedBox(height: 2),
                                  OmniText(
                                      ot(be > 0
                                          ? 'Batas impas saat ini ${be.toStringAsFixed(2)}x'
                                          : 'Batas ROAS agar iklan tidak rugi'),
                                      style: _ts(12.5, FontWeight.w500,
                                          ios.label2)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _AdsBeCalc(onApply: applyWide),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState(_Ios ios, double side, double bottom,
      {bool wide = false}) {
    if (wide) return _emptyStateWide(ios, bottom);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(side, 16, side, bottom),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _pickCard(ios),
              const SizedBox(height: 12),
              _beHelperCard(ios),
            ],
          ),
        ),
      ),
    );
  }

  // ── layout ─────────────────────────────────────────────────────────
  Widget _wideLayout(_Ios ios, AdsReport report, double bottom) {
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 12, 24, bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 400,
            child: Scrollbar(
              controller: _leftScroll,
              child: ListView(
                controller: _leftScroll,
                padding: const EdgeInsets.only(right: 10, bottom: 8),
                children: [
                  _sourceCard(ios, report),
                  const SizedBox(height: 12),
                  _beHelperCard(ios),
                  const SizedBox(height: 12),
                  _overviewCard(ios, report),
                  const SizedBox(height: 12),
                  _actionsRow(report),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Scrollbar(
              controller: _rightScroll,
              child: ListView(
                controller: _rightScroll,
                padding: const EdgeInsets.only(right: 10, bottom: 8),
                children: _adCards(ios, report),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _narrowLayout(
      _Ios ios, AdsReport report, double side, double bottom) {
    return ListView(
      controller: _mainScroll,
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(side, 10, side, bottom),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sourceCard(ios, report),
                const SizedBox(height: 12),
                _beHelperCard(ios),
                const SizedBox(height: 12),
                _overviewCard(ios, report),
                const SizedBox(height: 12),
                _actionsRow(report),
                const SizedBox(height: 18),
                ..._adCards(ios, report),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final _Ios ios = _Ios.of(context);
    return LayoutBuilder(builder: (BuildContext ctx, BoxConstraints c) {
      final bool wide = c.maxWidth >= 860;
      final double side = c.maxWidth < 420 ? 12 : 16;
      final double kb = MediaQuery.viewInsetsOf(context).bottom;
      final bool portrait =
          MediaQuery.orientationOf(context) == Orientation.portrait;
      // portrait HP: sisakan ruang untuk dock navigasi bawah (sama dengan
      // halaman kalkulator); desktop / landscape tidak butuh.
      final double bottom =
          wide ? 20 : (kb > 0 ? kb + 28 : (portrait ? 108 : 24));

      final AdsReport? report = _report;
      if (report == null) {
        return _emptyState(ios, side, bottom, wide: wide);
      }
      return wide
          ? _wideLayout(ios, report, bottom)
          : _narrowLayout(ios, report, side, bottom);
    });
  }
}
