import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FontFeature, PointerDeviceKind;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';

import 'settings.dart' show AppSettings, kAppVersion;

/// Alamat server lisensi (Cloudflare Worker). GANTI setelah Worker di-deploy,
/// contoh: 'https://sellulator-license.namakamu.workers.dev'
const String kLicenseApi =
    'https://sellulator-license.workingindonesia95.workers.dev';

/// Tautan WhatsApp penjual (format wa.me/<nomor tanpa + dan tanpa 0 depan>).
const String kLicenseWaUrl = 'https://wa.me/6285156902044';

/// Nomor yang tampil di tombol (tulisan saja).
const String kLicenseWaLabel = '085156902044';

/// Harga lisensi, tulis angkanya saja (awalan "Rp" ditambahkan otomatis),
/// mis. '299.000'. Kosongkan ('') bila tidak ingin menampilkan harga.
const String kLicensePrice = '299.000';

/// Pilihan metode pembayaran di form pembelian. Ganti sesuai yang kamu terima.
const List<String> kLicensePayMethods = ['Transfer Bank', 'QRIS', 'E-Wallet'];

/// Folder gambar pembayaran. Daftarkan di pubspec.yaml:
///   assets:
///     - assets/images/payment/
const String kPayAssetDir = 'assets/images/payment';

/// Gambar QRIS toko (file QR asli dari penyedia QRIS). Taruh di folder di atas.
const String kQrisAsset = '$kPayAssetDir/qris.png';

/// Nama pemilik rekening / e-wallet (tampil sebagai "a.n."). Kosongkan bila
/// tidak ingin ditampilkan.
const String kPayHolder = '';

class _PayAccount {
  const _PayAccount(this.name, this.key, this.number);
  final String name;

  /// Nama file logo: assets/images/payment/<key>.png
  final String key;
  final String number;
}

const List<_PayAccount> kBankAccounts = [
  _PayAccount('SeaBank', 'seabank', '9012 7968 3454'),
];

const List<_PayAccount> kEWallets = [
  _PayAccount('GoPay', 'gopay', '0851 5690 2044'),
  _PayAccount('DANA', 'dana', '0851 5690 2044'),
  _PayAccount('OVO', 'ovo', '0851 5690 2044'),
];

/// Ubah ke false bila ingin melewati pengecekan lisensi (misalnya saat
/// pengembangan). Untuk versi yang dijual HARUS true.
const bool kLicenseRequired = true;

/// Lama form pembelian terkunci setelah permintaan konfirmasi dikirim
/// (kecuali pembeli menekan Batal).
const Duration kBuyLock = Duration(hours: 1);

/// Lama aplikasi boleh dipakai tanpa internet setelah verifikasi terakhir.
const Duration kOfflineGrace = Duration(days: 7);

/// Saat app DIBUKA: Duration.zero = selalu cek ke server, jadi blokir / hapus
/// dari admin langsung terasa di pembukaan aplikasi berikutnya. (Aplikasi yang
/// sedang terbuka tidak dicek ulang sampai ditutup.) Isi mis. Duration(hours: 6)
/// bila ingin melewati pengecekan saat app baru saja diverifikasi (lebih hemat).
const Duration kVerifyEvery = Duration.zero;

/// Buka tautan di browser bawaan (tanpa paket tambahan).
Future<void> openExternalUrl(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        url,
      ], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start('open', [url], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    }
  } catch (_) {}
}

// ---------------------------------------------------------------------------
// Hasil pengecekan

class LicenseResult {
  const LicenseResult._(this.ok, this.network, this.reason, this.message);

  /// Lisensi sah.
  final bool ok;

  /// Gagal karena tidak bisa menghubungi server (bukan ditolak server).
  final bool network;
  final String reason; // none | invalid | blocked | other_device | network
  final String message;

  factory LicenseResult.success() =>
      const LicenseResult._(true, false, 'ok', 'Lisensi aktif.');
  factory LicenseResult.none() =>
      const LicenseResult._(false, false, 'none', '');
  factory LicenseResult.networkError(String m) =>
      LicenseResult._(false, true, 'network', m);
  factory LicenseResult.rejected(String reason, String m) =>
      LicenseResult._(false, false, reason, m);
}

// ---------------------------------------------------------------------------
// Layanan lisensi

class LicenseService {
  LicenseService._();
  static final LicenseService instance = LicenseService._();

  String code = '';
  String ownerName = ''; // nama pemilik lisensi (dari server)
  String ownerWa = ''; // nomor WhatsApp pemilik
  int _lastVerifiedMs = 0;
  String? _deviceId;

  // Permintaan pembelian yang sudah dikirim ke admin (menunggu dicek).
  int pendingAtMs = 0;
  String pendingName = '';
  String pendingWa = '';
  String pendingPay = '';
  String pendingMsg = '';

  /// Sisa waktu form pembelian terkunci; null bila tidak ada / sudah lewat.
  Duration? get pendingRemaining {
    if (pendingAtMs <= 0) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    var left = pendingAtMs + kBuyLock.inMilliseconds - now;
    if (left > kBuyLock.inMilliseconds) left = kBuyLock.inMilliseconds;
    return left <= 0 ? null : Duration(milliseconds: left);
  }

  bool get hasPending => pendingRemaining != null;

  Future<void> setPending({
    required String name,
    required String wa,
    required String pay,
    required String msg,
  }) async {
    pendingAtMs = DateTime.now().millisecondsSinceEpoch;
    pendingName = name;
    pendingWa = wa;
    pendingPay = pay;
    pendingMsg = msg;
    await _saveLocal();
  }

  Future<void> clearPending() async {
    pendingAtMs = 0;
    pendingName = '';
    pendingWa = '';
    pendingPay = '';
    pendingMsg = '';
    await _saveLocal();
  }

  static String _dupMessage(String reason) {
    switch (reason) {
      case 'device_active':
        return 'PC ini sudah terdaftar dengan lisensi aktif. Kalau ini milikmu, '
            'masukkan kodenya di halaman Aktivasi atau hubungi admin.';
      case 'wa_active':
        return 'Nomor WhatsApp ini sudah terdaftar dengan lisensi aktif. '
            'Kalau ini milikmu, masukkan kodenya di halaman Aktivasi atau '
            'hubungi admin.';
      case 'device_pending':
        return 'PC ini sudah punya permintaan pembelian yang sedang dicek '
            'admin. Mohon tunggu, atau hubungi admin lewat WhatsApp.';
      case 'wa_pending':
        return 'Nomor WhatsApp ini sudah punya permintaan pembelian yang '
            'sedang dicek admin. Mohon tunggu, atau hubungi admin lewat WhatsApp.';
      default:
        return 'Data ini sudah terdaftar. Hubungi admin bila perlu bantuan.';
    }
  }

