// Menu "Info biaya" di title bar (sebelah ikon Pengaturan) untuk kalkulator satuan.
//
// Berisi daftar artikel resmi marketplace yang menjelaskan tiap biaya. Ketuk salah satu
// -> muncul popup gaya iOS "Buka di browser?" (Tidak / Ya, buka) supaya pengguna bisa
// memastikan sendiri tarif yang dipakai kalkulator sesuai sumber resminya.
//
// Pemakaian (di title bar, lewat titleBarExtra):
//   InfoBiayaButton(
//     sumber: 'Shopee Seller Centre',
//     warna: const Color(0xFFEE4D2D),
//     links: const [LinkBiaya(judul: 'Biaya admin kategori', url: 'https://...')],
//   )

import 'dart:async';
import 'dart:io' show Platform, Process;

import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, CupertinoIcons, showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../app/nav.dart' show appNavKey;
import '../app/palette.dart' show cLine, cMute, cSub, cText, isDark;

/// Satu artikel biaya.
class LinkBiaya {
  const LinkBiaya({required this.judul, required this.url, this.ket});
  final String judul;
  final String url;

  /// Keterangan singkat di bawah judul. Kosong = tampilkan alamat artikel.
  final String? ket;

  /// Alamat singkat (domain saja) untuk ditampilkan; URL asli bisa sangat panjang.
  String get alamat => Uri.tryParse(url)?.host ?? url;
}

/// Hanya satu popover melayang yang aktif pada satu waktu. Pembuka baru memanggil [buka];
/// popover lain yang mendengarkan [aktif] menutup dirinya sendiri.
class PopoverTunggal {
  PopoverTunggal._();
  static final ValueNotifier<Object?> aktif = ValueNotifier<Object?>(null);

  static void buka(Object pemilik) => aktif.value = pemilik;

  static void lepas(Object pemilik) {
    if (identical(aktif.value, pemilik)) aktif.value = null;
  }

  /// Panggil SEBELUM membuka dialog/panel lain (Affiliasi, Alat, dll).
  /// Semua popover melayang yang sedang terbuka akan menutup dirinya.
  static void tutupSemua() => aktif.value = null;
}

/// Tutup dialog / panel melayang (mis. panel Affiliasi) yang sedang terbuka di atas layar.
/// Hanya route popup yang ditutup, halaman kalkulator sendiri tidak ikut tertutup.
void tutupDialogMelayang() {
  PopoverTunggal.tutupSemua();
  appNavKey.currentState?.popUntil(
    (r) => r.isFirst || (r is PageRoute && r.opaque),
  );
}

