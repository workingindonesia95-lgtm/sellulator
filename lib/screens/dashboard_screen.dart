import 'package:flutter/material.dart';
import '../app/settings.dart';
import '../app/theme.dart';
import '../calculators/akulaku_calculator.dart';
import '../calculators/blibli_calculator.dart';
import '../calculators/bundling_calc.dart';
import '../calculators/hitung_massal.dart';
import '../calculators/lazada_calculator.dart';
import '../calculators/perbandingan.dart';
import '../calculators/shopee_calculator.dart';
import '../calculators/tiktokshop_calculator.dart';
import '../models/marketplace.dart';
import '../widgets/marketplace_card.dart';
import 'ads_screen.dart';

import 'marketplace_screen.dart';
import 'settings_screen.dart';

/// Alat yang sudah dipindah ke menu "Alat" di dalam kalkulator tiap brand.
const _movedTools = {'retur', 'voucher', 'berat_volum'};

/// Marketplace yang disembunyikan dari dashboard (cocok dengan id atau nama, huruf kecil).
const _hiddenMarketplaces = {'toco'};

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  void _open(BuildContext context, Widget page) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  /// Brand yang punya menu Bundling dan Hitung Massal.
  static const _bundlingIds = {
    'shopee',
    'lazada',
    'tiktok',
    'tiktokshop',
    'tiktok_shop',
    'blibli',
    'akulaku',
  };

  /// Halaman bundling per brand (semua brand memakai BundlingScreen).
  Widget _bundlingPage(Marketplace m) =>
      BundlingScreen(brandId: bundlingIdBrand(m.id));

  /// Halaman Hitung Massal untuk satu brand (pilihan brand di layar dikunci).
  Widget _massalPage(Marketplace m) =>
      HitungMassalScreen(brand: bundlingIdBrand(m.id));

  Future<void> _pilihBrandMassal(BuildContext context) => _pilihBrand(
    context,
    judul: 'Hitung Massal',
    sub: 'Pilih marketplace untuk menghitung banyak produk dari Excel.',
    halaman: _massalPage,
  );

  Future<void> _pilihBrandBundling(BuildContext context) => _pilihBrand(
    context,
    judul: 'Hitung Bundling',
    sub: 'Pilih marketplace untuk menghitung paket bundling.',
    halaman: _bundlingPage,
  );

  /// Dialog pilih marketplace (dipakai Hitung Massal dan Hitung Bundling).
  Future<void> _pilihBrand(
    BuildContext context, {
    required String judul,
    required String sub,
    required Widget Function(Marketplace) halaman,
  }) {
    final brands = kMarketplaces
        .where((m) => _bundlingIds.contains(m.id.toLowerCase()))
        .toList();
    return showDialog<void>(
      context: context,
      barrierDismissible: true, // ketuk di luar = tutup
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            judul,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            sub,
                            style: const TextStyle(color: Color(0xFF8E8E93)),
                          ),
                        ],
                      ),
                    ),
                    _TombolTutup(onTap: () => Navigator.of(ctx).pop()),
                  ],
                ),
                const SizedBox(height: 20),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        for (final m in brands)
                          SizedBox(
                            width: 200,
                            height: 210,
                            child: MarketplaceCard(
                              marketplace: m,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _open(context, halaman(m));
                              },
                            ),
                          ),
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

  void _openTool(BuildContext context, Marketplace t) {
    switch (t.id) {
      case 'ads':
        _open(context, const AdsScreen());
        break;
      case 'compare':
        _open(context, const PerbandinganScreen());
        break;
      case 'settings':
        showSettingsPopup(context);
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const _Header(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(40, 28, 40, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Section(
                    title: 'Pilih Marketplace',
                    subtitle:
                        'Hitung biaya admin, komisi, dan profit bersih per platform.',
                    // Toco disembunyikan dari dashboard (hapus dari _hiddenMarketplaces untuk menampilkan lagi).
                    items: kMarketplaces
                        .where(
                          (m) =>
                              !_hiddenMarketplaces.contains(m.id.toLowerCase()) &&
                              !_hiddenMarketplaces.contains(m.name.toLowerCase()),
                        )
                        .toList(),
                    onTap: (m) => _open(
                      context,
                      m.id == 'shopee'
                          ? const ShopeeCalculatorScreen()
                          : m.id == 'lazada'
                          ? const LazadaCalculatorScreen()
                          : m.id == 'blibli'
                          ? const BlibliCalculatorScreen()
                          : m.id == 'akulaku'
                          ? const AkulakuCalculatorScreen()
                          : (m.id == 'tiktok' ||
                                m.id == 'tiktokshop' ||
                                m.id == 'tiktok_shop')
                          ? const TikTokCalculatorScreen()
                          : MarketplaceScreen(marketplace: m),
                    ),
                  ),
                  const SizedBox(height: 32),
                  _AlatHitungSection(
                    onMassal: () => _pilihBrandMassal(context),
                    onBundling: () => _pilihBrandBundling(context),
                  ),
                  const SizedBox(height: 32),
                  _Section(
                    title: 'Alat Bantu',
                    subtitle:
                        'Hitung iklan, bandingkan profit, dan atur aplikasi.',
                    // Retur, Voucher, Berat Volum pindah ke menu "Alat" di tiap kalkulator.
                    items: kTools
                        .where((t) => !_movedTools.contains(t.id))
                        .toList(),
                    onTap: (t) => _openTool(context, t),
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

/// Bagian "Alat Hitung": kartu bergaya sama dengan "Alat Bantu".
class _AlatHitungSection extends StatelessWidget {
  final VoidCallback onMassal;
  final VoidCallback onBundling;

  const _AlatHitungSection({required this.onMassal, required this.onBundling});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Alat Hitung',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Hitung banyak produk dari Excel atau gabungkan jadi paket bundling.',
          style: TextStyle(color: Color(0xFF8E8E93)),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 20,
          runSpacing: 20,
          children: [
            _AlatHitungCard(
              aset: 'assets/images/alat_massal.png',
              judul: 'Upload Excel / CSV',
              sub: 'Hitung ratusan SKU sekaligus dari file Excel atau CSV.',
              warna: const Color(0xFF2FB67C),
              onTap: onMassal,
            ),
            _AlatHitungCard(
              aset: 'assets/images/alat_bundling.png',
              judul: 'Paket & Bundling',
              sub: 'Hitung harga, potongan, dana cair, dan laba paket per platform.',
              warna: const Color(0xFF7B5CE6),
              onTap: onBundling,
            ),
          ],
        ),
      ],
    );
  }
}

class _AlatHitungCard extends StatefulWidget {
  final String aset;
  final String judul;
  final String sub;
  final Color warna;
  final VoidCallback onTap;

  const _AlatHitungCard({
    required this.aset,
    required this.judul,
    required this.sub,
    required this.warna,
    required this.onTap,
  });

  @override
  State<_AlatHitungCard> createState() => _AlatHitungCardState();
}

class _AlatHitungCardState extends State<_AlatHitungCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Efek hover sama dengan MarketplaceCard (border warna + ikon naik sedikit).
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: SizedBox(
        width: 240,
        height: 210,
        child: Material(
          color: cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: _hover
                  ? widget.warna.withValues(alpha: 0.6)
                  : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            hoverColor: Colors.transparent,
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSlide(
                    offset: _hover ? const Offset(0, -0.06) : Offset.zero,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: AnimatedScale(
                      scale: _hover ? 1.08 : 1.0,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      child: Image.asset(widget.aset,
                          width: 72,
                          height: 72,
                          filterQuality: FilterQuality.high),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    widget.judul,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.sub,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11.5, color: Color(0xFF8E8E93)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tombol X: abu-abu, berubah merah saat disentuh / disorot mouse.
class _TombolTutup extends StatefulWidget {
  final VoidCallback onTap;

  const _TombolTutup({required this.onTap});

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
              color: _aktif
                  ? merah.withValues(alpha: 0.14)
                  : const Color(0xFF8E8E93).withValues(alpha: 0.14),
            ),
            child: Icon(
              Icons.close_rounded,
              size: 19,
              color: _aktif ? merah : const Color(0xFF8E8E93),
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Marketplace> items;
  final void Function(Marketplace) onTap;

  const _Section({
    required this.title,
    required this.subtitle,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: Color(0xFF8E8E93))),
        const SizedBox(height: 20),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 240,
            mainAxisExtent: 210,
            crossAxisSpacing: 20,
            mainAxisSpacing: 20,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => MarketplaceCard(
            marketplace: items[i],
            onTap: () => onTap(items[i]),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.instance,
      builder: (context, _) {
        final name = AppSettings.instance.userName.trim();
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 22),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [AppTheme.navy, AppTheme.primary],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
          ),
          child: Row(
            children: [
              Image.asset('assets/images/logo.png', width: 64, height: 64),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Sellulator',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    Text(
                      name.isEmpty
                          ? 'Kalkulator biaya admin multi marketplace'
                          : 'Halo, $name · kalkulator biaya admin multi marketplace',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