  /// Catat permintaan pembelian di server sekaligus cek ganda (PC / nomor WA).
  /// ok = boleh lanjut; rejected = sudah terdaftar; network = server tidak
  /// terjangkau atau belum mendukung (aplikasi tetap boleh lanjut).
  Future<LicenseResult> submitRequest({
    required String name,
    required String wa,
    required String pay,
    required String payUser,
  }) async {
    try {
      final res = await http
          .post(
            Uri.parse('$kLicenseApi/request'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'deviceId': await deviceId(),
              'deviceName': deviceName,
              'kind': deviceKind,
              'name': name,
              'wa': wa,
              'pay': pay,
              'payUser': payUser,
              'version': kAppVersion,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        return LicenseResult.networkError('Server membalas ${res.statusCode}.');
      }
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      if (j['ok'] == true) return LicenseResult.success();
      final reason = (j['reason'] as String?) ?? 'duplicate';
      final msg = (j['message'] as String?) ?? '';
      return LicenseResult.rejected(
        reason,
        msg.isEmpty ? _dupMessage(reason) : msg,
      );
    } catch (_) {
      return LicenseResult.networkError('Tidak bisa terhubung ke server.');
    }
  }

  /// Kabari server bahwa permintaan dibatalkan (diam-diam gagal bila offline).
  Future<void> cancelRequest() async {
    try {
      await http
          .post(
            Uri.parse('$kLicenseApi/request/cancel'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'deviceId': await deviceId(), 'wa': pendingWa}),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  bool get hasSavedCode => code.isNotEmpty;

  /// Kode untuk ditampilkan di Pengaturan (dua bagian terakhir disamarkan).
  String get maskedCode {
    if (code.isEmpty) return '-';
    final p = code.split('-');
    if (p.length != 4) return '••••';
    return '${p[0]}-${p[1]}-••••-••••';
  }

  String get deviceName {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'PC';
    }
  }

  /// 'hp' untuk Android/iOS, selain itu 'pc'. Server memakainya untuk memilih
  /// slot lisensi (1 kode = 1 PC + 1 HP).
  String get deviceKind {
    try {
      return (Platform.isAndroid || Platform.isIOS) ? 'hp' : 'pc';
    } catch (_) {
      return 'pc';
    }
  }

  /// Rapikan nomor WhatsApp ke format +62…; kosong bila tidak valid.
  static String normalizeWa(String raw) {
    var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.isEmpty) return '';
    if (d.startsWith('0')) {
      d = '62${d.substring(1)}';
    } else if (d.startsWith('8')) {
      d = '62$d';
    }
    if (d.length < 10 || d.length > 15) return '';
    return '+$d';
  }

  /// Nama dari lisensi langsung dipakai di Pengaturan bila belum diisi.
  void _applyToSettings() {
    final st = AppSettings.instance;
    if (ownerName.isNotEmpty && st.userName.trim().isEmpty) {
      st.update(() => st.userName = ownerName);
    }
  }

  Future<Directory> _dir() async {
    final dir = Directory(
      pth.join((await getApplicationSupportDirectory()).path, 'sellulator'),
    );
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _loadLocal() async {
    try {
      final f = File(pth.join((await _dir()).path, 'license.json'));
      if (!await f.exists()) return;
      final m = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      code = (m['code'] as String?) ?? '';
      ownerName = (m['name'] as String?) ?? '';
      ownerWa = (m['wa'] as String?) ?? '';
      _lastVerifiedMs = (m['lastVerified'] as num?)?.toInt() ?? 0;
      pendingAtMs = (m['pendingAt'] as num?)?.toInt() ?? 0;
      pendingName = (m['pendingName'] as String?) ?? '';
      pendingWa = (m['pendingWa'] as String?) ?? '';
      pendingPay = (m['pendingPay'] as String?) ?? '';
      pendingMsg = (m['pendingMsg'] as String?) ?? '';
    } catch (_) {
      code = '';
      _lastVerifiedMs = 0;
    }
  }

  Future<void> _saveLocal() async {
    try {
      final f = File(pth.join((await _dir()).path, 'license.json'));
      await f.writeAsString(
        jsonEncode({
          'code': code,
          'name': ownerName,
          'wa': ownerWa,
          'lastVerified': _lastVerifiedMs,
          'pendingAt': pendingAtMs,
          'pendingName': pendingName,
          'pendingWa': pendingWa,
          'pendingPay': pendingPay,
          'pendingMsg': pendingMsg,
        }),
      );
    } catch (_) {}
  }

  Future<void> _clearLocal() async {
    code = '';
    _lastVerifiedMs = 0;
    await _saveLocal(); // nama & WA tetap disimpan supaya form terisi otomatis
  }

  /// ID unik PC ini (hash dari MachineGuid Windows).
  Future<String> deviceId() async {
    if (_deviceId != null) return _deviceId!;
    String? raw;
    if (Platform.isWindows) {
      try {
        final r = await Process.run('reg', [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Cryptography',
          '/v',
          'MachineGuid',
        ]);
        final m = RegExp(
          r'MachineGuid\s+REG_SZ\s+(\S+)',
          caseSensitive: false,
        ).firstMatch('${r.stdout}');
        raw = m?.group(1);
      } catch (_) {}
    }
    raw ??= await _fallbackId();
    _deviceId = sha256.convert(utf8.encode('sellulator|$raw')).toString();
    return _deviceId!;
  }

  /// Cadangan bila MachineGuid tidak terbaca: ID acak yang disimpan lokal.
  Future<String> _fallbackId() async {
    try {
      final f = File(pth.join((await _dir()).path, 'device_id.txt'));
      if (await f.exists()) {
        final s = (await f.readAsString()).trim();
        if (s.isNotEmpty) return s;
      }
      final rnd = math.Random.secure();
      final id = List.generate(
        32,
        (_) => rnd.nextInt(16).toRadixString(16),
      ).join();
      await f.writeAsString(id);
      return id;
    } catch (_) {
      return 'unknown-device';
    }
  }

  /// Kirim kode ke server. Bila sah, kode disimpan di PC ini.
  Future<LicenseResult> activate(
    String rawCode, {
    String name = '',
    String wa = '',
  }) async {
    final c = rawCode.trim();
    try {
      final res = await http
          .post(
            Uri.parse('$kLicenseApi/activate'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'code': c,
              'deviceId': await deviceId(),
              'deviceName': deviceName,
              'kind': deviceKind,
              'name': name,
              'wa': wa,
              'version': kAppVersion,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        return LicenseResult.networkError(
          'Server lisensi membalas ${res.statusCode}. Coba lagi nanti.',
        );
      }
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      if (j['ok'] == true) {
        code = (j['code'] as String?) ?? c;
        ownerName = ((j['name'] as String?) ?? name).trim();
        ownerWa = ((j['wa'] as String?) ?? wa).trim();
        _lastVerifiedMs = DateTime.now().millisecondsSinceEpoch;
        pendingAtMs = 0; // sudah aktif, permintaan pembelian selesai
        pendingName = '';
        pendingWa = '';
        pendingPay = '';
        pendingMsg = '';
        await _saveLocal();
        _applyToSettings();
        return LicenseResult.success();
      }
      return LicenseResult.rejected(
        (j['reason'] as String?) ?? 'invalid',
        (j['message'] as String?) ?? 'Kode lisensi tidak valid.',
      );
    } catch (_) {
      return LicenseResult.networkError(
        'Tidak bisa terhubung ke server lisensi. Periksa koneksi internet.',
      );
    }
  }

  /// Dipanggil saat app dibuka: cek kode tersimpan ke server.
  Future<LicenseResult> startupCheck() async {
    await _loadLocal();
    if (code.isEmpty) return LicenseResult.none();

    // Sudah aktif dan baru diverifikasi → percaya data lokal, tidak perlu
    // request ke server. (age < 0 = jam perangkat dimundurkan → tetap cek.)
    final sinceVerify = DateTime.now().millisecondsSinceEpoch - _lastVerifiedMs;
    if (_lastVerifiedMs > 0 &&
        sinceVerify >= 0 &&
        sinceVerify < kVerifyEvery.inMilliseconds) {
      _applyToSettings();
      return LicenseResult.success();
    }

    final saved = code;
    final savedAt = _lastVerifiedMs;
    final r = await activate(saved);
    if (r.ok) return r;

    if (r.network) {
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (savedAt > 0 && age >= 0 && age < kOfflineGrace.inMilliseconds) {
        _applyToSettings();
        return LicenseResult.success(); // masih dalam masa toleransi offline
      }
      return LicenseResult.networkError(
        'Perlu koneksi internet untuk memverifikasi lisensi '
        '(sudah lebih dari ${kOfflineGrace.inDays} hari tanpa verifikasi).',
      );
    }

    // Ditolak server (diblokir / tidak ada / dipakai PC lain).
    await _clearLocal();
    return r;
  }
}

// ---------------------------------------------------------------------------
// Gerbang: tampilkan app hanya bila lisensi sah

enum _Phase { checking, active, locked }

class LicenseGate extends StatefulWidget {
  const LicenseGate({super.key, required this.child});
  final Widget child;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  _Phase _phase = kLicenseRequired ? _Phase.checking : _Phase.active;
  String _message = '';

  /// Lama minimum splash tampil saat app baru dibuka (supaya tidak berkedip
  /// bila pengecekan lisensi selesai sangat cepat).
  static const Duration _kSplashMin = Duration(milliseconds: 1200);

  @override
  void initState() {
    super.initState();
    if (kLicenseRequired) _check(first: true);
  }

  Future<void> _check({bool first = false}) async {
    setState(() => _phase = _Phase.checking);
    final started = DateTime.now();
    final r = await LicenseService.instance.startupCheck();
    if (first) {
      final left = _kSplashMin - DateTime.now().difference(started);
      if (left > Duration.zero) await Future.delayed(left);
    }
    if (!mounted) return;
    setState(() {
      _phase = r.ok ? _Phase.active : _Phase.locked;
      _message = r.ok ? '' : r.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.active) return widget.child;
    if (_phase == _Phase.checking) return const _CheckingView();
    return _ActivationView(
      initialMessage: _message,
      canRetry: LicenseService.instance.hasSavedCode,
      onRetry: () => _check(),
      onActivated: () => setState(() => _phase = _Phase.active),
    );
  }
}

/// Splash screen: logo + nama aplikasi selama lisensi diperiksa.
class _CheckingView extends StatelessWidget {
  const _CheckingView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF021A5C), Color(0xFF0A4BD8)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, child) => Opacity(
                      opacity: v,
                      child: Transform.scale(
                        scale: 0.92 + 0.08 * v,
                        child: child,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x40000000),
                                blurRadius: 30,
                                offset: Offset(0, 14),
                              ),
                            ],
                          ),
                          child: Image.asset(
                            'assets/images/logo.png',
                            width: 84,
                            height: 84,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.calculate_rounded,
                              size: 84,
                              color: Color(0xFF0A4BD8),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        const Text(
                          'Sellulator',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.8,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Kalkulator biaya admin marketplace',
                          style: TextStyle(
                            color: Color(0xCCFFFFFF),
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 34),
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  'Versi $kAppVersion',
                  style: const TextStyle(
                    color: Color(0x99FFFFFF),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hitung mundur sisa waktu form pembelian terkunci (mm:ss).
class _Countdown extends StatefulWidget {
  const _Countdown({required this.onDone});
  final VoidCallback onDone;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (LicenseService.instance.pendingRemaining == null) {
        _t?.cancel();
        widget.onDone();
      } else {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = LicenseService.instance.pendingRemaining ?? Duration.zero;
    String two(int n) => n.toString().padLeft(2, '0');
    return Text(
      '${two(left.inMinutes)}:${two(left.inSeconds.remainder(60))}',
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _ActivationView extends StatefulWidget {
  const _ActivationView({
    required this.initialMessage,
    required this.canRetry,
    required this.onRetry,
    required this.onActivated,
  });

  final String initialMessage;
  final bool canRetry;
  final VoidCallback onRetry;
  final VoidCallback onActivated;

  @override
  State<_ActivationView> createState() => _ActivationViewState();
}

enum _SlideKind { welcome, market, income, excel, feature }

class _Brand {
  const _Brand(this.name, this.key, this.color);
  final String name;

  /// Nama file logo: assets/images/brands/<key>.png
  final String key;
  final Color color;
}

const List<_Brand> _kBrandList = [
  _Brand('Shopee', 'shopee', Color(0xFFEE4D2D)),
  _Brand('TikTok Shop', 'tiktok', Color(0xFF111111)),
  _Brand('Lazada', 'lazada', Color(0xFF0F146D)),
  _Brand('Blibli', 'blibli', Color(0xFF0095DA)),
  _Brand('Akulaku', 'akulaku', Color(0xFFE8312F)),
];

class _Slide {
  const _Slide({
    required this.kind,
    required this.tag,
    required this.title,
    required this.desc,
    this.icon = Icons.check_rounded,
    this.color = const Color(0xFF0A4BD8),
    this.points = const [],
  });

  final _SlideKind kind;
  final String tag;
  final String title; // untuk slide marketplace = nama merek di _kBrandList
  final String desc;
  final IconData icon;
  final Color color;
  final List<String> points;
}

const List<String> _kMarketPoints = [
  'Biaya admin dihitung otomatis',
  'Profit bersih tiap produk',
  'Bisa dihitung massal dari Excel',
];

/// Slide banner: sambutan, tiap marketplace, rincian penghasilan, Excel, fitur.
const List<_Slide> _kSlides = [
  _Slide(
    kind: _SlideKind.welcome,
    tag: 'SELAMAT DATANG',
    title: 'Selamat datang di\nSellulator',
    desc:
        'Kalkulator biaya admin multi-marketplace untuk seller yang ingin '
        'tahu profit bersih tiap produk.',
  ),
  _Slide(
    kind: _SlideKind.market,
    tag: 'MARKETPLACE',
    title: 'Shopee',
    desc: 'Hitung biaya admin dan profit bersih tiap produk di Shopee.',
    points: _kMarketPoints,
  ),
  _Slide(
    kind: _SlideKind.market,
    tag: 'MARKETPLACE',
    title: 'TikTok Shop',
    desc: 'Hitung biaya admin dan profit bersih tiap produk di TikTok Shop.',
    points: _kMarketPoints,
  ),
  _Slide(
    kind: _SlideKind.market,
    tag: 'MARKETPLACE',
    title: 'Lazada',
    desc: 'Hitung biaya admin dan profit bersih tiap produk di Lazada.',
    points: _kMarketPoints,
  ),
  _Slide(
    kind: _SlideKind.market,
    tag: 'MARKETPLACE',
    title: 'Blibli',
    desc: 'Hitung biaya admin dan profit bersih tiap produk di Blibli.',
    points: _kMarketPoints,
  ),
  _Slide(
    kind: _SlideKind.market,
    tag: 'MARKETPLACE',
    title: 'Akulaku',
    desc: 'Hitung biaya admin dan profit bersih tiap produk di Akulaku.',
    points: _kMarketPoints,
  ),
  _Slide(
    kind: _SlideKind.income,
    tag: 'RINCIAN PENGHASILAN',
    title: 'Tahu uang yang\nbenar-benar cair',
    desc:
        'Lihat rincian per komponen biaya, dari harga produk sampai dana '
        'cair dan profit bersih tiap pesanan.',
  ),
  _Slide(
    kind: _SlideKind.excel,
    tag: 'EXCEL MASSAL',
    title: 'Hitung massal\ndari Excel',
    desc: 'Hitung banyak produk sekaligus, tanpa input satu per satu.',
  ),
  _Slide(
    kind: _SlideKind.feature,
    tag: 'FITUR',
    title: 'Bundling & perbandingan harga',
    desc: 'Atur potongan, dana cair, dan laba per paket dengan mudah.',
    icon: Icons.inventory_2_rounded,
    color: Color(0xFF7B3FE4),
    points: ['Bundling produk', 'Perbandingan harga', 'Laba per paket'],
  ),
  _Slide(
    kind: _SlideKind.feature,
    tag: 'FITUR',
    title: 'Pembaruan gratis',
    desc: 'Update aplikasi tanpa biaya tambahan.',
    icon: Icons.system_update_alt_rounded,
    color: Color(0xFF0A4BD8),
    points: ['Sekali bayar', '1 kode untuk 1 PC dan 1 HP', 'Update gratis'],
  ),
];

class _ActivationViewState extends State<_ActivationView>
    with SingleTickerProviderStateMixin {
  /// Gerak melayang pelan untuk kartu contoh di banner.
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat(reverse: true);

  final PageController _pageCtl = PageController();
  Timer? _timer;
  int _page = 0;
  bool _paused = false;

  final _ctl = TextEditingController();
  final _nameCtl = TextEditingController();
  final _waCtl = TextEditingController();
  bool _busy = false;
  String? _error;

  // Form pembelian
  final _noteCtl = TextEditingController();
  final _payUserCtl = TextEditingController();
  Timer? _lockTimer;
  String _buyPay = kLicensePayMethods.first;

  /// E-wallet yang dipilih pembeli (ikut tertulis di pesan WhatsApp).
  String _buyWallet = kEWallets.first.name;

  /// Metode bayar lengkap untuk pesan, mis. "E-Wallet (DANA)".
  String get _buyPayLabel {
    if (_buyPay == 'E-Wallet') return 'E-Wallet ($_buyWallet)';
    if (_buyPay == 'Transfer Bank') {
      return 'Transfer Bank (${kBankAccounts.first.name})';
    }
    return _buyPay;
  }

  /// 0 = aktivasi, 1 = paket (yang kamu dapatkan), 2 = pembayaran.
  int _buyStep = 0;
  String? _buyError;

  @override
  void initState() {
    super.initState();
    _error = widget.initialMessage.isEmpty ? null : widget.initialMessage;
    _nameCtl.text = LicenseService.instance.ownerName;
    _nameCtl.addListener(_refreshBuy);
    _waCtl.addListener(_refreshBuy);
    _noteCtl.addListener(_refreshBuy);
    _payUserCtl.addListener(_refreshBuy);
    // Buka kunci otomatis begitu 1 jam lewat (cek tiap 30 detik).
    _lockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      final svc = LicenseService.instance;
      if (mounted && svc.pendingAtMs != 0 && !svc.hasPending) {
        svc.clearPending();
        setState(() {});
      }
    });
    _waCtl.text = LicenseService.instance.ownerWa;
    _startAuto();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pageCtl.dispose();
    _float.dispose();
    _ctl.dispose();
    _nameCtl.dispose();
    _waCtl.dispose();
    _noteCtl.dispose();
    _payUserCtl.dispose();
    _lockTimer?.cancel();
    super.dispose();
  }

  void _refreshBuy() {
    if (_buyStep == 3 && mounted) setState(() {});
  }

  /// Isi chat WhatsApp yang dikirim ke penjual (dipratinjau di form).
  String _buyMessage() {
    final name = _nameCtl.text.trim();
    final waRaw = _waCtl.text.trim();
    final wa = LicenseService.normalizeWa(waRaw);
    final note = _noteCtl.text.trim();
    final b = StringBuffer(
      kLicensePrice.isEmpty
          ? 'Halo, saya sudah bayar lisensi Sellulator.'
          : 'Halo, saya sudah bayar lisensi Sellulator (Rp $kLicensePrice).',
    );
    b.writeln();
    b.writeln();
    b.writeln('Nama: ${name.isEmpty ? '-' : name}');
    b.writeln(
      'WhatsApp: ${wa.isNotEmpty ? wa : (waRaw.isEmpty ? '-' : waRaw)}',
    );
    b.writeln('Paket: Lisensi Sellulator (semua fitur, 1 PC + 1 HP)');
    b.writeln('Pembayaran: $_buyPayLabel');
    final payUser = _payUserCtl.text.trim();
    b.writeln('$_payUserLabel: ${payUser.isEmpty ? '-' : payUser}');
    b.writeln('PC: ${LicenseService.instance.deviceName}');
    if (note.isNotEmpty) b.writeln('Catatan: $note');
    b.writeln();
    b.write(
      'Bukti pembayaran saya lampirkan di chat ini. '
      'Mohon kirim kode aktivasi ke nomor WhatsApp ini. Terima kasih.',
    );
    return b.toString();
  }

  /// Label kolom akun pembayaran sesuai metode yang dipilih.
  String get _payUserLabel {
    if (_buyPay == 'E-Wallet') return 'Username akun $_buyWallet';
    if (_buyPay == 'Transfer Bank') return 'Nama pemilik rekening';
    return 'Username akun pembayaran';
  }

  bool _validateBuy() {
    if (_nameCtl.text.trim().length < 2) {
      setState(
        () => _buyError =
            'Isi nama kamu dulu di halaman Aktivasi (ketuk Data pembeli).',
      );
      return false;
    }
    if (LicenseService.normalizeWa(_waCtl.text).isEmpty) {
      setState(
        () => _buyError =
            'Isi nomor WhatsApp yang valid di halaman Aktivasi (contoh: 08123456789).',
      );
      return false;
    }
    if (_payUserCtl.text.trim().length < 2) {
      setState(
        () => _buyError =
            'Isi ${_payUserLabel.toLowerCase()} yang kamu pakai untuk membayar.',
      );
      return false;
    }
    if (_buyError != null) setState(() => _buyError = null);
    return true;
  }

  /// Kirim form pembelian lewat WhatsApp dengan chat yang sudah lengkap.
  Future<void> _buy() async {
    if (_busy || !_validateBuy()) return;
    setState(() => _busy = true);
    final wa = LicenseService.normalizeWa(_waCtl.text);
    final msg = _buyMessage();

    // Cek ganda di server: PC atau nomor WhatsApp yang sudah terdaftar.
    final r = await LicenseService.instance.submitRequest(
      name: _nameCtl.text.trim(),
      wa: wa,
      pay: _buyPayLabel,
      payUser: _payUserCtl.text.trim(),
    );
    if (!mounted) return;
    if (!r.ok && !r.network) {
      setState(() {
        _busy = false;
        _buyError = r.message;
      });
      return;
    }

    await openExternalUrl('$kLicenseWaUrl?text=${Uri.encodeComponent(msg)}');
    // Catat permintaan: form pembelian terkunci 1 jam kecuali dibatalkan.
    await LicenseService.instance.setPending(
      name: _nameCtl.text.trim(),
      wa: wa,
      pay: _buyPayLabel,
      msg: msg,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _buyStep = 4;
    });
  }

  Future<void> _copyBuy() async {
    if (!_validateBuy()) return;
    await Clipboard.setData(ClipboardData(text: _buyMessage()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Pesan pembelian disalin.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _submit() async {
    final name = _nameCtl.text.trim();
    final wa = LicenseService.normalizeWa(_waCtl.text);
    final text = _ctl.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Isi nama kamu.');
      return;
    }
    if (wa.isEmpty) {
      setState(
        () => _error = 'Nomor WhatsApp tidak valid (contoh: 08123456789).',
      );
      return;
    }
    if (text.isEmpty) {
      setState(() => _error = 'Masukkan kode lisensi.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await LicenseService.instance.activate(text, name: name, wa: wa);
    if (!mounted) return;
    if (r.ok) {
      widget.onActivated();
      return;
    }
    setState(() {
      _busy = false;
      _error = r.message;
    });
  }

  // ------------------------------------------------------------ tampilan

  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _card => _dark ? const Color(0xFF1C1C1E) : Colors.white;
  Color get _line => _dark ? const Color(0xFF38383A) : const Color(0xFFE5E5EA);
  static const Color _sub = Color(0xFF8E8E93);

  Widget _entrance(Widget child, {int delayMs = 0}) {
    final total = 450 + delayMs;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(delayMs / total, 1, curve: Curves.easeOutCubic),
      builder: (_, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: c),
      ),
      child: child,
    );
  }

  /// Nama depan pemilik lisensi (kosong bila belum pernah aktivasi).
  String get _firstName {
    final n = LicenseService.instance.ownerName.trim();
    if (n.isEmpty) return '';
    return n.split(RegExp(r'\s+')).first;
  }

  Widget _circle(double size, int argb) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: Color(argb)),
  );

  InputDecoration _dec(
    String label,
    IconData icon, {
    String? hint,
    Color? fill,
  }) {
    OutlineInputBorder b(Color c, [double w = 1]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c, width: w),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, size: 20),
      filled: true,
      fillColor: fill ?? _card,
      border: b(_line),
      enabledBorder: b(_line),
      disabledBorder: b(_line),
      focusedBorder: b(Theme.of(context).colorScheme.primary, 1.8),
    );
  }

  // ------------------------------------------------------- banner geser

  void _startAuto() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _paused || _busy) return;
      _goTo((_page + 1) % _kSlides.length, restart: false);
    });
  }

  void _goTo(int i, {bool restart = true}) {
    final n = _kSlides.length;
    final target = (i % n + n) % n;
    if (_pageCtl.hasClients) {
      _pageCtl.animateToPage(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    }
    if (restart) _startAuto(); // setelah digeser manual, mulai hitung ulang
  }

  Widget _floating(Widget child) => AnimatedBuilder(
    animation: _float,
    builder: (_, c) => Transform.translate(
      offset: Offset(0, -6 * Curves.easeInOut.transform(_float.value)),
      child: c,
    ),
    child: child,
  );

  Widget _pill(String t, {bool check = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0x24FFFFFF),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (check) ...[
          const Icon(Icons.check_rounded, size: 13, color: Colors.white),
          const SizedBox(width: 4),
        ],
        Text(
          t,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  // ------------------------------------------------ bahan kartu banner

  static const Color _ink = Color(0xFF1C1C1E);
  static const Color _grey = Color(0xFF8E8E93);
  static const Color _green = Color(0xFF1FA855);

  /// Logo merek dari assets/images/brands/<key>.png. Bila file belum ada,
  /// tampil kotak warna merek dengan huruf awal sebagai cadangan.
  Widget _logo(_Brand b, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      'assets/images/brands/${b.key}.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        width: size,
        height: size,
        color: b.color,
        alignment: Alignment.center,
        child: Text(
          b.name.substring(0, 1),
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ),
  );

  _Brand _brandOf(String name) => _kBrandList.firstWhere(
    (b) => b.name == name,
    orElse: () => _kBrandList[0],
  );

  /// Deretan logo semua marketplace; [active] diberi bingkai, sisanya redup.
  Widget _brandRow({String? active, double size = 44}) => Wrap(
    spacing: 12,
    runSpacing: 10,
    children: [
      for (final b in _kBrandList)
        Opacity(
          opacity: active == null || active == b.name ? 1 : 0.4,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 0.3),
              border: Border.all(
                color: active == b.name
                    ? const Color(0xFF0A4BD8)
                    : Colors.transparent,
                width: 2,
              ),
            ),
            child: _logo(b, size),
          ),
        ),
    ],
  );

  Widget _cardBox(Widget child) => _floating(
    Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4D000000),
            blurRadius: 36,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: child,
    ),
  );

  Widget _sheetLine(
    String l,
    String v, {
    Color? c,
    bool bold = false,
    double size = 14.5,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            l,
            style: TextStyle(
              fontSize: size,
              color: bold ? _ink : _grey,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
        Text(
          v,
          style: TextStyle(
            fontSize: size,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: c ?? _ink,
          ),
        ),
      ],
    ),
  );

  Widget _chip(String t, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: c.withOpacity(0.12),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      t,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: c),
    ),
  );

  Widget _note(String t) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(t, style: const TextStyle(fontSize: 11.5, color: _grey)),
  );

  /// Slide marketplace: logo besar + poin + deretan semua marketplace.
  Widget _marketCard(_Slide sl) {
    final b = _brandOf(sl.title);
    return _cardBox(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _logo(b, 68),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      b.name,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Marketplace yang didukung',
                      style: TextStyle(fontSize: 13, color: _grey),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          for (final pt in sl.points)
            Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 19,
                    color: _green,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      pt,
                      style: const TextStyle(fontSize: 15, color: _ink),
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 28),
          _brandRow(active: b.name, size: 42),
        ],
      ),
    );
  }

  /// Slide rincian penghasilan (angka contoh).
  Widget _incomeCard() => _cardBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0x1F1FA855),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.receipt_long_rounded,
                size: 22,
                color: _green,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Rincian penghasilan',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            _chip('Contoh', _grey),
          ],
        ),
        const SizedBox(height: 14),
        _sheetLine('Harga produk', 'Rp 89.000', c: _ink),
        _sheetLine('Voucher toko', '- Rp 5.000', c: const Color(0xFFE5483D)),
        _sheetLine('Biaya admin', '- Rp 6.720', c: const Color(0xFFE5483D)),
        _sheetLine('Biaya layanan', '- Rp 1.800', c: const Color(0xFFE5483D)),
        const Divider(height: 20),
        _sheetLine('Penghasilan (dana cair)', 'Rp 75.480', bold: true),
        _sheetLine('Modal produk', '- Rp 40.000', c: const Color(0xFFE5483D)),
        const Divider(height: 20),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Profit bersih',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            _chip('Margin 40%', _green),
            const SizedBox(width: 10),
            const Text(
              'Rp 35.480',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                color: _green,
              ),
            ),
          ],
        ),
        _note('Angka hanya contoh ilustrasi.'),
      ],
    ),
  );

  /// Slide hitung massal dari Excel (angka contoh).
  Widget _excelCard() {
    const xl = Color(0xFF1D6F42);
    Widget cell(
      String t, {
      int flex = 1,
      bool head = false,
      Color? c,
      bool end = false,
    }) => Expanded(
      flex: flex,
      child: Text(
        t,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style: TextStyle(
          fontSize: head ? 12 : 13.5,
          fontWeight: head ? FontWeight.w700 : FontWeight.w500,
          color: head ? _grey : (c ?? _ink),
        ),
      ),
    );
    Widget row(
      String sku,
      String h,
      String m,
      String pr, {
      bool shade = false,
    }) => Container(
      color: shade ? const Color(0xFFF6F8F7) : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          cell(sku, flex: 3),
          cell(h, flex: 3, end: true),
          cell(m, flex: 3, end: true),
          cell(pr, flex: 3, end: true, c: _green),
        ],
      ),
    );

    return _cardBox(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: xl,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'X',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'produk_massal.xlsx',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ),
              _chip('Contoh', _grey),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFE5E5EA)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Container(
                    color: const Color(0xFFEAF4EE),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        cell('SKU', flex: 3, head: true),
                        cell('Harga', flex: 3, head: true, end: true),
                        cell('Modal', flex: 3, head: true, end: true),
                        cell('Profit', flex: 3, head: true, end: true),
                      ],
                    ),
                  ),
                  row('KAOS-01', '89.000', '40.000', '35.480'),
                  row('TAS-02', '150.000', '72.000', '61.200', shade: true),
                  row('CASE-03', '35.000', '12.000', '17.150'),
                  row('TOPI-04', '59.000', '25.000', '27.940', shade: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, size: 18, color: _green),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Semua produk dihitung sekaligus',
                  style: TextStyle(fontSize: 14, color: _ink),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: xl,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Hitung semua',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          _note('Angka hanya contoh ilustrasi.'),
        ],
      ),
    );
  }

  /// Slide fitur umum (ikon + poin).
  Widget _featureCard(_Slide sl) => _cardBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: sl.color,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(sl.icon, size: 28, color: Colors.white),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                sl.title,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        for (final pt in sl.points)
          Padding(
            padding: const EdgeInsets.only(bottom: 11),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, size: 19, color: _green),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    pt,
                    style: const TextStyle(fontSize: 15, color: _ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _cardFor(_Slide sl) {
    switch (sl.kind) {
      case _SlideKind.welcome:
        return _previewCard();
      case _SlideKind.market:
        return _marketCard(sl);
      case _SlideKind.income:
        return _incomeCard();
      case _SlideKind.excel:
        return _excelCard();
      case _SlideKind.feature:
        return _featureCard(sl);
    }
  }

  /// Isi satu slide. Kartu visual menyusut otomatis bila tempat kurang.
  Widget _slideView(_Slide sl, {required bool compact}) {
    final welcome = sl.kind == _SlideKind.welcome;
    final returning = _firstName.isNotEmpty;
    final tag = welcome
        ? (returning ? 'SELAMAT DATANG KEMBALI' : 'SELAMAT DATANG')
        : sl.tag;
    final title = welcome && returning
        ? 'Halo, $_firstName!\nSiap hitung profit?'
        : sl.title;

    final head = <Widget>[
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0x2EFFFFFF),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          tag,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
          ),
        ),
      ),
      SizedBox(height: compact ? 12 : 18),
      Text(
        title,
        style: TextStyle(
          color: Colors.white,
          fontSize: compact ? 26 : 40,
          height: 1.12,
          fontWeight: FontWeight.w800,
          letterSpacing: -1,
        ),
      ),
      SizedBox(height: compact ? 8 : 14),
      Text(
        sl.desc,
        style: TextStyle(
          color: const Color(0xCCFFFFFF),
          fontSize: compact ? 13.5 : 16.5,
          height: 1.45,
        ),
      ),
    ];

    return LayoutBuilder(
      builder: (context, c) {
        if (compact) {
          return ClipRect(
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...head,
                  if (sl.kind == _SlideKind.market ||
                      sl.kind == _SlideKind.feature) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final pt in sl.points) _pill(pt, check: true),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        final w = math.min(600.0, c.maxWidth - 12);
        return ClipRect(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: head,
                ),
              ),
              const SizedBox(height: 28),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, cc) => cc.maxHeight < 150
                      ? const SizedBox.shrink()
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topLeft,
                          child: SizedBox(width: w, child: _cardFor(sl)),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _pager({required bool compact}) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(
      dragDevices: {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      },
    ),
    child: PageView.builder(
      controller: _pageCtl,
      itemCount: _kSlides.length,
      onPageChanged: (i) => setState(() => _page = i),
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.only(right: 12),
        child: _slideView(_kSlides[i], compact: compact),
      ),
    ),
  );

  /// Titik penanda halaman + tombol sebelumnya/berikutnya.
  Widget _pagerControls() {
    Widget arrow(IconData ic, VoidCallback f) => InkResponse(
      onTap: f,
      radius: 20,
      child: Container(
        width: 32,
        height: 32,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0x24FFFFFF),
        ),
        child: Icon(ic, size: 20, color: Colors.white),
      ),
    );

    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < _kSlides.length; i++)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _goTo(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: i == _page ? 22 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: i == _page
                            ? Colors.white
                            : const Color(0x59FFFFFF),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        arrow(Icons.chevron_left_rounded, () => _goTo(_page - 1)),
        const SizedBox(width: 8),
        arrow(Icons.chevron_right_rounded, () => _goTo(_page + 1)),
      ],
    );
  }

  /// Banner geser (panel kiri di desktop, bagian atas di layar sempit).
  Widget _hero({required bool compact}) {
    final pad = compact
        ? const EdgeInsets.fromLTRB(24, 26, 24, 22)
        : const EdgeInsets.fromLTRB(56, 44, 44, 36);

    final brand = Row(
      children: [
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Image.asset(
            'assets/images/logo.png',
            width: compact ? 34 : 42,
            height: compact ? 34 : 42,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.calculate_rounded,
              size: 34,
              color: Color(0xFF0A4BD8),
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Text(
          'Sellulator',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
      ],
    );

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF021A5C), Color(0xFF0A4BD8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(right: -90, top: -90, child: _circle(300, 0x14FFFFFF)),
          Positioned(left: -70, bottom: -110, child: _circle(340, 0x0FFFFFFF)),
          Padding(
            padding: pad,
            child: MouseRegion(
              onEnter: (_) => _paused = true,
              onExit: (_) => _paused = false,
              child: Column(
                mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  brand,
                  SizedBox(height: compact ? 18 : 36),
                  if (compact)
                    SizedBox(
                      height: 270,
                      child: _entrance(_pager(compact: true)),
                    )
                  else
                    Expanded(child: _entrance(_pager(compact: false))),
                  SizedBox(height: compact ? 10 : 18),
                  _pagerControls(),
                  if (!compact) ...[
                    const SizedBox(height: 14),
                    Text(
                      'Versi $kAppVersion',
                      style: const TextStyle(
                        color: Color(0x99FFFFFF),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Kartu sambutan: contoh hitungan profit + logo marketplace.
  Widget _previewCard() => _cardBox(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _logo(_kBrandList[0], 36),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Contoh hitungan · Shopee',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            _chip('Margin 47%', _green),
          ],
        ),
        const SizedBox(height: 14),
        _sheetLine('Harga jual', 'Rp 89.000'),
        _sheetLine('Modal produk', '- Rp 40.000'),
        _sheetLine('Biaya admin & layanan', '- Rp 7.120'),
        const Divider(height: 22),
        Row(
          children: const [
            Expanded(
              child: Text(
                'Profit bersih',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            Text(
              'Rp 41.880',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
                color: _green,
              ),
            ),
          ],
        ),
        const Divider(height: 28),
        const Text(
          'Tersedia untuk',
          style: TextStyle(fontSize: 12.5, color: _grey),
        ),
        const SizedBox(height: 10),
        _brandRow(size: 44),
        _note('Angka hanya contoh ilustrasi.'),
      ],
    ),
  );

  /// Halaman paket (step 1) dan halaman pembayaran (step 2), bergaya iOS.
  Widget _buyPage() {
    const green = Color(0xFF1FA855);
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final fill = _card;
    final segBg = _dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA);
    final name = _nameCtl.text.trim();
    final wa = LicenseService.normalizeWa(_waCtl.text);

    Widget section(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        t.toUpperCase(),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
          color: _sub,
        ),
      ),
    );

    Widget tile(
      IconData ic,
      Color c,
      String title,
      String sub, {
      Widget? below,
      bool check = true,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: c,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(ic, size: 17, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: _sub,
                  ),
                ),
                if (below != null) ...[const SizedBox(height: 9), below],
              ],
            ),
          ),
          if (check) ...[
            const SizedBox(width: 8),
            const Padding(
              padding: EdgeInsets.only(top: 5),
              child: Icon(Icons.check_circle_rounded, size: 19, color: green),
            ),
          ],
        ],
      ),
    );

    Widget group(List<Widget> rows) => Container(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line, width: 0.5),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(height: 0.5, thickness: 0.5, indent: 54, color: _line),
            rows[i],
          ],
        ],
      ),
    );

    final benefits = group([
      tile(
        Icons.percent_rounded,
        const Color(0xFFFF9500),
        'Biaya admin 5 marketplace',
        'Profit bersih tiap produk, dihitung otomatis',
        below: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final b in _kBrandList) _logo(b, 28)],
        ),
      ),
      tile(
        Icons.receipt_long_rounded,
        green,
        'Rincian penghasilan',
        'Dana cair dan profit bersih tiap pesanan',
      ),
      tile(
        Icons.table_chart_rounded,
        const Color(0xFF1D6F42),
        'Hitung massal dari Excel',
        'Banyak produk sekaligus, tanpa input satu per satu',
      ),
      tile(
        Icons.inventory_2_rounded,
        const Color(0xFF7B3FE4),
        'Bundling & perbandingan harga',
        'Potongan, dana cair, dan laba per paket',
      ),
      tile(
        Icons.campaign_rounded,
        const Color(0xFFFF2D55),
        'Iklan & target ROAS',
        'Tentukan ROAS iklan supaya iklan tetap untung',
      ),
      tile(
        Icons.system_update_alt_rounded,
        const Color(0xFF0A84FF),
        'Pembaruan gratis',
        'Update aplikasi tanpa biaya tambahan',
      ),
      tile(
        Icons.lock_rounded,
        const Color(0xFF8E8E93),
        'Sekali bayar, 1 PC & 1 HP',
        'Satu kode lisensi berlaku untuk 1 PC dan 1 HP',
      ),
    ]);

    final bubble = _dark ? const Color(0xFF123524) : const Color(0xFFDCF8C6);

    final payForm = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        section('Metode pembayaran'),
        SizedBox(
          width: double.infinity,
          child: CupertinoSlidingSegmentedControl<String>(
            groupValue: _buyPay,
            backgroundColor: segBg,
            thumbColor: _dark ? const Color(0xFF636366) : Colors.white,
            children: {
              for (final m in kLicensePayMethods)
                m: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(
                    m,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: onSurface,
                    ),
                  ),
                ),
            },
            onValueChanged: (v) {
              if (v != null) setState(() => _buyPay = v);
            },
          ),
        ),
        if (_buyPay == 'E-Wallet') ...[
          section('Pilih e-wallet'),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<String>(
              groupValue: _buyWallet,
              backgroundColor: segBg,
              thumbColor: _dark ? const Color(0xFF636366) : Colors.white,
              children: {
                for (final w in kEWallets)
                  w.name: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    child: Text(
                      w.name,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: onSurface,
                      ),
                    ),
                  ),
              },
              onValueChanged: (v) {
                if (v != null) setState(() => _buyWallet = v);
              },
            ),
          ),
        ],
        const SizedBox(height: 12),
        _payDetail(),
        section('Cara bayar'),
        _numbered(_payHowTo()),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton.icon(
            onPressed: () => setState(() => _buyStep = 3),
            icon: const Icon(Icons.check_circle_outline_rounded, size: 19),
            label: const Text(
              'Sudah bayar',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: green,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
    );

    final confirmForm = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        section('Data pembeli'),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _buyStep = 0),
          child: group([
            tile(
              Icons.person_rounded,
              const Color(0xFF0A84FF),
              name.isEmpty ? 'Belum diisi' : name,
              wa.isEmpty
                  ? 'Ketuk untuk isi Nama & WhatsApp di halaman Aktivasi'
                  : '$wa · ketuk untuk ubah',
              check: false,
            ),
          ]),
        ),
        section('Pembayaran'),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _buyStep = 2),
          child: group([
            tile(
              Icons.payments_rounded,
              green,
              _buyPayLabel,
              kLicensePrice.isEmpty
                  ? 'Ketuk untuk ubah'
                  : 'Rp $kLicensePrice · ketuk untuk ubah',
              check: false,
            ),
          ]),
        ),
        section(_payUserLabel),
        TextField(
          controller: _payUserCtl,
          decoration: _dec(
            _payUserLabel,
            Icons.account_circle_outlined,
            hint: 'Seperti yang tampil di aplikasi pembayaranmu',
            fill: fill,
          ),
        ),
        section('Catatan'),
        TextField(
          controller: _noteCtl,
          maxLines: 2,
          minLines: 1,
          decoration: _dec(
            'Catatan (opsional)',
            Icons.edit_note_rounded,
            hint: 'Pertanyaan atau permintaan khusus',
            fill: fill,
          ),
        ),
        section('Pratinjau chat'),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: bubble,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(
            _buyMessage(),
            style: TextStyle(fontSize: 12.5, height: 1.45, color: onSurface),
          ),
        ),
        section('Langkah konfirmasi'),
        _numbered(const [
          'Tekan tombol di bawah untuk mengirim chat konfirmasi ke admin lewat WhatsApp.',
          'Kirim bukti pembayaran (screenshot atau foto struk) di chat yang sama.',
          'Admin akan mengirim kode aktivasi ke nomor WhatsApp kamu. Pastikan nomor di atas sudah benar.',
          'Masukkan kode itu di halaman Aktivasi, lalu tekan Aktifkan.',
        ]),
        if (_buyError != null) ...[
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 16,
                color: Color(0xFFFF3B30),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _buyError!,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Color(0xFFFF3B30),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton.icon(
            onPressed: _busy ? null : _buy,
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text(
              _busy ? 'Memeriksa…' : 'Kirim konfirmasi lewat WhatsApp',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: green,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: _busy ? null : _copyBuy,
              child: const Text('Salin pesan'),
            ),
            TextButton(
              onPressed: () => setState(() => _buyStep = 0),
              child: const Text('Sudah punya kode'),
            ),
          ],
        ),
      ],
    );

    final textColor = onSurface;

    Widget backBtn(String label, VoidCallback onTap) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onTap,
        icon: const Icon(Icons.chevron_left_rounded, size: 24),
        label: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.only(right: 10),
          minimumSize: const Size(0, 36),
        ),
      ),
    );

    Widget header(String title, String subtitle) => Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                  color: textColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(subtitle, style: const TextStyle(fontSize: 13, color: _sub)),
            ],
          ),
        ),
        if (kLicensePrice.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0x1F1FA855),
              borderRadius: BorderRadius.circular(99),
            ),
            child: const Text(
              'Rp $kLicensePrice',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: green,
              ),
            ),
          ),
      ],
    );

    final deviceLine = Text(
      'PC ini: ${LicenseService.instance.deviceName}',
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11.5, color: _sub),
    );

    // Halaman 1: apa yang kamu dapatkan.
    if (_buyStep == 1) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          backBtn('Aktivasi', () => setState(() => _buyStep = 0)),
          const SizedBox(height: 6),
          header('Beli lisensi', 'Sekali bayar · 1 PC + 1 HP · update gratis'),
          section('Yang akan kamu dapatkan'),
          benefits,
          const SizedBox(height: 18),
          SizedBox(
            height: 50,
            child: FilledButton.icon(
              onPressed: () => setState(() => _buyStep = 2),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text(
                'Lanjut ke pembayaran',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: green,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          deviceLine,
        ],
      );
    }

    // Halaman 2: pembayaran (cara bayar lengkap).
    if (_buyStep == 2) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          backBtn('Paket', () => setState(() => _buyStep = 1)),
          const SizedBox(height: 6),
          header('Pembayaran', 'Pilih metode, bayar sesuai nominal'),
          payForm,
          const SizedBox(height: 14),
          deviceLine,
        ],
      );
    }

    // Halaman 3: sudah bayar, konfirmasi lewat WhatsApp.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        backBtn('Pembayaran', () => setState(() => _buyStep = 2)),
        const SizedBox(height: 6),
        header('Konfirmasi bayar', 'Kirim bukti, kode aktivasi dikirim admin'),
        confirmForm,
        const SizedBox(height: 14),
        deviceLine,
      ],
    );
  }

  // ------------------------------------------------ detail pembayaran

  /// Halaman yang tampil bila ada permintaan pembelian yang menunggu dicek
  /// (0 = aktivasi, 1-3 = alur beli, 4 = permintaan terkirim).
  int get _shownStep {
    if (_buyStep == 0) return 0;
    if (LicenseService.instance.hasPending) return 4;
    return _buyStep == 4 ? 1 : _buyStep;
  }

  Future<void> _cancelPending() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan permintaan?'),
        content: const Text(
          'Permintaan dibatalkan dan form pembelian terbuka lagi. Jika kamu '
          'sudah membayar, jangan dibatalkan: tunggu admin atau hubungi '
          'lewat WhatsApp.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Kembali'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF3B30),
            ),
            child: const Text('Batalkan'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final svc = LicenseService.instance;
    await svc.cancelRequest(); // kabari server agar tidak dianggap ganda
    await svc.clearPending();
    if (!mounted) return;
    setState(() => _buyStep = 1);
  }

  void _lockEnded() {
    LicenseService.instance.clearPending();
    if (mounted) setState(() => _buyStep = 1);
  }

  /// Halaman 4: permintaan terkirim, menunggu admin mengecek.
  Widget _sentPage() {
    final svc = LicenseService.instance;
    const blue = Color(0xFF0A84FF);
    final onSurface = Theme.of(context).colorScheme.onSurface;

    Widget row(String l, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(l, style: const TextStyle(fontSize: 13, color: _sub)),
          ),
          Expanded(
            child: Text(
              v.isEmpty ? '-' : v,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    Widget card(Widget child) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line, width: 0.5),
      ),
      child: child,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _buyStep = 0),
            icon: const Icon(Icons.chevron_left_rounded, size: 24),
            label: const Text(
              'Aktivasi',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(right: 10),
              minimumSize: const Size(0, 36),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: Container(
            width: 68,
            height: 68,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0x1F0A84FF),
            ),
            child: const Icon(
              Icons.hourglass_top_rounded,
              size: 34,
              color: blue,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Permintaan terkirim',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            color: onSurface,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Mohon tunggu, admin sedang mengecek pembayaranmu.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.4, color: _sub),
        ),
        const SizedBox(height: 20),
        card(
          Column(
            children: [
              row('Nama', svc.pendingName),
              row('WhatsApp', svc.pendingWa),
              row('Pembayaran', svc.pendingPay),
              if (kLicensePrice.isNotEmpty) row('Nominal', 'Rp $kLicensePrice'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        card(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded, size: 18, color: blue),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  svc.pendingWa.isEmpty
                      ? 'Kode aktivasi akan dikirim admin lewat WhatsApp.'
                      : 'Kode aktivasi akan dikirim admin ke WhatsApp '
                            '${svc.pendingWa}. Pastikan nomor itu benar. '
                            'Belum kirim bukti? Buka WhatsApp lagi dan '
                            'lampirkan buktinya.',
                  style: const TextStyle(fontSize: 12.5, height: 1.45),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        card(
          Row(
            children: [
              const Icon(Icons.lock_clock_rounded, size: 18, color: _sub),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Form pembelian terkunci. Terbuka lagi dalam',
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: _sub),
                ),
              ),
              const SizedBox(width: 8),
              _Countdown(onDone: _lockEnded),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: () => setState(() => _buyStep = 0),
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Masukkan kode aktivasi',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 46,
          child: OutlinedButton.icon(
            onPressed: () => openExternalUrl(
              '$kLicenseWaUrl?text=${Uri.encodeComponent(svc.pendingMsg)}',
            ),
            icon: const Icon(Icons.send_rounded, size: 17),
            label: const Text(
              'Buka WhatsApp lagi',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _cancelPending,
          style: TextButton.styleFrom(foregroundColor: const Color(0xFFFF3B30)),
          child: const Text('Batalkan permintaan'),
        ),
        const SizedBox(height: 10),
        Text(
          'PC ini: ${svc.deviceName}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11.5, color: _sub),
        ),
      ],
    );
  }

  /// Daftar langkah bernomor dalam kartu.
  Widget _numbered(List<String> steps) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _line, width: 0.5),
    ),
    child: Column(
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x1F1FA855),
                  ),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1FA855),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    steps[i],
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  /// Cara bayar sesuai metode yang dipilih.
  List<String> _payHowTo() {
    final amt = kLicensePrice.isEmpty
        ? 'sesuai harga lisensi'
        : 'Rp $kLicensePrice';
    const proof = 'Simpan bukti pembayaran (screenshot atau foto struk).';
    const next = 'Setelah itu tekan "Sudah bayar" di bawah.';
    if (_buyPay == 'QRIS') {
      return [
        'Buka aplikasi bank atau e-wallet apa saja yang mendukung QRIS.',
        'Pilih Scan / Bayar, lalu arahkan kamera ke kode QR di atas.',
        'Pastikan nominal $amt, lalu konfirmasi pembayaran.',
        proof,
        next,
      ];
    }
    if (_buyPay == 'E-Wallet') {
      return [
        'Buka aplikasi $_buyWallet, pilih Kirim / Transfer ke nomor.',
        'Masukkan nomor $_buyWallet di atas (tombol Salin) dengan nominal $amt.',
        'Cek nama penerima, lalu konfirmasi pembayaran.',
        proof,
        next,
      ];
    }
    return [
      'Buka m-banking atau ATM, pilih transfer ke ${kBankAccounts.first.name} (atau antarbank).',
      'Masukkan nomor rekening di atas (tombol Salin) dengan nominal $amt.',
      'Cek nama penerima, lalu selesaikan transfer.',
      proof,
      next,
    ];
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label disalin.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Logo dari assets/images/payment/<key>.png (cadangan: kotak abu).
  Widget _payLogo(String key, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      '$kPayAssetDir/$key.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) =>
          Container(width: size, height: size, color: _sub),
    ),
  );

  Widget _payRow(_PayAccount a) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Row(
      children: [
        _payLogo(a.key, 38),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.name, style: const TextStyle(fontSize: 12.5, color: _sub)),
              const SizedBox(height: 2),
              Text(
                a.number,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: () =>
              _copyText(a.number.replaceAll(' ', ''), 'Nomor ${a.name}'),
          child: const Text('Salin'),
        ),
      ],
    ),
  );

  Widget _qrisBox() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _line, width: 0.5),
    ),
    child: Column(
      children: [
        Row(
          children: [
            _payLogo('qris_logo', 30),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Scan QRIS',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            if (kLicensePrice.isNotEmpty)
              const Text(
                'Rp $kLicensePrice',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
          ],
        ),
        const SizedBox(height: 14),
        // QR harus di atas latar putih supaya terbaca kamera.
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Image.asset(
            kQrisAsset,
            width: 220,
            height: 220,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox(
              width: 220,
              height: 220,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Gambar QRIS belum ada.\nTaruh file di\n$kQrisAsset',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: _grey),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// Rincian rekening / e-wallet / QRIS sesuai metode yang dipilih.
  Widget _payDetail() {
    Widget box(List<_PayAccount> list) => Container(
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line, width: 0.5),
      ),
      child: Column(
        children: [
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0)
              Divider(height: 0.5, thickness: 0.5, indent: 62, color: _line),
            _payRow(list[i]),
          ],
        ],
      ),
    );

    final isQris = _buyPay == 'QRIS';
    final list = _buyPay == 'E-Wallet'
        ? kEWallets.where((a) => a.name == _buyWallet).toList()
        : kBankAccounts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        isQris ? _qrisBox() : box(list),
        if (!isQris && kPayHolder.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              'a.n. $kPayHolder',
              style: const TextStyle(fontSize: 12, color: _sub),
            ),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            'Setelah membayar, lanjut ke langkah konfirmasi untuk kirim bukti.',
            style: TextStyle(fontSize: 11.5, color: _sub),
          ),
        ),
      ],
    );
  }

  /// Baris di halaman 1 yang membuka halaman pembelian.
  Widget _buyLink() {
    const green = Color(0xFF1FA855);
    return Material(
      color: _card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _busy ? null : () => setState(() => _buyStep = 1),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _line, width: 0.5),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0x1F1FA855),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.workspace_premium_rounded,
                  size: 23,
                  color: green,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      LicenseService.instance.hasPending
                          ? 'Permintaan sedang dicek'
                          : 'Belum punya kode?',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      LicenseService.instance.hasPending
                          ? 'Ketuk untuk lihat status'
                          : kLicensePrice.isEmpty
                          ? 'Lihat paket & beli lisensi'
                          : 'Lihat paket & beli · Rp $kLicensePrice',
                      style: const TextStyle(fontSize: 12.5, color: _sub),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: _sub),
            ],
          ),
        ),
      ),
    );
  }

  /// Aktivasi, paket, dan pembayaran dengan transisi geser.
  Widget _panel() => AnimatedSwitcher(
    duration: const Duration(milliseconds: 300),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeInCubic,
    layoutBuilder: (cur, prev) => Stack(
      alignment: Alignment.topCenter,
      children: [...prev, if (cur != null) cur],
    ),
    transitionBuilder: (child, anim) => FadeTransition(
      opacity: anim,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.06, 0),
          end: Offset.zero,
        ).animate(anim),
        child: child,
      ),
    ),
    child: KeyedSubtree(
      key: ValueKey(_shownStep),
      child: _shownStep == 0
          ? _formBody()
          : (_shownStep == 4 ? _sentPage() : _buyPage()),
    ),
  );

  Widget _formBody() {
    final textColor = Theme.of(context).colorScheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Aktifkan lisensi',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: textColor,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Isi data kamu dan masukkan kode lisensi. '
          '1 kode berlaku untuk 1 PC dan 1 HP.',
          style: TextStyle(fontSize: 13.5, height: 1.4, color: _sub),
        ),
        const SizedBox(height: 22),
        TextField(
          controller: _nameCtl,
          enabled: !_busy,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: _dec('Nama', Icons.person_outline_rounded),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _waCtl,
          enabled: !_busy,
          keyboardType: TextInputType.phone,
          decoration: _dec(
            'Nomor WhatsApp',
            Icons.phone_iphone_rounded,
            hint: '08xxxxxxxxxx',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _ctl,
          enabled: !_busy,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(
            fontSize: 15.5,
            letterSpacing: 1.2,
            fontWeight: FontWeight.w600,
          ),
          decoration: _dec(
            'Kode lisensi',
            Icons.vpn_key_outlined,
            hint: 'SELL-XXXX-XXXX-XXXX',
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0x1AFF3B30),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 17,
                  color: Color(0xFFFF3B30),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: Color(0xFFFF3B30),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: Colors.white,
                    ),
                  )
                : const Text(
                    'Aktifkan',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
          ),
        ),
        if (widget.canRetry)
          TextButton(
            onPressed: _busy ? null : widget.onRetry,
            child: const Text('Coba lagi'),
          ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            Icon(Icons.lock_rounded, size: 13, color: _sub),
            SizedBox(width: 5),
            Text(
              'Aktivasi sekali saja · terkunci ke 1 PC & 1 HP',
              style: TextStyle(fontSize: 11.5, color: _sub),
            ),
          ],
        ),
        const SizedBox(height: 22),
        _buyLink(),
        const SizedBox(height: 14),
        Text(
          'PC ini: ${LicenseService.instance.deviceName}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11.5, color: _sub),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth >= 860) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 11, child: _hero(compact: false)),
                Expanded(
                  flex: 9,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 40,
                        vertical: 28,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: _entrance(_panel()),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          return SingleChildScrollView(
            child: Column(
              children: [
                _hero(compact: true),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: _entrance(_panel()),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
