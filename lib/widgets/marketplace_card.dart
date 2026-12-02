import 'package:flutter/material.dart';
import '../models/marketplace.dart';

/// Pilihan gaya saat kartu disorot mouse. Ganti [kGayaHover] di bawah.
enum GayaHover {
  /// Bingkai tipis warna brand + ikon naik sedikit (bawaan).
  borderIkon,

  /// Hanya bingkai tipis warna brand.
  border,

  /// Hanya ikon yang membesar sedikit, kartu diam.
  ikon,

  /// Latar kartu berubah jadi warna brand yang sangat tipis.
  warnaLatar,

  /// Gaya lama: kartu membesar + bayangan timbul.
  zoomTimbul,
}

const GayaHover kGayaHover = GayaHover.borderIkon;

class MarketplaceCard extends StatefulWidget {
  final Marketplace marketplace;
  final VoidCallback onTap;
  final GayaHover gaya;

  const MarketplaceCard({
    super.key,
    required this.marketplace,
    required this.onTap,
    this.gaya = kGayaHover,
  });

  @override
  State<MarketplaceCard> createState() => _MarketplaceCardState();
}

class _MarketplaceCardState extends State<MarketplaceCard> {
  bool _hover = false;

  bool get _pakaiBorder =>
      widget.gaya == GayaHover.borderIkon || widget.gaya == GayaHover.border;
  bool get _pakaiIkon =>
      widget.gaya == GayaHover.borderIkon || widget.gaya == GayaHover.ikon;

  @override
  Widget build(BuildContext context) {
    final m = widget.marketplace;
    final cs = Theme.of(context).colorScheme;
    final fallback = Icon(m.fallbackIcon, color: Colors.white, size: 38);
    final zoom = widget.gaya == GayaHover.zoomTimbul;

    final Color latar = widget.gaya == GayaHover.warnaLatar && _hover
        ? Color.alphaBlend(m.color.withValues(alpha: 0.07), cs.surface)
        : cs.surface;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: zoom && _hover ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 150),
        child: Card(
          color: latar,
          elevation: zoom && _hover ? 6 : 0,
          shadowColor: m.color.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: _pakaiBorder && _hover
                  ? m.color.withValues(alpha: 0.6)
                  : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            // matikan overlay abu-abu bawaan supaya gaya di atas yang terlihat
            hoverColor: Colors.transparent,
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSlide(
                    offset: _pakaiIkon && _hover
                        ? const Offset(0, -0.06)
                        : Offset.zero,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: AnimatedScale(
                      scale: _pakaiIkon && _hover ? 1.08 : 1.0,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: m.color,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        clipBehavior: Clip.antiAlias,
                        alignment: Alignment.center,
                        child: m.assetPath == null
                            ? fallback
                            : Image.asset(
                                m.assetPath!,
                                width: 72,
                                height: 72,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => fallback,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    m.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    m.tagline,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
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
