import 'package:flutter/widgets.dart';

/// Kunci Navigator utama — dipakai title bar kustom (di luar Navigator)
/// untuk membuka popup Pengaturan.
final GlobalKey<NavigatorState> appNavKey = GlobalKey<NavigatorState>();

/// Tombol tambahan di title bar (sebelum ikon Pengaturan). Diisi oleh layar
/// yang membutuhkannya (mis. tombol "Affiliasi" di Kalkulator Shopee) dan
/// dikosongkan lagi saat layar ditutup.
final ValueNotifier<Widget?> titleBarExtra = ValueNotifier<Widget?>(null);

/// Tombol di sisi KIRI title bar (sebelum area geser jendela). Diisi oleh layar
/// yang membutuhkannya (mis. panah kembali di layar Bandingkan) dan
/// dikosongkan lagi saat layar ditutup. Widget-nya harus berukuran tetap
/// (mis. 38x34) supaya Row title bar tidak overflow.
final ValueNotifier<Widget?> titleBarLeading = ValueNotifier<Widget?>(null);
