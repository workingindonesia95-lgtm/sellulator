// title_back_button.dart
//
// Letak file: lib/widgets/title_back_button.dart
//
// Panah kembali di SISI KIRI title bar desktop (slot titleBarLeading di
// nav.dart), dipakai bersama layar Bandingkan dan kalkulator tiap brand.
// Di HP tidak ada title bar kustom, jadi layar tetap memakai panah di
// header halamannya sendiri (lihat [titleBackDesktop]).
//
// Pemakaian di State sebuah layar:
//   final TitleBackSlot _titleBack = TitleBackSlot();
//   build():   _titleBack.ensure(this);      // aman dipanggil berulang
//   dispose(): _titleBack.release();
//   header:    if (!titleBackDesktop) IconButton(... panah kembali ...)

import 'dart:async' show Timer;
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/nav.dart' show appNavKey, titleBarExtra, titleBarLeading;

/// true di desktop: panah kembali ada di title bar, bukan di header halaman.
bool get titleBackDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

/// Memasang / mencopot panah kembali di title bar untuk satu layar.
class TitleBackSlot {
  Widget? _w;
  bool _scheduled = false;

  /// Pasang panah (bila belum). Dipanggil dari build; aman diulang, juga
  /// setelah hot reload saat initState tidak dijalankan lagi.
  void ensure(State state) {
    if (!titleBackDesktop) return;
    // Sisa panah di slot kanan dari versi lama (mis. setelah hot reload):
    // buang supaya panah kembali tidak dobel.
    if (titleBarExtra.value is TitleBackButton) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (titleBarExtra.value is TitleBackButton) {
          titleBarExtra.value = null;
        }
      });
    }
    if (_w != null && identical(titleBarLeading.value, _w)) return;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!state.mounted) return;
      _w ??= TitleBackButton(
        onTap: () =>
            (appNavKey.currentState ?? Navigator.of(state.context)).maybePop(),
      );
      titleBarLeading.value = _w;
    });
  }

  /// Copot panah milik layar ini (dipanggil di dispose).
  void release() {
    final mine = _w;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mine != null && identical(titleBarLeading.value, mine)) {
        titleBarLeading.value = null;
      }
    });
  }
}

/// Tombol panah kembali untuk title bar (latar gelap, gaya sama dengan tombol
/// title bar lain). Ukuran tetap 38x34 supaya Row title bar tidak overflow.
///
/// Tooltip "Kembali" digambar sendiri lewat Overlay Navigator utama (seperti
/// menu "Alat"): title bar ada di luar Navigator sehingga Tooltip bawaan
/// Material tidak punya Overlay ("No Overlay widget found"), dan Overlay
/// lokal membuat tooltipnya tertutup isi halaman.
class TitleBackButton extends StatefulWidget {
  const TitleBackButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<TitleBackButton> createState() => _TitleBackButtonState();
}

class _TitleBackButtonState extends State<TitleBackButton> {
  final GlobalKey _key = GlobalKey();
  bool _hover = false;
  OverlayEntry? _tip;
  Timer? _tipTimer;

  void _showTip() {
    if (_tip != null || !mounted) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    final overlay = appNavKey.currentState?.overlay;
    final ob = overlay?.context.findRenderObject();
    if (box == null || !box.hasSize || overlay == null || ob is! RenderBox) {
      return;
    }
    final a =
        (box.localToGlobal(Offset.zero) - ob.localToGlobal(Offset.zero)) &
        box.size;
    final left = math.max(a.left, 8.0);
    final top = math.max(a.bottom + 6, 4.0);
    _tip = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: IgnorePointer(
              child: Material(
                color: const Color(0xEB1C1C1E),
                elevation: 4,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text(
                    'Kembali',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    overlay.insert(_tip!);
  }

  void _hideTip() {
    _tipTimer?.cancel();
    _tip?.remove();
    _tip = null;
  }

  @override
  void dispose() {
    _hideTip();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Kembali',
      child: MouseRegion(
        key: _key,
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          setState(() => _hover = true);
          _tipTimer?.cancel();
          _tipTimer = Timer(const Duration(milliseconds: 350), _showTip);
        },
        onExit: (_) {
          setState(() => _hover = false);
          _hideTip();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _hideTip();
            widget.onTap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 34,
            width: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.arrow_back, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
