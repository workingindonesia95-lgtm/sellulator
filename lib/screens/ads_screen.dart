// ads_screen.dart — menu "Iklan" di Sellulator (dibuka dari kartu Iklan di dashboard).
//
// Membungkus modul Ads lama (ads_module.dart: Ads ROAS + Laporan Iklan) dengan
// cangkang bergaya iOS premium:
//   • judul besar "Iklan" ala iOS (Large Title) + ikon gradasi
//   • tombol kembali kaca (glass) bulat
//   • saklar segmen "Ads ROAS | Laporan Iklan" di bawah judul
//     (otomatis hilang di layar lebar ≥ 1100 px saat kedua panel tampil berdampingan)
//
// Letak file: lib/screens/ads_screen.dart (satu folder dengan ads_module.dart,
// ads_report_page.dart, dan ads_report_reader.dart).

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../app/palette.dart' show isDark, syncPalette;
import '../widgets/title_back_button.dart'
    show TitleBackSlot, titleBackDesktop;
import 'ads_module.dart';

class AdsScreen extends StatefulWidget {
  const AdsScreen({super.key});

  @override
  State<AdsScreen> createState() => _AdsScreenState();
}

class _AdsScreenState extends State<AdsScreen> {
  /// 0 = Ads ROAS, 1 = Laporan Iklan (dibagi antara saklar di header & modul).
  final ValueNotifier<int> _section = ValueNotifier<int>(0);

  // Desktop: panah kembali ada di sisi kiri title bar (bukan tombol kaca).
  final TitleBackSlot _titleBack = TitleBackSlot();

  @override
  void dispose() {
    _titleBack.release();
    _section.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    _titleBack.ensure(this);
    final bool dark = isDark;
    final Color bg = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _LargeTitleHeader(dark: dark, section: _section),
            Expanded(
              child: AdsCalculatorModule(
                showSectionSwitch: false,
                sectionController: _section,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// HEADER: tombol kembali kaca + judul besar + saklar segmen
// ============================================================================
class _LargeTitleHeader extends StatelessWidget {
  const _LargeTitleHeader({required this.dark, required this.section});

  final bool dark;
  final ValueNotifier<int> section;

  @override
  Widget build(BuildContext context) {
    final Color label = dark ? Colors.white : Colors.black;
    final Color label2 = dark ? const Color(0xFFAEAEB2) : const Color(0xFF5C5C61);
    final Color sep = dark ? const Color(0xFF3A3A3C) : const Color(0xFFD9D9DE);
    final Color bg = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
    // Desktop: tombol kembali sudah di title bar, jadi baris tombol kaca ini
    // dihilangkan dan judul naik.
    final bool canPop = Navigator.of(context).canPop() && !titleBackDesktop;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        // Cahaya oranye sangat tipis di sudut kiri atas: nuansa "premium"
        // tanpa mengganggu keterbacaan.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(bg, const Color(0xFFFF9500), dark ? 0.10 : 0.07)!,
            bg,
          ],
          stops: const [0.0, 0.65],
        ),
        border: Border(bottom: BorderSide(color: sep, width: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (canPop)
            _GlassBackButton(
              dark: dark,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          SizedBox(height: canPop ? 10 : 2),
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFFFB340), Color(0xFFFF7A00)],
                  ),
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(14 * 1.9),
                  ),
                  shadows: [
                    BoxShadow(
                      color: const Color(0xFFFF7A00).withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  CupertinoIcons.chart_bar_alt_fill,
                  size: 24,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Iklan',
                      style: TextStyle(
                        fontSize: 32,
                        height: 1.08,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.9,
                        color: label,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ROAS, break-even & laporan iklan',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.1,
                        color: label2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          // Saklar segmen: otomatis hilang saat modul memakai mode dua panel.
          ValueListenableBuilder<bool>(
            valueListenable: AdsCalculatorModule.twoPaneActive,
            builder: (context, twoPane, _) => twoPane
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: AdsSectionSwitch(
                          controller: section,
                          hanging: false,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Tombol kembali bulat gaya "kaca": latar tembus pandang halus + garis tepi tipis.
class _GlassBackButton extends StatefulWidget {
  const _GlassBackButton({required this.dark, required this.onTap});

  final bool dark;
  final VoidCallback onTap;

  @override
  State<_GlassBackButton> createState() => _GlassBackButtonState();
}

class _GlassBackButtonState extends State<_GlassBackButton> {
  bool _down = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final Color fg = widget.dark ? Colors.white : Colors.black;
    final Color blue =
        widget.dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF);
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
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.94 : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(8, 7, 14, 7),
            decoration: BoxDecoration(
              color: fg.withValues(alpha: _hover ? 0.10 : 0.06),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: fg.withValues(alpha: 0.08), width: 0.75),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.chevron_left, size: 17, color: blue),
                const SizedBox(width: 2),
                Text(
                  'Kembali',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    letterSpacing: -0.2,
                    color: blue,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
