import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';

import '../app/settings.dart' show kAppVersion, kAppBuild;

/// Membuka "Lisensi pihak ketiga" sebagai popup di tengah layar.
Future<void> showLicensesPopup(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.of(ctx).size;
      final w = math.max(300.0, math.min(720.0, size.width - 48));
      final h = math.max(320.0, math.min(680.0, size.height - 80));
      return Dialog(
        insetPadding: const EdgeInsets.all(24),
        backgroundColor: Theme.of(ctx).scaffoldBackgroundColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(width: w, height: h, child: const LicensesPanel()),
      );
    },
  );
}

/// Isi popup: daftar komponen perangkat lunak sumber terbuka beserta teks
/// lisensinya (diambil otomatis).
class LicensesPanel extends StatefulWidget {
  const LicensesPanel({super.key});

  @override
  State<LicensesPanel> createState() => _LicensesPanelState();
}

class _LicensesPanelState extends State<LicensesPanel> {
  // Hasil disimpan: pembukaan berikutnya langsung tampil.
  static Future<List<MapEntry<String, List<String>>>>? _cache;

  late Future<List<MapEntry<String, List<String>>>> _future;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _future = _cache ??= _loadAfterTransition(ModalRoute.of(context)?.animation);
  }

  /// Tunggu animasi buka selesai dulu; membaca lisensi itu berat dan akan
  /// membuat animasi tersendat bila dimulai bersamaan.
  Future<List<MapEntry<String, List<String>>>> _loadAfterTransition(
    Animation<double>? anim,
  ) async {
    if (anim != null && anim.status != AnimationStatus.completed) {
      final done = Completer<void>();
      void listener(AnimationStatus st) {
        if (st == AnimationStatus.completed || st == AnimationStatus.dismissed) {
          if (!done.isCompleted) done.complete();
        }
      }

      anim.addStatusListener(listener);
      await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
      anim.removeStatusListener(listener);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    return _load();
  }

  Future<List<MapEntry<String, List<String>>>> _load() async {
    final map = <String, List<String>>{};
    var n = 0;
    await for (final entry in LicenseRegistry.licenses) {
      if (++n % 20 == 0) await Future<void>.delayed(Duration.zero);
      final text = entry.paragraphs
          .map((p) {
            final pad = p.indent > 0 ? '    ' * p.indent : '';
            return '$pad${p.text}';
          })
          .join('\n')
          .trim();
      if (text.isEmpty) continue;
      for (final pkg in entry.packages) {
        final list = map.putIfAbsent(pkg, () => []);
        if (!list.contains(text)) list.add(text);
      }
    }
    final items = map.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    const sub = Color(0xFF8E8E93);
    final line = dark ? const Color(0xFF38383A) : const Color(0xFFE5E5EA);
    final card = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final textColor = theme.colorScheme.onSurface;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        children: [
          const SizedBox(width: 80),
          Expanded(
            child: Center(
              child: Text(
                'Lisensi pihak ketiga',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: textColor,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 80,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text(
                'Selesai',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      children: [
        header,
        Divider(height: 0.5, thickness: 0.5, color: line),
        Expanded(
          child: FutureBuilder<List<MapEntry<String, List<String>>>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final items = snap.data ?? const [];
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                children: [
                  Row(
                    children: [
                      Image.asset(
                        'assets/images/logo.png',
                        width: 40,
                        height: 40,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Sellulator',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: textColor,
                              ),
                            ),
                            Text(
                              'Versi $kAppVersion ($kAppBuild)',
                              style: TextStyle(fontSize: 12.5, color: sub),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Sellulator menggunakan komponen perangkat lunak sumber '
                    'terbuka. Pemberitahuan hak cipta dan ketentuan lisensi '
                    'masing-masing komponen ditampilkan di bawah ini.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: sub),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
                    child: Text(
                      '${items.length} KOMPONEN',
                      style: const TextStyle(
                        fontSize: 11.5,
                        letterSpacing: 0.4,
                        fontWeight: FontWeight.w600,
                        color: sub,
                      ),
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      color: card,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < items.length; i++) ...[
                          ExpansionTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            shape: const Border(),
                            collapsedShape: const Border(),
                            tilePadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              14,
                              0,
                              14,
                              12,
                            ),
                            expandedCrossAxisAlignment:
                                CrossAxisAlignment.start,
                            title: Text(
                              items[i].key,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                            children: [
                              for (final text in items[i].value)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: SelectableText(
                                    text,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      height: 1.4,
                                      color: sub,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (i < items.length - 1)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              indent: 14,
                              color: line,
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
