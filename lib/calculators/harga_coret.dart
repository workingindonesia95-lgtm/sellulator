// Harga coret (markup diskon) untuk kalkulator satuan.
//
// Pasang harga coret lebih tinggi supaya harga jual tampil sebagai diskon. Diskon disarankan
// otomatis dari kategori produk; kalau kurang pas, geser sendiri atau isi harga coret langsung.
// Biaya platform tetap dihitung dari harga jual, bukan dari harga coret, jadi modul ini
// hanya tampilan dan tidak mengubah hitungan laba.
//
// Pemakaian di layar kalkulator:
//   final CoretState _coret = CoretState();                       // di State
//   HargaCoretCard(state: _coret, brand: 'Shopee', sell: sell,
//       kategori: label, onChanged: () => setState(() {}))        // di UI
//   _coret.dispose();                                              // di dispose()

import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../app/palette.dart' show accent, cMute, cSub, cSurface2, cText, isDark;
import 'coret_saran.dart';

const Color _oranye = Color(0xFFFF9500);
const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

/// Rp 1.234.567
String _rupiah(num v) {
  final s = v.round().abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return '${v < 0 ? '-' : ''}Rp$b';
}

/// Angka dari ketikan: "75.000" -> 75000, "1,5" -> 1.5.
double? _angka(String t) {
  final s = t.replaceAll(RegExp(r'[^0-9,.\-]'), '');
  if (s.isEmpty) return null;
  return double.tryParse(s.replaceAll('.', '').replaceAll(',', '.'));
}

String _pct0(double v) => v.round().toString();

/// Isian harga coret satu layar kalkulator.
class CoretState {
  /// true = geser diskon %, false = isi harga coret langsung.
  bool pakaiDiskon = true;

  /// false = ikut saran otomatis sesuai kategori.
  bool manual = false;

  /// Nilai geser manual (%).
  double diskon = 0;

  final TextEditingController harga = TextEditingController();

  void reset() {
    pakaiDiskon = true;
    manual = false;
    diskon = 0;
    harga.clear();
  }

  void dispose() => harga.dispose();
}

// Aturan saran diskon per kategori ada di coret_saran.dart (dipakai bersama bundling).

/// Harga coret dari diskon % (geser / saran) atau harga coret yang diisi, relatif ke harga jual.
({double? coret, double? diskon, String? pesan}) hitungCoret(CoretState s, double sell, double efektif) {
  final v = s.pakaiDiskon ? efektif : (_angka(s.harga.text) ?? 0);
  if (v <= 0) return (coret: null, diskon: null, pesan: null);
  if (sell <= 0) return (coret: null, diskon: null, pesan: 'Isi harga jual dulu.');
  if (s.pakaiDiskon) {
    final c = (sell / (1 - (v > kCoretMaks ? kCoretMaks : v) / 100) / 100).ceil() * 100.0;
    return (coret: c, diskon: (1 - sell / c) * 100, pesan: null);
  }
  if (v <= sell) {
    return (coret: null, diskon: null, pesan: 'Harga coret harus lebih tinggi dari harga jual.');
  }
  return (coret: v, diskon: (1 - sell / v) * 100, pesan: null);
}

/// Kartu "Harga coret (markup diskon)": geser diskon / isi harga coret, saran sesuai
/// kategori, dan pratinjau tampilan di marketplace.
class HargaCoretCard extends StatelessWidget {
  const HargaCoretCard({
    super.key,
    required this.state,
    required this.brand,
    required this.sell,
    required this.onChanged,
    this.kategori,
    this.warna,
  });

  final CoretState state;

  /// Nama marketplace untuk teks pratinjau, mis. "Shopee".
  final String brand;

  /// Harga jual per pcs.
  final double sell;

  /// Label kategori terpilih (jalur dipisah ›). null = belum dipilih.
  final String? kategori;

  /// Warna brand marketplace (slider, badge diskon, tombol saran). null = warna aksen app.
  final Color? warna;
  final VoidCallback onChanged;

