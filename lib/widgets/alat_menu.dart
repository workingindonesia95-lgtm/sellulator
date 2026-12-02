// alat_menu.dart — menu "Alat" untuk kalkulator tiap brand (Shopee, Lazada,
// TikTok Shop, Blibli, Akulaku, dst.).
//
// Tampilan: teks "Alat" saja (tanpa panah). Dropdown 3 pilihan — Retur, Voucher,
// Berat Volum — MUNCUL SAAT MOUSE MENYENTUH teks (tanpa klik) dan menutup sendiri
// begitu mouse keluar dari teks maupun dropdown. Di layar sentuh (tanpa hover),
// ketuk "Alat" untuk membuka; ketuk di luar untuk menutup.
//
// Pilihan dibuka sebagai POPUP KECIL di tengah layar (gaya sama dengan popup
// Pengaturan), bukan halaman penuh. Layar aslinya (alat_bantu.dart) dipakai
// apa adanya di dalam popup.
//
// Pemakaian:
//   • Header halaman:  const AlatMenuButton()
//   • Title bar desktop (titleBarExtra): const AlatMenuButton(onDark: true)
//
// Letak file: lib/widgets/alat_menu.dart

import 'dart:async' show Timer;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/nav.dart' show appNavKey;
import '../app/palette.dart'
    show cLine, cSub, cSurface, cSurface2, cText, syncPalette;
import '../calculators/alat_bantu.dart';

enum AlatTool { retur, voucher, beratVolum }

extension _AlatToolX on AlatTool {
  String get label => switch (this) {
    AlatTool.retur => 'Retur',
    AlatTool.voucher => 'Voucher',
    AlatTool.beratVolum => 'Berat Volum',
  };

  String get tagline => switch (this) {
    AlatTool.retur => 'Dampak retur ke laba',
    AlatTool.voucher => 'Simulasi laba dengan voucher',
    AlatTool.beratVolum => 'Berat volumetrik & ongkir',
  };

  IconData get icon => switch (this) {
    AlatTool.retur => Icons.assignment_return_rounded,
    AlatTool.voucher => Icons.local_offer_rounded,
    AlatTool.beratVolum => Icons.inventory_2_rounded,
  };

  Color get color => switch (this) {
    AlatTool.retur => const Color(0xFFE5484D),
    AlatTool.voucher => const Color(0xFF14B8A6),
    AlatTool.beratVolum => const Color(0xFF3B82F6),
  };

  Widget get screen => switch (this) {
    AlatTool.retur => const ReturCalculatorScreen(),
    AlatTool.voucher => const VoucherSimulatorScreen(),
    AlatTool.beratVolum => const BeratVolumScreen(),
  };
}

/// Konteks yang aman untuk membuka popup. Title bar desktop berada DI ATAS
/// Navigator, jadi dipakai [appNavKey] bila ada.
BuildContext _navContext(BuildContext fallback) =>
    appNavKey.currentContext ?? fallback;

// ============================================================================
// TEKS "Alat" + DROPDOWN SAAT HOVER
// ============================================================================
class AlatMenuButton extends StatefulWidget {
  const AlatMenuButton({super.key, this.onDark = false});

  /// true → untuk latar gelap/gradasi (title bar): teks putih.
  final bool onDark;

  @override
  State<AlatMenuButton> createState() => _AlatMenuButtonState();
}

class _AlatMenuButtonState extends State<AlatMenuButton> {
  final _key = GlobalKey();
  OverlayEntry? _entry;
  Timer? _closeTimer;
  bool _hover = false;

  bool get _isOpen => _entry != null;