/// Buka [url] di browser bawaan sistem tanpa paket tambahan. false = gagal.
Future<bool> bukaDiBrowser(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.run('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [url]);
    } else {
      return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

class InfoBiayaButton extends StatefulWidget {
  const InfoBiayaButton({
    super.key,
    required this.links,
    required this.sumber,
    this.warna = const Color(0xFFEE4D2D),
    this.label = 'Info biaya',
  });

  final List<LinkBiaya> links;

  /// Nama sumber resmi, mis. "Shopee Seller Centre".
  final String sumber;

  /// Warna brand untuk ikon di daftar.
  final Color warna;
  final String label;

  @override
  State<InfoBiayaButton> createState() => _InfoBiayaButtonState();
}

class _InfoBiayaButtonState extends State<InfoBiayaButton> {
  bool _hover = false;
  OverlayEntry? _entry;
  Timer? _bukaTimer;
  Timer? _tutupTimer;

  bool get _terbuka => _entry != null;

  @override
  void initState() {
    super.initState();
    PopoverTunggal.aktif.addListener(_cekAktif);
  }

  /// Popover lain dibuka -> menu ini menutup diri (hanya satu yang aktif).
  void _cekAktif() {
    final v = PopoverTunggal.aktif.value;
    if (_terbuka && !identical(v, this)) _tutup();
  }

  void _tutup() {
    _bukaTimer?.cancel();
    _tutupTimer?.cancel();
    _entry?.remove();
    _entry = null;
    PopoverTunggal.lepas(this);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    PopoverTunggal.aktif.removeListener(_cekAktif);
    _bukaTimer?.cancel();
    _tutupTimer?.cancel();
    _entry?.remove();
    _entry = null;
    PopoverTunggal.lepas(this);
    super.dispose();
  }

  // Mouse menyentuh tombol -> menu muncul; mouse meninggalkan tombol & menu -> menutup.
  void _masuk() {
    _tutupTimer?.cancel();
    if (_terbuka) return;
    _bukaTimer?.cancel();
    _bukaTimer = Timer(const Duration(milliseconds: 90), _buka);
  }

  void _keluar() {
    _bukaTimer?.cancel();
    _tutupTimer?.cancel();
    _tutupTimer = Timer(const Duration(milliseconds: 260), _tutup);
  }

  // Title bar digambar di luar Navigator, jadi popover dipasang di overlay Navigator utama.
  void _buka() {
    if (_terbuka || !mounted) return;
    final ov = appNavKey.currentState?.overlay;
    final box = context.findRenderObject();
    final ovBox = ov?.context.findRenderObject();
    if (ov == null || box is! RenderBox || !box.attached || ovBox is! RenderBox) return;
    final lokal = ovBox.globalToLocal(box.localToGlobal(Offset.zero));
    final kanan = (ovBox.size.width - (lokal.dx + box.size.width)).clamp(8.0, 100000.0);
    // Dialog / panel lain (mis. Affiliasi) ditutup dulu: hanya satu yang boleh aktif.
    tutupDialogMelayang();
    _entry = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _tutup,
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            top: 4,
            right: kanan,
            child: MouseRegion(
              onEnter: (_) => _tutupTimer?.cancel(),
              onExit: (_) => _keluar(),
              child: _PopoverInfo(
                links: widget.links,
                sumber: widget.sumber,
                warna: widget.warna,
                onPilih: (l) {
                  _tutup();
                  _konfirmasi(l);
                },
              ),
            ),
          ),
        ],
      ),
    );
    ov.insert(_entry!);
    PopoverTunggal.buka(this);
    setState(() {});
  }

  /// Popup gaya iOS: "Buka di browser?" -> Tidak / Ya, buka.
  Future<void> _konfirmasi(LinkBiaya l) async {
    final ctx = appNavKey.currentContext;
    if (ctx == null) return;
    final ya = await showCupertinoDialog<bool>(
      context: ctx,
      barrierDismissible: true,
      builder: (d) => CupertinoAlertDialog(
        title: const Text('Buka di browser?'),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Artikel “${l.judul}” dari ${widget.sumber} akan dibuka di browser. '
            'Tarif di kalkulator mengacu pada artikel ini.\n\n${l.alamat}',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Tidak'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Ya, buka'),
          ),
        ],
      ),
    );
    if (ya != true) return;
    final ok = await bukaDiBrowser(l.url);
    if (ok) return;
    final c2 = appNavKey.currentContext;
    if (c2 == null) return;
    await showCupertinoDialog<void>(
      context: c2,
      barrierDismissible: true,
      builder: (d) => CupertinoAlertDialog(
        title: const Text('Browser tidak bisa dibuka'),
        content: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Salin alamat artikel lalu tempel di browser kamu.\n\n${l.alamat}'),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(d),
            child: const Text('Tutup'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: l.url));
              Navigator.pop(d);
            },
            child: const Text('Salin link'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final aktif = _hover || _terbuka;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        _masuk();
      },
      onExit: (_) {
        setState(() => _hover = false);
        _keluar();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _tutupTimer?.cancel();
          _buka();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: aktif ? Colors.white.withValues(alpha: _terbuka ? 0.22 : 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.info_circle, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: _terbuka ? 0.5 : 0,
                duration: const Duration(milliseconds: 160),
                child: const Icon(CupertinoIcons.chevron_down, size: 11, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kartu menu gaya iOS (kaca, sudut 14, bayangan dua lapis) berisi daftar artikel.
class _PopoverInfo extends StatelessWidget {
  const _PopoverInfo({
    required this.links,
    required this.sumber,
    required this.warna,
    required this.onPilih,
  });
  final List<LinkBiaya> links;
  final String sumber;
  final Color warna;
  final ValueChanged<LinkBiaya> onPilih;

  @override
  Widget build(BuildContext context) {
    // Warna brand yang sangat gelap (mis. navy Lazada) dicerahkan di tema gelap.
    final tone = (isDark && warna.computeLuminance() < 0.12)
        ? Color.lerp(warna, Colors.white, 0.55)!
        : warna;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * -6), child: child),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          width: 330,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xF52C2C2E) : const Color(0xF7FFFFFF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cLine, width: 0.5),
            boxShadow: [
              BoxShadow(
                color: Color(isDark ? 0x66000000 : 0x38000000),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Color(isDark ? 0x4D000000 : 0x1F000000),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(CupertinoIcons.checkmark_shield_fill, size: 18, color: tone),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sumber resmi $sumber',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cText),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Cek sendiri tarif yang dipakai kalkulator langsung di artikel resminya.',
                            style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              for (final l in links) ...[
                Divider(height: 0.5, thickness: 0.5, color: cLine),
                _BarisLink(link: l, warna: warna, onTap: () => onPilih(l)),
              ],
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarisLink extends StatefulWidget {
  const _BarisLink({required this.link, required this.warna, required this.onTap});
  final LinkBiaya link;
  final Color warna;
  final VoidCallback onTap;

  @override
  State<_BarisLink> createState() => _BarisLinkState();
}

class _BarisLinkState extends State<_BarisLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final l = widget.link;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          color: _hover ? widget.warna.withValues(alpha: 0.08) : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.judul,
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cText),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      l.ket ?? l.alamat,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: cSub),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(CupertinoIcons.arrow_up_right_square, size: 16, color: cMute),
            ],
          ),
        ),
      ),
    );
  }
}