  void _ubah(VoidCallback f) {
    f();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    // Warna brand; di tema gelap, warna yang terlalu gelap (mis. navy Lazada) dicerahkan
    // supaya slider, angka, dan badge tetap terbaca.
    final dasar = warna ?? accent;
    final w = (isDark && dasar.computeLuminance() < 0.12)
        ? Color.lerp(dasar, Colors.white, 0.55)!
        : dasar;
    final saran = saranCoretKategori(kategori);
    final efektif = state.manual ? state.diskon : (saran?.pct ?? 0);
    final cr = hitungCoret(state, sell, efektif);

    // Catatan kalau diskon di luar kisaran wajar kategori.
    Widget? catatanWajar() {
      final d = cr.diskon;
      if (saran == null || d == null) return null;
      String? teks;
      if (d > saran.max) {
        teks = 'Diskon ${d.round()}% di atas kisaran wajar kategori (${saran.min.round()}–${saran.max.round()}%). '
            'Pembeli bisa curiga harga coret hanya akal-akalan.';
      } else if (d < saran.min) {
        teks = 'Diskon ${d.round()}% di bawah kisaran wajar kategori (${saran.min.round()}–${saran.max.round()}%). '
            'Daya tarik promonya mungkin kurang terasa.';
      }
      if (teks == null) return null;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline_rounded, size: 15, color: _oranye),
            const SizedBox(width: 6),
            Expanded(child: Text(teks, style: const TextStyle(fontSize: 11.5, height: 1.35, color: _oranye))),
          ],
        ),
      );
    }

    Widget pratinjau() {
      if (cr.coret != null && cr.diskon != null && sell > 0) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: w.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tampilan di $brand', style: TextStyle(fontSize: 11.5, color: cMute)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _rupiah(sell),
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: w, fontFeatures: _tabular),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _rupiah(cr.coret!),
                    style: TextStyle(
                      fontSize: 14,
                      color: cMute,
                      decoration: TextDecoration.lineThrough,
                      fontFeatures: _tabular,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: w, borderRadius: BorderRadius.circular(5)),
                    child: Text(
                      '-${_pct0(cr.diskon!)}%',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Pembeli membayar ${_rupiah(sell)}. Biaya platform tetap dihitung dari harga jual, bukan dari harga coret.',
                style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute),
              ),
            ],
          ),
        );
      }
      return Text(
        cr.pesan ??
            (state.pakaiDiskon
                ? 'Diskon 0% berarti tanpa harga coret. Geser untuk memasang diskon tampil.'
                : 'Isi harga coret yang ingin dipasang, diskon dihitung otomatis dari harga jual.'),
        style: TextStyle(fontSize: 12, height: 1.35, color: cr.pesan != null ? _oranye : cMute),
      );
    }

    Widget kotakSaran() {
      final dipakai = !state.manual || (saran != null && efektif == saran.pct);
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(12)),
        child: saran == null
            ? Text(
                'Pilih kategori produk dulu, nanti saran diskon yang menarik pembeli muncul otomatis. '
                'Sementara itu kamu bisa geser sendiri.',
                style: TextStyle(fontSize: 12, height: 1.35, color: cMute),
              )
            : Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, size: 18, color: w),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Saran sesuai kategori: ${saran.pct.round()}%',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: cText),
                        ),
                        const SizedBox(height: 2),
                        Text(saran.alasan, style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute)),
                        const SizedBox(height: 2),
                        Text(
                          'Kisaran wajar: ${saran.min.round()}–${saran.max.round()}%',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: cSub),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (dipakai)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: w.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                      child: Text('Dipakai', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: w)),
                    )
                  else
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: w,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _ubah(() => state.manual = false),
                      child: const Text('Pakai saran', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
      );
    }

    Widget pilihMode() => Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(11)),
      child: Row(
        children: [
          for (final k in const ['diskon', 'harga'])
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _ubah(() {
                  state.pakaiDiskon = k == 'diskon';
                  state.harga.clear();
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: (state.pakaiDiskon ? 'diskon' : 'harga') == k ? w : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Text(
                    k == 'diskon' ? 'Geser diskon %' : 'Isi harga coret',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: (state.pakaiDiskon ? 'diskon' : 'harga') == k ? Colors.white : cSub,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    Widget isiHarga() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Text('Rp', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cMute)),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: state.harga,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              cursorColor: w,
              onChanged: (_) => onChanged(),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: cText),
              decoration: InputDecoration(
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                hintText: 'Harga coret',
                hintStyle: TextStyle(color: cMute),
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Pasang harga coret lebih tinggi supaya harga jual tampil sebagai diskon. '
          'Diskon disarankan otomatis sesuai kategori; kalau kurang pas, geser sendiri.',
          style: TextStyle(fontSize: 12.5, height: 1.35, color: cMute),
        ),
        const SizedBox(height: 12),
        pilihMode(),
        const SizedBox(height: 14),
        if (state.pakaiDiskon) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  'Diskon yang ditampilkan',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cSub),
                ),
              ),
              Text(
                '${efektif.round()}%',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: w, fontFeatures: _tabular),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: w,
              inactiveTrackColor: cMute.withValues(alpha: 0.28),
              thumbColor: w,
              overlayColor: w.withValues(alpha: 0.12),
              trackShape: const RoundedRectSliderTrackShape(),
              tickMarkShape: SliderTickMarkShape.noTickMark,
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: efektif.clamp(0.0, kCoretMaks).toDouble(),
              min: 0,
              max: kCoretMaks,
              divisions: kCoretMaks.round(),
              onChanged: (v) => _ubah(() {
                state.manual = true;
                state.diskon = v.roundToDouble();
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('0% (tanpa coret)', style: TextStyle(fontSize: 11, color: cMute)),
                Text('${kCoretMaks.round()}%', style: TextStyle(fontSize: 11, color: cMute)),
              ],
            ),
          ),
          if (saran != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Align(
                alignment: Alignment((saran.pct.clamp(0.0, kCoretMaks) / kCoretMaks) * 2 - 1, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.arrow_drop_up_rounded, size: 20, color: w),
                    Text(
                      'saran ${saran.pct.round()}%',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: w),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          kotakSaran(),
        ] else
          isiHarga(),
        const SizedBox(height: 12),
        pratinjau(),
        if (catatanWajar() != null) catatanWajar()!,
      ],
    );
  }
}