  @override
  void dispose() {
    _closeTimer?.cancel();
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  void _cancelClose() => _closeTimer?.cancel();

  void _scheduleClose() {
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 220), _close);
  }

  void _close() {
    _closeTimer?.cancel();
    _entry?.remove();
    _entry = null;
    if (mounted) setState(() {});
  }

  void _openTool(AlatTool tool) {
    final ctx = _navContext(context);
    _close();
    showAlatTool(ctx, tool);
  }

  /// [modal] true (ketuk di layar sentuh) → ada lapisan tangkap-ketuk di luar.
  void _show({required bool modal}) {
    if (_entry != null) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Navigator.of(
      _navContext(context),
      rootNavigator: true,
    ).overlay;
    final ob = overlay?.context.findRenderObject();
    if (box == null || !box.hasSize || overlay == null || ob is! RenderBox) {
      return;
    }
    // Koordinat layar → koordinat area Navigator (title bar ada di atasnya).
    final a =
        (box.localToGlobal(Offset.zero) - ob.localToGlobal(Offset.zero)) &
        box.size;
    final size = ob.size;
    final w = math.min(250.0, size.width - 24);
    final left = (a.right - w)
        .clamp(12.0, math.max(12.0, size.width - w - 12))
        .toDouble();
    final top = math.max(a.bottom + 4, 4.0);

    _entry = OverlayEntry(
      builder: (_) {
        syncPalette(context);
        return Stack(
          children: [
            if (modal)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                ),
              ),
            Positioned(
              left: left,
              top: top,
              width: w,
              child: MouseRegion(
                onEnter: (_) => _cancelClose(),
                onExit: (_) => _scheduleClose(),
                child: _DropdownCard(onPick: _openTool),
              ),
            ),
          ],
        );
      },
    );
    overlay.insert(_entry!);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    final fg = widget.onDark ? Colors.white : cText;
    final hoverBg = widget.onDark
        ? Colors.white.withValues(alpha: 0.16)
        : cSurface2;
    final lit = _hover || _isOpen;
    return MouseRegion(
      key: _key,
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        _cancelClose();
        _show(modal: false);
      },
      onExit: (_) {
        setState(() => _hover = false);
        _scheduleClose();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Layar sentuh: tidak ada hover → ketuk untuk membuka.
        onTap: () {
          if (!_isOpen) _show(modal: true);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: lit ? hoverBg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            'Alat',
            style: TextStyle(
              color: fg,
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
// KARTU DROPDOWN
// ============================================================================
class _DropdownCard extends StatelessWidget {
  const _DropdownCard({required this.onPick});
  final void Function(AlatTool) onPick;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.scale(
          scale: 0.96 + 0.04 * v,
          alignment: Alignment.topRight,
          child: child,
        ),
      ),
      child: Material(
        color: cSurface,
        elevation: 10,
        shadowColor: const Color(0x55000000),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cLine, width: 0.5),
          ),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < AlatTool.values.length; i++) ...[
                if (i > 0)
                  Divider(height: 0.5, thickness: 0.5, indent: 52, color: cLine),
                _DropItem(
                  tool: AlatTool.values[i],
                  onTap: () => onPick(AlatTool.values[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DropItem extends StatelessWidget {
  const _DropItem({required this.tool, required this.onTap});
  final AlatTool tool;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: tool.color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(tool.icon, size: 17, color: tool.color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tool.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: cText,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    tool.tagline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: cSub),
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

// ============================================================================
// POPUP ALAT (kecil, bukan layar penuh)
// ============================================================================
/// Membuka satu alat sebagai popup di tengah layar.
Future<void> showAlatTool(BuildContext context, AlatTool tool) {
  final navBox = Navigator.of(
    context,
    rootNavigator: true,
  ).context.findRenderObject();
  Size? avail;
  if (navBox is RenderBox && navBox.hasSize) avail = navBox.size;

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tutup ${tool.label}',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 190),
    pageBuilder: (ctx, _, __) {
      final size = avail ?? MediaQuery.of(ctx).size;
      final w = math.max(300.0, math.min(520.0, size.width - 48));
      final h = math.max(360.0, math.min(720.0, size.height - 80));
      final theme = Theme.of(ctx);
      return Center(
        child: SizedBox(
          width: w,
          height: h,
          child: Container(
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cLine, width: 0.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 40,
                  offset: Offset(0, 16),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            // Layar alat memakai lebar jendela untuk memilih layout → paksa
            // MediaQuery mengikuti ukuran popup supaya tampil mode sempit.
            child: MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                size: Size(w, h),
                padding: EdgeInsets.zero,
                viewPadding: EdgeInsets.zero,
              ),
              child: tool.screen,
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}
