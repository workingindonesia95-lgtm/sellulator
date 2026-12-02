// ios_toast.dart
//
// Letak file: lib/widgets/ios_toast.dart
//
// Notifikasi gaya iOS (banner kaca melayang di atas) pengganti SnackBar.
// Hanya memakai Flutter bawaan, tidak bergantung pada file lain.
//
// Pemakaian:
//   showIosToast(context, 'Template Shopee tersimpan', detail: path);
//   showIosToast(context, 'Gagal menyimpan', jenis: IosToastJenis.galat);
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

enum IosToastJenis { sukses, info, peringatan, galat }

OverlayEntry? _toastAktif;

void showIosToast(
  BuildContext context,
  String judul, {
  String? detail,
  IosToastJenis jenis = IosToastJenis.sukses,
  String? aksiLabel,
  VoidCallback? onAksi,
  Duration durasi = const Duration(milliseconds: 3200),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  _toastAktif?.remove();
  _toastAktif = null;

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _IosToast(
      judul: judul,
      detail: detail,
      jenis: jenis,
      aksiLabel: aksiLabel,
      onAksi: onAksi,
      durasi: durasi,
      onSelesai: () {
        if (identical(_toastAktif, entry)) {
          entry.remove();
          _toastAktif = null;
        }
      },
    ),
  );
  _toastAktif = entry;
  overlay.insert(entry);
}

class _IosToast extends StatefulWidget {
  const _IosToast({
    required this.judul,
    required this.jenis,
    required this.durasi,
    required this.onSelesai,
    this.detail,
    this.aksiLabel,
    this.onAksi,
  });

  final String judul;
  final String? detail;
  final IosToastJenis jenis;
  final String? aksiLabel;
  final VoidCallback? onAksi;
  final Duration durasi;
  final VoidCallback onSelesai;

  @override
  State<_IosToast> createState() => _IosToastState();
}

class _IosToastState extends State<_IosToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    reverseDuration: const Duration(milliseconds: 220),
  );
  Timer? _timer;
  bool _tutup = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _timer = Timer(widget.durasi, _keluar);
  }

  Future<void> _keluar() async {
    if (_tutup || !mounted) return;
    _tutup = true;
    _timer?.cancel();
    await _c.reverse();
    widget.onSelesai();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  (IconData, Color) get _ikon => switch (widget.jenis) {
    IosToastJenis.sukses => (
      CupertinoIcons.checkmark_alt_circle_fill,
      const Color(0xFF34C759),
    ),
    IosToastJenis.info => (
      CupertinoIcons.info_circle_fill,
      const Color(0xFF0A84FF),
    ),
    IosToastJenis.peringatan => (
      CupertinoIcons.exclamationmark_triangle_fill,
      const Color(0xFFFF9F0A),
    ),
    IosToastJenis.galat => (
      CupertinoIcons.xmark_circle_fill,
      const Color(0xFFFF453A),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final gelap = Theme.of(context).brightness == Brightness.dark;
    final (ikon, warnaIkon) = _ikon;
    final latar = gelap
        ? const Color(0xFF2C2C2E).withValues(alpha: 0.78)
        : Colors.white.withValues(alpha: 0.80);
    final tepi = gelap
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.06);
    final teksUtama = gelap ? Colors.white : const Color(0xFF1C1C1E);
    final teksSub = gelap ? const Color(0xFFAEAEB2) : const Color(0xFF6C6C70);

    final kurva = CurvedAnimation(
      parent: _c,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Positioned(
      top: 56, // di bawah title bar
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: _tutup,
        child: Align(
          alignment: Alignment.topCenter,
          child: FadeTransition(
            opacity: kurva,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.6),
                end: Offset.zero,
              ).animate(kurva),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  type: MaterialType.transparency,
                  child: GestureDetector(
                    onTap: _keluar, // ketuk untuk menutup
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: gelap ? 0.40 : 0.14,
                            ),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                            decoration: BoxDecoration(
                              color: latar,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: tepi, width: 0.5),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(ikon, size: 26, color: warnaIkon),
                                const SizedBox(width: 12),
                                Flexible(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.judul,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: teksUtama,
                                        ),
                                      ),
                                      if (widget.detail != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          widget.detail!,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.25,
                                            color: teksSub,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (widget.aksiLabel != null) ...[
                                  const SizedBox(width: 12),
                                  GestureDetector(
                                    onTap: () {
                                      widget.onAksi?.call();
                                      _keluar();
                                    },
                                    child: Text(
                                      widget.aksiLabel!,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF0A84FF),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
