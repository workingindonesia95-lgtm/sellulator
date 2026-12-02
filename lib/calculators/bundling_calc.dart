// ============================================================================
// BUNDLING: hitung paket bundling per marketplace.
//
// Beberapa produk digabung jadi satu paket dengan satu harga jual. Biaya
// platform, program, status toko, dan pajak dihitung oleh mesin brand yang
// SAMA dengan kalkulator satuan (lewat ShopeeBulk, LazadaBulk, TikTokBulk,
// BlibliBulk, AkulakuBulk), jadi metode hitungnya persis satuan.
//
// Tampilan: Input | Program & biaya | Hasil | Rincian penghasilan. Layar >= 1480: 4 kolom;
// >= 1180: 3 kolom (Hasil + Rincian digabung); >= 900: Input + Program kiri, Hasil + Rincian kanan;
// sempit: satu halaman gulir. Kartu Rincian Penghasilan memakai
// susunan yang sama dengan kalkulator satuan.
//
// Bedanya dengan satuan: tiap produk punya kategori sendiri (lintas kategori).
//  - Tiap produk dihitung sendiri oleh mesin untuk SATU pcs (harga per pcs, kategori,
//    dan batas maks per pcs-nya), lalu biaya per kuantitas (admin, Gratis Ongkir XTRA, Promo XTRA,
//    Live/Video XTRA, pre-order) dikalikan jumlah unit. Batas "maks" per kuantitas
//    jadi dicek per unit, sesuai aturan Shopee.
//  - Harga paket dibagi ke tiap kelompok menurut harga normal produk (atau
//    modal bila harga normal belum lengkap).
//  - Biaya tetap per pesanan (mis. biaya proses pesanan) hanya dihitung
//    sekali untuk seluruh paket, bukan per kategori / per unit. Untuk Shopee: biaya proses
//    pesanan Rp1.250, SPayLater XTRA, dan Program Hemat Biaya Kirim Rp350 (Rp520 mulai 1 Des 2026).
// ============================================================================
import 'dart:async' show Timer;
import 'dart:io' show Platform;
import 'dart:math' show max, min;
import 'dart:ui' show FontFeature, PointerDeviceKind;

import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, CupertinoIcons, CupertinoSwitch, showCupertinoDialog;
import 'package:flutter/material.dart';

import '../app/palette.dart'
    show accent, cBg, cLine, cMute, cSub, cSurface, cSurface2, cText, isDark, syncPalette;
import 'akulaku_calculator.dart' show AkulakuBulk;
import 'blibli_calculator.dart' show BlibliBulk;
import '../app/nav.dart' show appNavKey, titleBarExtra, titleBarLeading;
import 'compare_brand.dart' show cmpRp;
import 'coret_saran.dart';
import 'lazada_calculator.dart' show LazadaBulk;
import 'massal_engine.dart';
import 'rp_input.dart';
import 'shopee_calculator.dart' show ShopeeBulk;
import 'tiktokshop_calculator.dart' show TikTokBulk;

const Color _merah = Color(0xFFFF3B30);
const Color _hijauTua = Color(0xFF0E9F6E);
const Color _oranye = Color(0xFFFF9500);
const Color _biru = Color(0xFF007AFF);
const Color _ungu = Color(0xFF9333EA);
const Color _tosca = Color(0xFF0891B2);

/// Hijau / merah / oranye iOS yang tetap terbaca jelas di mode terang maupun gelap
/// (dipakai untuk angka dan label penting supaya tidak samar).
Color get _untungWarna => isDark ? const Color(0xFF30D158) : const Color(0xFF1E8E3E);
Color get _rugiWarna => isDark ? const Color(0xFFFF6961) : const Color(0xFFD70015);
Color get _oranyeTeks => isDark ? const Color(0xFFFF9F0A) : const Color(0xFFC93400);

/// Warna netral kartu produk dalam paket: berselang-seling gelap ↔ terang
/// (produk 1 gelap, 2 terang, 3 gelap, dst.) dan mengikuti tema dark / light.
class _NetralProduk {
  const _NetralProduk(this.kartu, this.kotak, this.garis);
  final Color kartu; // latar kartu
  final Color kotak; // latar kotak isian di dalam kartu
  final Color garis; // garis tepi kartu
}

_NetralProduk _netralProduk(int n) {
  final gelap = n.isEven;
  if (isDark) {
    return gelap
        ? const _NetralProduk(Color(0xFF0A0A0A), Color(0xFF1C1C1E), Color(0xFF2C2C2E))
        : const _NetralProduk(Color(0xFF2C2C2E), Color(0xFF1C1C1E), Color(0xFF48484A));
  }
  return gelap
      ? const _NetralProduk(Color(0xFFFFFFFF), Color(0xFFF2F2F7), Color(0xFFD1D1D6))
      : const _NetralProduk(Color(0xFFE5E5EA), Color(0xFFFFFFFF), Color(0xFFC7C7CC));
}

/// Warna brand untuk tombol dan judul.
const Map<String, Color> _warnaBrand = {
  'shopee': Color(0xFFEE4D2D),
  'lazada': Color(0xFF0F146D),
  'tiktokshop': Color(0xFFFE2C55),
  'blibli': Color(0xFF0095DA),
  'akulaku': Color(0xFFE5242B),
};

/// Mesin hitung per brand (dipakai bersama semua layar bundling).
final Map<String, BulkEngine> _mesinBundling = {
  'shopee': ShopeeBulk(),
  'lazada': LazadaBulk(),
  'tiktokshop': TikTokBulk(),
  'blibli': BlibliBulk(),
  'akulaku': AkulakuBulk(),
};

/// Samakan id brand dari dashboard (mis. 'tiktok' / 'tiktok_shop').
String bundlingIdBrand(String id) {
  final k = id.toLowerCase();
  return (k == 'tiktok' || k == 'tiktok_shop') ? 'tiktokshop' : k;
}

/// Angka dari ketikan: "75.000" -> 75000, "1,5" -> 1.5.
double? _angka(String t) {
  final s = t.replaceAll(RegExp(r'[^0-9,.\-]'), '');
  if (s.isEmpty) return null;
  return double.tryParse(s.replaceAll('.', '').replaceAll(',', '.'));
}

/// Berat dari ketikan, hasil dalam gram: "500" / "500 gr" -> 500, "1,5 kg" / "1.5kg" -> 1500, "2 kg" -> 2000.
/// Tanpa satuan dianggap gram.
double? _gram(String t) {
  final s = t.trim().toLowerCase();
  if (s.isEmpty) return null;
  final kg = RegExp(r'kg|kilo').hasMatch(s);
  if (!kg) return _angka(s);
  final m = RegExp(r'[0-9][0-9.,]*').firstMatch(s)?.group(0);
  if (m == null) return null;
  // "1.500 kg" (titik ribuan) vs "1.5 kg" / "1,5 kg" (desimal)
  final v = RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(m) ? m.replaceAll('.', '') : m.replaceAll(',', '.');
  final n = double.tryParse(v);
  return n == null ? null : n * 1000;
}

/// Ukuran dalam cm: "50" / "50 cm" / "12,5" -> 50 / 50 / 12.5.
double? _cm(String t) => double.tryParse(t.replaceAll(RegExp(r'[^0-9,.]'), '').replaceAll(',', '.'));

String _labelKode(String k) {
  final s = k.replaceAll('_', ' ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

String _labelStatus(String k) => switch (k) {
  'non_star' => 'Non-Star',
  'star' => 'Star / Star+',
  'mall' => 'Mall',
  'reguler' => 'Reguler',
  'flagship' => 'Flagship Store',
  'instore' => 'Instore',
  _ => _labelKode(k),
};

/// Satu produk di dalam paket.
class _Item {
  BulkCat? kat;
  final TextEditingController modal = RpController();
  final TextEditingController lain = RpController(); // biaya lainnya khusus produk ini
  final TextEditingController harga = RpController(); // harga normal / pcs
  final TextEditingController berat = TextEditingController(); // gram / pcs

  /// Combo hemat: tiap produk dihitung 1 pcs.
  double get jumlah => 1;
  double get lainNilai => _angka(lain.text) ?? 0;
  double get modalTotal => (_angka(modal.text) ?? 0) * jumlah;
  double? get hargaTotal {
    final h = _angka(harga.text);
    return h == null ? null : h * jumlah;
  }

  double? get beratTotal {
    final b = _gram(berat.text);
    return b == null ? null : b * jumlah;
  }

  void dispose() {
    modal.dispose();
    lain.dispose();
    harga.dispose();
    berat.dispose();
  }
}

/// Satu baris rincian gabungan (sudah dijumlah lintas kategori).
class _Gab {
  _Gab(this.grup, this.label, this.note, this.amount);
  final String grup;
  final String label;
  final String? note;
  double amount;

  /// True = biaya per pesanan (bukan per produk): proses pesanan, SPayLater, PPh 22, dll.
  bool perPesanan = false;

  /// Nama produk yang dikecualikan dari biaya ini (mis. pre-order), nominalnya Rp0.
  final List<String> kecuali = [];

  /// Rincian per produk (kosong bila baris ini biaya tetap per pesanan).
  final List<_Bagian> bagian = [];
}

/// Porsi satu produk di sebuah baris biaya: tarif per pcs × jumlah pcs.
class _Bagian {
  _Bagian({
    required this.kategori,
    required this.porsi,
    required this.nama,
    required this.qty,
    required this.note,
    required this.perUnit,
    required this.amount,
    required this.tetap,
  });
  final String kategori; // kategori lengkap produk ini
  final double porsi; // bagian harga paket untuk produk ini (dasar hitung tarif)
  final String nama;
  final double qty;
  final String? note; // catatan mesin (tarif kategori produk ini)
  final double perUnit; // biaya per 1 pcs
  final double amount; // perUnit × qty (atau nominal tetap bila per pesanan)
  final bool tetap; // true = biaya per pesanan, dihitung sekali
}

/// Kelompok produk berkategori sama.
class _G {
  _G(this.kat);
  final BulkCat kat;
  String nama = '';
  double sell = 0;
  double modal = 0;
  double qty = 0; // total kuantitas produk di kelompok ini
  ({String pct, String label})? admin;
  late BulkCalc hasil;
  final Set<String> flat = {};
}

/// Hasil per kelompok kategori (untuk dialog rincian penghasilan).
class _Kel {
  _Kel({
    required this.label,
    required this.sell,
    required this.modal,
    required this.potongan,
    required this.dana,
    required this.laba,
    required this.admin,
  });
  final String label;
  final double sell, modal, potongan, dana, laba;
  final ({String pct, String label})? admin;
}

/// Tingkat saran harga cepat.
class _Tingkat {
  const _Tingkat(this.nama, this.margin, this.warna);
  final String nama;
  final double margin;
  final Color warna;
}

const List<_Tingkat> _daftarTingkat = [
  _Tingkat('Impas', 0, _merah),
  _Tingkat('Tipis', 3, _oranye),
  _Tingkat('Sedang', 10, _biru),
  _Tingkat('Tinggi', 20, _hijauTua),
  _Tingkat('Premium', 30, _ungu),
  _Tingkat('Eksklusif', 40, _tosca),
];

/// 34.8 -> "34.8", 10.0 -> "10".
String _pct(double v, [int d = 1]) {
  final s = v.toStringAsFixed(d);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

/// Satu produk di rincian penghasilan: bagian harga paket + modalnya.
class _Prod {
  _Prod({
    required this.nama,
    required this.kategori,
    required this.qty,
    required this.hargaSatuan,
    required this.sell,
    required this.modal,
  });
  final String nama, kategori;
  final double qty;
  final double? hargaSatuan; // harga normal per pcs (null bila belum diisi)
  final double sell; // bagian harga paket untuk produk ini
  final double modal;
  double biaya = 0; // biaya platform per kuantitas produk ini (tanpa biaya per pesanan)
  ({String pct, String label})? admin;
}

/// Hasil gabungan seluruh paket.
class _Hasil {
  _Hasil({
    required this.sell,
    required this.laba,
    required this.potongan,
    required this.dana,
    required this.rincian,
    required this.peringatan,
    required this.kategori,
    required this.kel,
    this.produk = const [],
  });
  final List<_Prod> produk;
  final double sell, laba, potongan, dana;
  final List<_Gab> rincian;
  final List<String> peringatan;
  final List<String> kategori;
  final List<_Kel> kel;
  double get margin => sell > 0 ? laba / sell * 100 : 0;
}

/// Satu baris di gelembung penjelasan (label kiri, nilai kanan).
class _InfoBaris {
  const _InfoBaris(this.k, this.v, {this.tebal = false, this.warna});
  final String k, v;
  final bool tebal;
  final Color? warna;
}

/// Biaya satu program opsional pada paket saat ini (untuk tile program yang tampil langsung).
class _DampakProgram {
  const _DampakProgram({required this.jumlah, required this.tarif, required this.baris});
  final double jumlah; // tambahan potongan platform bila program aktif
  final String? tarif; // tarif ringkas, mis. "4,5%" atau "Utama 6% · Tambahan 4%"
  final List<_InfoBaris> baris; // rincian untuk gelembung ikon ?
}

/// Isi yang ingin ditaruh layar ini di bilah judul jendela (panah kembali, Contoh, Reset).
class TopBarKonten {
  const TopBarKonten({this.leading, this.judul, this.actions = const []});
  final Widget? leading;
  final String? judul;
  final List<Widget> actions;
}

/// Penghubung ke bilah judul jendela, yang digambar di luar file ini.
/// Layar mengisi [konten]; bilah judul menampilkannya lewat ValueListenableBuilder dan
/// mengubah [dipakai] menjadi true. Selama [dipakai] false, layar menampilkan
/// panah kembali, Contoh, dan Reset di header-nya sendiri.
class TopBarSlot {
  TopBarSlot._();
  static final ValueNotifier<TopBarKonten?> konten = ValueNotifier<TopBarKonten?>(null);
  static bool dipakai = false;
}

class BundlingScreen extends StatefulWidget {
  const BundlingScreen({super.key, required this.brandId});

  /// 'shopee' | 'lazada' | 'tiktokshop' | 'blibli' | 'akulaku'
  final String brandId;

  @override
  State<BundlingScreen> createState() => _BundlingScreenState();
}

class _BundlingScreenState extends State<BundlingScreen> {
  late final String _id = bundlingIdBrand(widget.brandId);
  late final BulkEngine _m = _mesinBundling[_id] ?? _mesinBundling['shopee']!;
  Color get _warna => _warnaBrand[_id] ?? accent;

  bool _memuat = true;
  bool _kolomBanyak = false; // layout >= 900: kolom sendiri-sendiri, produk disusun ke bawah
  // Pilihan pengguna untuk susunan daftar produk: true = ke bawah (scroll bawah), false = geser samping.
  // null = ikut layar (layar lebar: ke bawah, layar sempit: geser samping).
  bool? _produkBawah;
  bool get _susunBawah => _produkBawah ?? _kolomBanyak;
  String? _gagalMuat;

  // Title bar jendela (desktop): panah kembali di kiri (titleBarLeading), Contoh & Reset di kanan
  // sejajar ikon pengaturan (titleBarExtra). Di HP tetap memakai AppBar.
  static final bool _desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  Widget? _titleLead;
  Widget? _titleBtn;
  bool? _titleAda;
  bool _titleRegScheduled = false;

  Widget _buatTitleBtn(bool ada) => ada
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _TombolBar(
              tip: 'Isi contoh data supaya langsung bisa dicoba',
              onTap: _contoh,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: const _TeksBar('Contoh'),
            ),
            const SizedBox(width: 2),
            _TombolBar(
              tip: 'Kosongkan semua isian',
              onTap: _reset,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: const _TeksBar('Reset'),
            ),
          ],
        )
      : const SizedBox.shrink();

  /// Pasang / segarkan tombol di title bar (juga setelah hot reload dan saat status muat berubah).
  void _pasangTitle() {
    if (!_desktop) return;
    final ada = !_memuat && _gagalMuat == null;
    if (_titleBtn != null &&
        _titleAda == ada &&
        identical(titleBarExtra.value, _titleBtn) &&
        identical(titleBarLeading.value, _titleLead)) {
      return;
    }
    if (_titleRegScheduled) return;
    _titleRegScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _titleRegScheduled = false;
      if (!mounted) return;
      final a = !_memuat && _gagalMuat == null;
      _titleAda = a;
      _titleBtn = _buatTitleBtn(a);
      _titleLead = Navigator.of(context).canPop()
          ? _TombolBar(
              tip: 'Kembali',
              kiri: true,
              width: 38,
              onTap: () => Navigator.of(context).maybePop(),
              child: const Icon(CupertinoIcons.chevron_back, size: 22, color: Colors.white),
            )
          : null;
      titleBarExtra.value = _titleBtn;
      titleBarLeading.value = _titleLead;
    });
  }

  final BulkSetting _set = BulkSetting();

  final List<_Item> _items = [_Item(), _Item()];
  final TextEditingController _hargaPaket = RpController();
  final TextEditingController _extra = RpController();
  final TextEditingController _aff = TextEditingController();
  // Ukuran paket (cm), opsional: dipakai bersama berat untuk menentukan ukuran Biasa / Khusus (Shopee).
  final TextEditingController _beratPaket = TextEditingController(); // berat seluruh paket (gr / kg)
  bool _ukuranLanjut = false; // tingkat lanjut: isi dimensi
  // Pilihan ukuran manual (Shopee): null = otomatis dari berat / dimensi, 'biasa' / 'khusus' = dipilih langsung
  // supaya seller tidak perlu mengisi berat. Sama dengan pilihan Ukuran Biasa / Khusus di kalkulator satuan.
  String? _ukuranManual;
  bool _aturanUkuran = false; // aturan Biasa / Khusus: terbuka atau dilipat
  final TextEditingController _pjg = TextEditingController();
  final TextEditingController _lbr = TextEditingController();
  final TextEditingController _tgg = TextEditingController();
  // Biaya tambahan buatan sendiri (platform / seller), seperti di kalkulator satuan:
  // tiap biaya punya nama, nilai Rp atau % dari harga jual (+ batas maks), dan bisa dimatikan.
  final List<_BiayaKustom> _kustom = [];
  bool _kustomSeller = false;
  final TextEditingController _target = TextEditingController(text: '10');
  // Harga coret (markup): diisi lewat diskon % atau lewat harga coret langsung.
  final TextEditingController _coretIn = RpController();
  bool _coretPakaiDiskon = true;
  bool _coretManual = false; // false = ikut saran otomatis sesuai kategori
  double _coretDiskon = 0; // nilai geser manual (%)

  // Cache saran harga (dihitung ulang hanya bila isian berubah).
  String? _sigSaran;
  final Map<int, double?> _saranCache = {};
  final Map<String, Set<String>> _flatSaran = {};
  final ScrollController _rakProduk = ScrollController(); // geser samping daftar produk

  @override
  void initState() {
    super.initState();
    _muat();
  }

  @override
  void dispose() {
    final mine = _titleBtn;
    final lead = _titleLead;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mine != null && identical(titleBarExtra.value, mine)) titleBarExtra.value = null;
      if (lead != null && identical(titleBarLeading.value, lead)) titleBarLeading.value = null;
    });
    _tutupPop();
    for (final i in _items) {
      i.dispose();
    }
    _hargaPaket.dispose();
    _rakProduk.dispose();
    _extra.dispose();
    _aff.dispose();
    _beratPaket.dispose();
    _pjg.dispose();
    _lbr.dispose();
    _tgg.dispose();
    _target.dispose();
    _coretIn.dispose();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      await _m.ensureLoaded();
      if (!_m.ready) _gagalMuat = _m.error ?? 'Data tarif belum terbaca.';
    } catch (e) {
      _gagalMuat = 'Data tarif gagal dimuat (${e.runtimeType}).';
    }
    if (mounted) setState(() => _memuat = false);
  }

  void _ubah([VoidCallback? f]) => setState(() => f?.call());

  // ------------------------------------------------------ contoh & reset
  bool get _adaIsi =>
      _hargaPaket.text.trim().isNotEmpty ||
      _extra.text.trim().isNotEmpty ||
      _kustom.isNotEmpty ||
      _aff.text.trim().isNotEmpty ||
      _beratPaket.text.trim().isNotEmpty ||
      _ukuranManual != null ||
      _pjg.text.trim().isNotEmpty ||
      _lbr.text.trim().isNotEmpty ||
      _tgg.text.trim().isNotEmpty ||
      _coretIn.text.trim().isNotEmpty ||
      _coretManual ||
      _items.length > 2 ||
      _items.any(
        (i) =>
            i.kat != null ||
            i.lain.text.trim().isNotEmpty ||
            i.modal.text.trim().isNotEmpty ||
            i.harga.text.trim().isNotEmpty ||
            i.berat.text.trim().isNotEmpty,
      );

  Future<bool> _konfirmasi(String judul, String isi, String aksi, {bool bahaya = false}) async {
    final ok = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(judul),
        content: Padding(padding: const EdgeInsets.only(top: 8), child: Text(isi)),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
          CupertinoDialogAction(
            isDestructiveAction: bahaya,
            isDefaultAction: !bahaya,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(aksi),
          ),
        ],
      ),
    );
    return ok == true;
  }

  BulkCat? _cariKategori(List<String> kata, {String? kecuali}) {
    for (final k in kata) {
      for (final c in _m.kategori) {
        if (c.label != kecuali && c.label.toLowerCase().contains(k)) return c;
      }
    }
    return null;
  }

  /// Isi seluruh form dengan contoh paket 2 produk supaya mudah dicoba.
  Future<void> _contoh() async {
    FocusScope.of(context).unfocus();
    final daftar = _m.kategori;
    if (daftar.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Data kategori belum tersedia.')));
      return;
    }
    if (_adaIsi) {
      final ya = await _konfirmasi('Pakai contoh?', 'Isian yang sekarang akan diganti dengan contoh paket.', 'Pakai contoh');
      if (!ya || !mounted) return;
    }
    final k1 = _cariKategori(['hiasan kepala', 'kaos kaki', 'topi']) ?? daftar.first;
    final BulkCat k2 =
        _cariKategori(['dompet', 'kaos kaki', 'topi', 'tas '], kecuali: k1.label) ??
        daftar.firstWhere((c) => c.label != k1.label, orElse: () => daftar.last);

    _ubah(() {
      while (_items.length > 2) {
        _items.removeLast().dispose();
      }
      void isi(_Item it, BulkCat kat, String modal, String lain, String harga, String berat) {
        it.kat = kat;
        it.modal.text = modal;
        it.lain.text = lain;
        it.harga.text = harga;
        it.berat.clear();
      }

      isi(_items[0], k1, '12000', '1000', '25000', '80');
      isi(_items[1], k2, '15000', '', '35000', '60');
      _hargaPaket.text = '69000';
      _extra.text = '2000';
      _aff.clear();
      _beratPaket.text = '140';
      _pjg.clear();
      _lbr.clear();
      _tgg.clear();
      _ukuranLanjut = false;
      _ukuranManual = null;
      _target.text = '10';
      _coretPakaiDiskon = true;
      _coretManual = false;
      _coretIn.clear();
      _aktifkanProgramContoh();
    });
  }

  /// Contoh: nyalakan beberapa program / biaya opsional (maks. 3 biaya biasa + 1 dari
  /// program pilih-salah-satu). Bila kombinasinya tidak bisa dihitung, dikurangi satu per satu.
  void _aktifkanProgramContoh() {
    final semua = _m.program;
    final calon = <String>[
      for (final p in semua)
        if (p.grup == null) p.kode,
    ].take(3).toList();
    final grupSudah = <String>{};
    for (final p in semua) {
      if (p.grup != null && grupSudah.add(p.grup!) && grupSudah.length == 1) calon.add(p.kode);
    }
    _set.pilih.clear();
    for (var n = calon.length; n >= 0; n--) {
      _set.program
        ..clear()
        ..addAll(calon.take(n));
      if (n == 0 || _jalankan(69000).hasil != null) break;
    }
  }

  /// Kosongkan semua isian (produk, harga paket, status toko, program) ke keadaan awal.
  Future<void> _reset() async {
    FocusScope.of(context).unfocus();
    final ya = await _konfirmasi(
      'Reset semua isian?',
      'Semua produk, harga paket, dan pengaturan akan dikembalikan ke kosong.',
      'Reset',
      bahaya: true,
    );
    if (!ya || !mounted) return;
    _ubah(() {
      while (_items.length > 2) {
        _items.removeLast().dispose();
      }
      for (final it in _items) {
        it.kat = null;
        it.lain.clear();
        it.modal.clear();
        it.harga.clear();
        it.berat.clear();
      }
      _hargaPaket.clear();
      _extra.clear();
      _kustom.clear();
      _kustomSeller = false;
      _aff.clear();
      _beratPaket.clear();
      _ukuranLanjut = false;
      _pjg.clear();
      _lbr.clear();
      _tgg.clear();
      _ukuranManual = null;
      _target.text = '10';
      _coretIn.clear();
      _coretPakaiDiskon = true;
      _coretManual = false;
      _coretDiskon = 0;
      final awal = BulkSetting();
      _set.status = awal.status;
      _set.program
        ..clear()
        ..addAll(awal.program);
      _set.pilih
        ..clear()
        ..addAll(awal.pilih);
      _adminCache.clear();
      _saranCache.clear();
      _flatSaran.clear();
      _sigSaran = null;
    });
  }

  /// Tombol Contoh & Reset di kanan atas (ikon saja di layar sempit).
  List<Widget> _aksiBar(BuildContext context) {
    if (_memuat || _gagalMuat != null) return const [];
    final sempit = MediaQuery.of(context).size.width < 480;
    Widget tombol(IconData ikon, String teks, Color warna, VoidCallback ketuk) {
      // Teks saja (tanpa latar). Mode terang: putih di atas pita biru.
      final w = isDark ? warna : Colors.white;
      if (sempit) {
        return IconButton(tooltip: teks, icon: Icon(ikon, size: 21, color: w), onPressed: ketuk);
      }
      return TextButton(
        style: TextButton.styleFrom(
          foregroundColor: w,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: ketuk,
        child: Text(teks, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
      );
    }

    return [
      tombol(CupertinoIcons.sparkles, 'Contoh', _warna, _contoh),
      tombol(CupertinoIcons.arrow_counterclockwise, 'Reset', _merah, _reset),
      const SizedBox(width: 10),
    ];
  }

  // ------------------------------------------------------------- hitungan
  double get _modalTotal => _items.fold<double>(0, (a, e) => a + e.modalTotal);

  double? get _beratTotal => _gram(_beratPaket.text);

  /// Jumlah harga normal semua produk (null bila ada yang belum diisi).
  double? get _hargaNormalTotal {
    var total = 0.0;
    for (final i in _items) {
      final h = i.hargaTotal;
      if (h == null) return null;
      total += h;
    }
    return total > 0 ? total : null;
  }

  /// Ukuran paket menurut kebijakan Shopee (Gratis Ongkir XTRA):
  /// Biasa = berat < 5 kg, tiap sisi < 60 cm, volume < 20.000 cm³; selain itu Khusus.
  ({bool ada, bool khusus, List<String> alasan, double? berat}) _ukuran() {
    final b = _beratTotal;
    // Dipilih manual: berat / dimensi tidak dipakai untuk menentukan ukuran.
    if (_ukuranManual != null) {
      final k = _ukuranManual == 'khusus';
      return (ada: true, khusus: k, alasan: ['Dipilih manual'], berat: b);
    }
    final p = _cm(_pjg.text), l = _cm(_lbr.text), t = _cm(_tgg.text);
    final sisi = [p, l, t].whereType<double>().where((v) => v > 0).toList();
    final vol = (p != null && l != null && t != null && p > 0 && l > 0 && t > 0) ? p * l * t : null;
    final alasan = <String>[];
    if (b != null && b >= 5000) alasan.add('Berat ${_fmtBerat(b)} (≥ 5 kg)');
    if (sisi.any((v) => v >= 60)) alasan.add('Ada sisi ≥ 60 cm');
    if (vol != null && vol >= 20000) alasan.add('Volume ${rpGroup(vol.round().toString())} cm³ (≥ 20.000)');
    return (ada: b != null || sisi.isNotEmpty, khusus: alasan.isNotEmpty, alasan: alasan, berat: b);
  }

  String _fmtBerat(double g) => g >= 1000 ? '${_pct(g / 1000, 2)} kg' : '${_pct(g, 0)} gr';

  /// Berat yang dikirim ke mesin. Bila ukuran paket membuatnya Khusus tetapi beratnya masih di bawah
  /// 5 kg, dipakai 5.000 gr supaya mesin memilih tarif Ukuran Khusus.
  double? get _beratEfektif {
    final b = _beratTotal;
    if (_id == 'shopee' && _ukuranManual != null) {
      // Pilihan manual menang atas berat: Khusus = minimal 5.000 gr, Biasa = di bawah 5.000 gr.
      if (_ukuranManual == 'khusus') return (b == null || b < 5000) ? 5000 : b;
      return (b == null || b >= 5000) ? 4999 : b;
    }
    if (_id == 'shopee' && _ukuran().khusus && (b == null || b < 5000)) return 5000;
    return b;
  }

  double get _extraPaket => _angka(_extra.text) ?? 0;

  /// Semua biaya lainnya: biaya tambahan paket + biaya lainnya tiap produk.
  double get _extraNilai => _extraPaket + _items.fold<double>(0, (a, e) => a + e.lainNilai);

  double _platNilai(double sell) =>
      _kustom.where((f) => !f.seller && f.aktif).fold<double>(0, (a, f) => a + f.dari(sell));
  double _selNilai(double sell) =>
      _kustom.where((f) => f.seller && f.aktif).fold<double>(0, (a, f) => a + f.dari(sell));

  String _sigKustom() =>
      [for (final f in _kustom) '${f.id}:${f.seller}:${f.persen}:${f.nilai}:${f.maks}:${f.aktif}'].join(',');

  /// Biaya sisi seller untuk harga jual [sell]: tambahan paket + biaya lainnya produk + tambahan seller.
  double _extraTotal(double sell) => _extraNilai + _selNilai(sell);

  /// Biaya yang dikenakan per pesanan sebagai persen dari pesanan (bukan per produk).
  bool _perPesananPersen(String label) {
    final l = label.toLowerCase();
    return l.contains('spaylater') || l.contains('pph');
  }

  String _labelProduk(int n) => n == 0 ? 'Produk Utama' : (_items.length > 2 ? 'Produk Tambahan $n' : 'Produk Tambahan');

  /// Pengecualian pre-order (Shopee): jenis produk tertentu tidak dipotong biaya pre-order
  /// walau programnya aktif. Datanya sama dengan kalkulator satuan (tab "pre-order").
  /// Hasilnya daftar nomor produk (0 = Produk Utama) yang kategorinya dikecualikan.
  List<int> get _produkKecualiPreOrder {
    final m = _m;
    if (_id != 'shopee' || m is! ShopeeBulk) return const [];
    return [
      for (var n = 0; n < _items.length; n++)
        if (_items[n].kat != null && m.preOrderKecuali(_items[n].kat!.label)) n,
    ];
  }

  String _namaKecuali(List<int> idx) => idx.map(_labelProduk).join(', ');

  String get _judulLayar => _id == 'shopee' ? 'Combo Hemat' : 'Bundling ${_m.nama}';

  /// Hitung SATU unit produk di kelompok g. Biaya "per kuantitas" (admin, Gratis Ongkir XTRA,
  /// Promo XTRA maks. Rp60.000, Live/Video XTRA maks. Rp20.000, dst.) berlaku per unit, jadi
  /// batas maks harus dicek di harga per unit lalu dikalikan jumlah unit, bukan di harga seluruh paket.
  /// [sell] = harga seluruh kelompok; hasilnya per 1 unit.
  BulkCalc _panggil(_G g, double sell) {
    final n = max(1.0, g.qty);
    return _m.hitung(
      BulkInput(
        sell: sell / n,
        modal: g.modal / n,
        extra: 0, // biaya tambahan paket dikurangkan sekali di akhir
        aff: _m.punyaAff ? _angka(_aff.text) : null,
        berat: _beratEfektif, // berat + ukuran seluruh paket menentukan ukuran (biasa / khusus)
        kategori: g.kat.label,
        idKategori: '',
        status: _m.normalStatus(_set.status),
        program: {..._set.program},
        biaya: const [],
        pilih: {..._set.pilih},
      ),
    );
  }

  /// Program Hemat Biaya Kirim Shopee: biaya tetap per pesanan (sekali saja).
  /// Rp350 per pesanan, menjadi Rp520 mulai 1 Desember 2026.
  static final DateTime _hematKirimNaik = DateTime(2026, 12, 1);
  double get _hematKirim => DateTime.now().isBefore(_hematKirimNaik) ? 350 : 520;

  ({_Hasil? hasil, String? pesan}) _jalankan(double sell, {Map<String, Set<String>>? flat}) {
    final kosong = [
      for (var n = 0; n < _items.length; n++)
        if (_items[n].kat == null) _labelProduk(n),
    ];
    if (kosong.isNotEmpty) {
      return (hasil: null, pesan: 'Pilih kategori untuk ${kosong.join(', ')}.');
    }

    // Bobot pembagian harga paket: harga normal (bila lengkap), jika tidak modal.
    final pakaiHarga = _hargaNormalTotal != null;
    double bobot(_Item i) => pakaiHarga ? (i.hargaTotal ?? 0) : i.modalTotal;
    var total = _items.fold<double>(0, (a, e) => a + bobot(e));
    final rata = total <= 0;
    if (rata) total = _items.length.toDouble();

    // Tiap produk dihitung sendiri (harga per pcs, kategori, dan batas maks per pcs-nya),
    // lalu dijumlahkan. Dengan begitu rincian bisa menunjukkan biaya per produk.
    final produk = <_Prod>[];
    final daftar = <_G>[];
    for (var n = 0; n < _items.length; n++) {
      final it = _items[n];
      final bagian = sell * (rata ? 1.0 : bobot(it)) / total;
      final g = _G(it.kat!)
        ..nama = _labelProduk(n)
        ..sell = bagian
        ..modal = it.modalTotal
        ..qty = it.jumlah;
      daftar.add(g);
      produk.add(
        _Prod(
          nama: g.nama,
          kategori: it.kat!.label,
          qty: it.jumlah,
          hargaSatuan: _angka(it.harga.text),
          sell: bagian,
          modal: it.modalTotal,
        ),
      );
    }

    try {
      for (final g in daftar) {
        g.hasil = _panggil(g, g.sell);
        // Cari biaya tetap per pesanan bila ada >1 produk atau kuantitas > 1:
        // biaya ini cukup sekali per pesanan, sedangkan biaya lain dikalikan jumlah pcs.
        if (daftar.length < 2 && g.qty <= 1) continue;
        final kunci = g.kat.label;
        final ada = flat?[kunci];
        if (ada != null) {
          g.flat.addAll(ada);
          continue;
        }
        // Baris biaya tetap = jumlahnya sama di dua harga berbeda (dan bukan batas "maks").
        try {
          final probe = _panggil(g, g.sell * 3);
          final peta = {for (final r in probe.rincian) '${r.grup}|${r.label}': r.amount};
          for (final r in g.hasil.rincian) {
            final String? cat = r.note;
            final k = '${r.grup}|${r.label}';
            final a = peta[k];
            if (a != null &&
                r.amount > 0 &&
                (a - r.amount).abs() < 0.5 &&
                !(cat?.toLowerCase().contains('maks') ?? false)) {
              g.flat.add(k);
            }
          }
        } catch (_) {}
        flat?[kunci] = {...g.flat};
      }
    } on BulkError catch (e) {
      return (hasil: null, pesan: e.pesan);
    } catch (e) {
      return (hasil: null, pesan: 'Galat tak terduga saat menghitung (${e.runtimeType}).');
    }

    final gab = <String, _Gab>{};
    final ordSum = <String, double>{};
    final ordMeta = <String, ({String grup, String label, String? note})>{};
    final terlihat = <String>{};
    final warn = <String>[];
    var dup = 0.0, laba = 0.0, pot = 0.0, dana = 0.0;
    // Akumulasi per kategori (untuk kotak "Per Kategori"): [sell, modal, potongan, dana, laba]
    final perKat = <String, List<double>>{};
    final namaKat = <String, String>{};
    final adminKat = <String, ({String pct, String label})?>{};
    for (var i = 0; i < daftar.length; i++) {
      final g = daftar[i];
      final h = g.hasil; // hasil per 1 pcs
      final n = max(1.0, g.qty);
      // Jumlah biaya tetap per pesanan di hasil pcs ini (dihitung sekali, tidak dikali n).
      var tetap = 0.0;
      for (final r in h.rincian) {
        if (g.flat.contains('${r.grup}|${r.label}')) tetap += r.amount;
      }
      var dupG = 0.0;
      laba += n * (h.laba + tetap) - tetap;
      pot += n * (h.potongan - tetap) + tetap;
      dana += n * (h.dana + tetap) - tetap;
      for (final w in h.peringatan) {
        if (!warn.contains(w)) warn.add(w);
      }
      for (final r in h.rincian) {
        final String? cat = r.note;
        final k = '${r.grup}|${r.label}';
        if (_perPesananPersen(r.label)) {
          // SPayLater / PPh 22: dikenakan per pesanan, dihitung ulang dari total pesanan di bawah.
          ordSum[k] = (ordSum[k] ?? 0) + n * r.amount;
          ordMeta[k] = (grup: r.grup, label: r.label, note: cat);
          continue;
        }
        final tiapPesanan = g.flat.contains(k);
        if (tiapPesanan && !terlihat.add(k)) {
          dup += r.amount; // biaya tetap per pesanan: cukup sekali
          dupG += r.amount;
          continue;
        }
        final jumlah = tiapPesanan ? r.amount : r.amount * n; // per kuantitas = dikali pcs
        final e = gab.putIfAbsent(k, () => _Gab(r.grup, r.label, cat, 0));
        e.amount += jumlah;
        if (r.amount == 0 && (cat?.toLowerCase().contains('dikecualikan') ?? false)) e.kecuali.add(g.nama);
        e.bagian.add(
          _Bagian(
            kategori: g.kat.label,
            porsi: g.sell,
            nama: g.nama,
            qty: n,
            note: cat,
            perUnit: r.amount,
            amount: jumlah,
            tetap: tiapPesanan,
          ),
        );
      }
      g.admin = _adminDari(h, g.sell / n);
      produk[i]
        ..admin = g.admin
        ..biaya = n * (h.potongan - tetap);
      final kk = g.kat.label;
      namaKat.putIfAbsent(kk, () => h.kategori);
      adminKat.putIfAbsent(kk, () => g.admin);
      final a = perKat.putIfAbsent(kk, () => [0, 0, 0, 0, 0]);
      a[0] += g.sell;
      a[1] += g.modal;
      a[2] += n * (h.potongan - tetap) + tetap - dupG;
      a[3] += n * (h.dana + tetap) - tetap + dupG;
      a[4] += n * (h.laba + tetap) - tetap + dupG;
    }

    // Biaya per pesanan berbasis persen: hitung dari total pesanan (bukan per produk).
    if (ordSum.isNotEmpty) {
      final utuh = <String, double>{};
      try {
        final o = _panggil(
          _G(daftar.first.kat)
            ..sell = sell
            ..modal = _modalTotal
            ..qty = 1,
          sell,
        );
        for (final r in o.rincian) {
          if (_perPesananPersen(r.label)) utuh['${r.grup}|${r.label}'] = r.amount;
        }
      } catch (_) {}
      for (final e in ordSum.entries) {
        final m = ordMeta[e.key]!;
        final akhir = utuh[e.key] ?? e.value;
        final selisih = e.value - akhir; // hitungan per produk dikurangi hitungan pesanan utuh
        laba += selisih;
        pot -= selisih;
        dana += selisih;
        gab[e.key] = _Gab(m.grup, m.label, m.note, akhir)..perPesanan = true;
      }
    }

    final kel = [
      for (final e in perKat.entries)
        _Kel(
          label: namaKat[e.key] ?? e.key,
          sell: e.value[0],
          modal: e.value[1],
          potongan: e.value[2],
          dana: e.value[3],
          laba: e.value[4],
          admin: adminKat[e.key],
        ),
    ];

    // Program Hemat Biaya Kirim (Shopee): Rp350 per pesanan, Rp520 mulai 1 Des 2026.
    // Dilewati bila mesin Shopee sudah memasukkannya sendiri.
    var hemat = 0.0;
    if (_id == 'shopee' &&
        !gab.values.any((r) => r.label.toLowerCase().contains('hemat biaya kirim'))) {
      hemat = _hematKirim;
      // Taruh di kelompok yang sama dengan Biaya Proses Pesanan (sama-sama biaya tetap per pesanan).
      final grup = gab.values
          .firstWhere(
            (r) => r.label.toLowerCase().contains('proses pesanan'),
            orElse: () => _Gab('Biaya Platform Shopee', '', null, 0),
          )
          .grup;
      final catatan = hemat > 350
          ? 'Biaya tetap Rp${hemat.round()} per pesanan (sejak 1 Desember 2026)'
          : 'Biaya tetap Rp350 per pesanan (menjadi Rp520 mulai 1 Desember 2026)';
      gab['$grup|Program Hemat Biaya Kirim'] = _Gab(grup, 'Program Hemat Biaya Kirim', catatan, hemat)
        ..perPesanan = true;
    }

    // Biaya tambahan platform (Rp atau % dari harga jual, mis. voucher): masuk potongan platform.
    final plat = _platNilai(sell);
    for (final f in _kustom) {
      if (f.seller || !f.aktif) continue;
      final a = f.dari(sell);
      if (a <= 0) continue;
      gab['Biaya Tambahan Platform|${f.id}'] = _Gab(
        'Biaya Tambahan Platform',
        f.nama,
        f.persen
            ? '${_pct(f.nilai, 2)}% dari harga jual${f.maks == null ? '' : ' (maks ${cmpRp(f.maks!)})'}'
            : 'Biaya tetap ${cmpRp(a)}',
        a,
      )..perPesanan = true;
    }
    return (
      hasil: _Hasil(
        sell: sell,
        laba: laba - _extraTotal(sell) - plat + dup - hemat,
        potongan: pot - dup + hemat + plat,
        dana: dana + dup - hemat - plat,
        rincian: gab.values.toList(),
        peringatan: warn,
        kategori: [for (final g in daftar) g.hasil.kategori].toSet().toList(),
        kel: kel,
        produk: produk,
      ),
      pesan: null,
    );
  }

  /// Biaya admin / komisi kategori dari rincian mesin, mis. (pct: '5%', label: 'Biaya admin Non-Star').
  ({String pct, String label})? _adminDari(BulkCalc h, double sell) {
    for (final kata in const ['admin', 'komisi']) {
      for (final r in h.rincian) {
        final l = r.label.toLowerCase();
        if (!l.contains(kata) || l.contains('affil') || l.contains('afili')) continue;
        final String? nt = r.note;
        // Ambil persen yang tepat di depan "dari harga" (tarif akhir). Catatan TikTok
        // dengan diskon GMV Max berbunyi "8% − diskon GMV Max 2% = 6% dari harga produk";
        // regex persen pertama akan salah memakai 8%.
        final m =
            RegExp(r'(\d+(?:[.,]\d+)?)\s*%\s*dari harga').firstMatch(nt ?? '') ??
            RegExp(r'(\d+(?:[.,]\d+)?)\s*%').firstMatch(nt ?? '');
        if (m != null) return (pct: '${m.group(1)}%', label: r.label);
        if (sell > 0 && r.amount > 0) {
          return (pct: '${_pct(r.amount / sell * 100)}%', label: r.label);
        }
      }
    }
    return null;
  }

  /// Biaya admin kategori sebuah produk (untuk ditampilkan di kartu produk).
  final Map<String, ({String pct, String label})?> _adminCache = {};

  ({String pct, String label})? _adminKategori(_Item it) {
    final kat = it.kat;
    if (kat == null) return null;
    final h = it.hargaTotal;
    final sell = (h != null && h > 0) ? h : max(it.modalTotal * 2, 50000.0);
    final kunci = '$_id|${kat.label}|${_set.status}|${_set.program}|${_set.pilih}|${sell.round()}';
    if (_adminCache.containsKey(kunci)) return _adminCache[kunci];
    if (_adminCache.length > 300) _adminCache.clear();
    ({String pct, String label})? hasil;
    try {
      final g = _G(kat)
        ..sell = sell
        ..modal = it.modalTotal
        ..qty = it.jumlah;
      hasil = _adminDari(_panggil(g, sell), sell / max(1.0, it.jumlah));
    } catch (_) {
      hasil = null;
    }
    return _adminCache[kunci] = hasil;
  }

  /// Harga paket terkecil (dibulatkan ke Rp100) yang mencapai margin target.
  double? _hargaUntukMargin(double targetPersen, {Map<String, Set<String>>? flat}) {
    double margin(double s) {
      final r = _jalankan(s, flat: flat).hasil;
      return r == null || s <= 0 ? -1e9 : r.laba / s * 100;
    }

    var lo = max(_modalTotal + _extraNilai, 1.0);
    var hi = max(lo * 2, 10000.0);
    var mHi = margin(hi);
    if (mHi <= -1e8) return null; // belum bisa dihitung (kategori kosong / galat)
    var n = 0;
    while (mHi < targetPersen && n < 30) {
      hi *= 2;
      mHi = margin(hi);
      n++;
    }
    if (mHi < targetPersen) return null;
    for (var i = 0; i < 24; i++) {
      final mid = (lo + hi) / 2;
      if (margin(mid) >= targetPersen) {
        hi = mid;
      } else {
        lo = mid;
      }
    }
    var s = (hi / 100).ceil() * 100.0;
    if (margin(s) < targetPersen) s += 100;
    return s;
  }

  /// Penanda semua isian yang memengaruhi saran harga (harga paket sendiri tidak).
  String _sigInput() {
    final b = StringBuffer('$_id|${_set.status}|${_set.program}|${_set.pilih}|${_extra.text}|${_sigKustom()}|${_aff.text}|${_beratPaket.text}|${_pjg.text}|${_lbr.text}|${_tgg.text}|$_ukuranManual');
    for (final i in _items) {
      b.write('#${i.kat?.label}|${i.modal.text}|${i.lain.text}|${i.harga.text}|${i.berat.text}');
    }
    return b.toString();
  }

  /// Saran harga untuk margin tertentu, di-cache sampai isian berubah.
  double? _saran(double tgt) {
    final sig = _sigInput();
    if (sig != _sigSaran) {
      _sigSaran = sig;
      _saranCache.clear();
      _flatSaran.clear();
    }
    if (_saranCache.length > 60) _saranCache.clear();
    final k = (tgt * 100).round();
    return _saranCache.putIfAbsent(k, () => _hargaUntukMargin(tgt, flat: _flatSaran));
  }

  static String _status(_Hasil h) {
    final l = h.laba.round();
    if (l < 0) return 'Rugi';
    if (l == 0) return 'Impas';
    if (h.margin < 5) return 'Untung tipis';
    if (h.margin < 15) return 'Untung sedang';
    return 'Untung tinggi';
  }

  static Color _warnaStatus(String s) => switch (s) {
    'Untung tipis' => _oranyeTeks,
    'Untung sedang' => _biru,
    'Untung tinggi' => _untungWarna,
    'Rugi' || 'Impas' => _rugiWarna,
    _ => cSub,
  };

  // ------------------------------------------------------------------ UI
  @override
  Widget build(BuildContext context) {
    syncPalette(context);
    _pasangTitle();
    return Scaffold(
      backgroundColor: cBg,
      // Desktop: panah kembali, Contoh, dan Reset ada di title bar jendela, jadi AppBar ini disembunyikan.
      appBar: _desktop ? null : AppBar(
        // Mode terang: pita biru yang sama dengan bilah judul jendela (gradien kiri-kanan),
        // dengan teks putih, supaya panah kembali, Contoh, dan Reset terlihat menyatu di atas.
        backgroundColor: isDark ? cBg : const Color(0xFF021A5D),
        flexibleSpace: isDark
            ? null
            : const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [Color(0xFF021A5D), Color(0xFF0A4AD7)]),
                ),
              ),
        foregroundColor: isDark ? cText : Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 44,
        centerTitle: true,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                tooltip: 'Kembali',
                icon: Icon(CupertinoIcons.chevron_back, size: 22, color: isDark ? _warna : Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null,
        title: Text(
          _judulLayar,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: isDark ? cText : Colors.white),
        ),
        actions: _aksiBar(context),
      ),
      body: _memuat
          ? const Center(child: CircularProgressIndicator())
          : _gagalMuat != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_gagalMuat!, style: const TextStyle(color: _merah)),
              ),
            )
          : LayoutBuilder(
              builder: (context, c) {
                _kolomBanyak = c.maxWidth >= 900;
                final input = _bagianInput();
                final program = _bagianProgram();
                final hasil = [..._bagianCoret(), ..._bagianHasil(), ..._bagianTarget()];
                final rincian = _halRincian();
                Widget kolom(List<Widget> anak, EdgeInsets pad) => SingleChildScrollView(
                  padding: pad,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: anak),
                );

                // Layar sangat lebar: 4 kolom (Input | Program & biaya | Hasil | Rincian penghasilan),
                // sama seperti kalkulator satuan.
                if (c.maxWidth >= 1480) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: kolom(input, const EdgeInsets.fromLTRB(16, 0, 8, 24))),
                      Expanded(flex: 5, child: kolom(program, const EdgeInsets.fromLTRB(8, 0, 8, 24))),
                      Expanded(flex: 5, child: kolom(hasil, const EdgeInsets.fromLTRB(8, 0, 8, 24))),
                      Expanded(flex: 5, child: kolom(rincian, const EdgeInsets.fromLTRB(8, 0, 16, 24))),
                    ],
                  );
                }
                // Layar lebar: 3 kolom (Input | Program & biaya | Hasil + Rincian).
                if (c.maxWidth >= 1180) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 5, child: kolom(input, const EdgeInsets.fromLTRB(16, 0, 8, 24))),
                      Expanded(flex: 5, child: kolom(program, const EdgeInsets.fromLTRB(8, 0, 8, 24))),
                      Expanded(
                        flex: 5,
                        child: kolom([...hasil, const SizedBox(height: 8), ...rincian], const EdgeInsets.fromLTRB(8, 0, 16, 24)),
                      ),
                    ],
                  );
                }
                // Layar sedang: Input + Program di kiri, Hasil + Rincian di kanan.
                if (c.maxWidth >= 900) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: kolom([...input, ...program], const EdgeInsets.fromLTRB(16, 0, 8, 24))),
                      Expanded(
                        flex: 5,
                        child: kolom([...hasil, const SizedBox(height: 8), ...rincian], const EdgeInsets.fromLTRB(8, 0, 16, 24)),
                      ),
                    ],
                  );
                }
                // Layar sempit: satu halaman gulir, rincian penghasilan di paling bawah.
                return kolom(
                  [...input, ...program, const SizedBox(height: 8), ...hasil, const SizedBox(height: 8), ...rincian],
                  const EdgeInsets.fromLTRB(12, 0, 12, 24),
                );
              },
            ),
    );
  }

  // ------------------------------------------------------------ komponen
  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

  Widget _judul(String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            t.toUpperCase(),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cMute),
          ),
        ),
        if (trailing != null) trailing,
      ],
    ),
  );

  /// Keadaan kosong: ikon kecil + penjelasan singkat.
  Widget _kosong(IconData ikon, String teks) => _kartu([
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: _warna.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(ikon, size: 18, color: _warna),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(teks, style: TextStyle(fontSize: 13.5, height: 1.4, color: cSub)),
          ),
        ),
      ],
    ),
  ]);

  /// Kartu bebas isi (gaya iOS: sudut 16, tanpa garis).
  Widget _kartu(List<Widget> anak, {EdgeInsets padding = const EdgeInsets.all(14)}) => SizedBox(
    width: double.infinity,
    child: Material(
      color: cSurface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: anak),
      ),
    ),
  );

  /// Kartu berisi baris-baris dengan pemisah tipis (inset grouped ala iOS).
  Widget _grup(List<Widget> baris) {
    final isi = <Widget>[];
    for (var i = 0; i < baris.length; i++) {
      if (i > 0) isi.add(Divider(height: 0.5, thickness: 0.5, indent: 16, color: cLine));
      isi.add(baris[i]);
    }
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: cSurface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: isi),
      ),
    );
  }

  /// Baris isian: label di kiri, nilai rata kanan. "Rp" / satuan menempel ke angka.
  Widget _barisIsi(
    TextEditingController c,
    String label, {
    String? ket,
    String? hint,
    String? prefix,
    String? suffix,
    bool angka = true,
    bool tebal = false,
  }) {
    final gaya = TextStyle(
      fontSize: tebal ? 15.5 : 14.5,
      fontWeight: tebal ? FontWeight.w700 : FontWeight.w600,
      color: cText,
      fontFeatures: angka ? _tabular : null,
    );
    final gayaSatuan = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: cMute);
    final field = TextField(
      controller: c,
      textAlign: TextAlign.right,
      cursorColor: _warna,
      keyboardType: angka ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      style: gaya,
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        hintText: hint,
        hintStyle: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w400, color: cMute),
      ),
      onChanged: (_) => _ubah(),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 14, color: cText)),
                if (ket != null) Text(ket, style: TextStyle(fontSize: 11.5, color: cMute)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 6,
            child: angka
                ? Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (prefix != null) ...[Text(prefix, style: gayaSatuan), const SizedBox(width: 4)],
                        Flexible(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 56),
                            child: IntrinsicWidth(child: field),
                          ),
                        ),
                        if (suffix != null) ...[const SizedBox(width: 4), Text(suffix, style: gayaSatuan)],
                      ],
                    ),
                  )
                : field,
          ),
        ],
      ),
    );
  }

  Widget _pil(String t, bool on, VoidCallback ketuk) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: ketuk,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: on ? _warna.withValues(alpha: 0.14) : cSurface2,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: on ? _warna : Colors.transparent, width: 1.2),
      ),
      child: Text(
        t,
        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: on ? _warna : cText),
      ),
    ),
  );

  /// Segmented control ala iOS (sampai 3 pilihan); lebih dari itu jadi deretan pil.
  Widget _segmen(List<String> opsi, String aktif, String Function(String) label, void Function(String) pilih) {
    if (opsi.length > 3) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final k in opsi) _pil(label(k), aktif == k, () => pilih(k))],
      );
    }
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(11)),
      child: Row(
        children: [
          for (final k in opsi)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => pilih(k),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: aktif == k ? cSurface : Colors.transparent,
                    borderRadius: BorderRadius.circular(8.5),
                    boxShadow: aktif == k
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.10),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    label(k),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: aktif == k ? _warna : cSub,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Baris tabel: label (+ keterangan) di kiri, nilai rata kanan di kolom yang sejajar.
  Widget _baris(String label, String nilai, {String? ket, String? sub, bool tebal = false, Color? warna}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
                  color: tebal ? cText : cSub,
                ),
              ),
              if (ket != null && ket.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(ket, style: TextStyle(fontSize: 12, color: cMute)),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 96),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                nilai,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: tebal ? FontWeight.w800 : FontWeight.w600,
                  color: warna ?? cText,
                  fontFeatures: _tabular,
                ),
              ),
              if (sub != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub, style: TextStyle(fontSize: 11.5, color: cMute)),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  /// Satu kelompok potongan: judul + subtotal, lalu baris-barisnya (kolom nilai sejajar).
  Widget _kartuRincian(String judul, List<_Gab> baris, {double? omset}) {
    final sub = baris.fold<double>(0, (a, x) => a + x.amount);
    return _grup([
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                judul,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: cText),
              ),
            ),
            Text(
              '− ${cmpRp(sub)}',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: cText, fontFeatures: _tabular),
            ),
          ],
        ),
      ),
      for (final x in baris)
        if (x.kecuali.isNotEmpty && x.amount < 0.5)
          _baris(
            x.label,
            'Dikecualikan',
            ket: 'Jenis produk ${x.kecuali.join(', ')} dikecualikan dari biaya pre-order Shopee, tidak dipotong.',
          )
        else
          _baris(
            x.label,
            '− ${cmpRp(x.amount)}',
            ket: x.kecuali.isEmpty ? x.note : 'Tidak dipotong untuk: ${x.kecuali.join(', ')}. ${x.note ?? ''}'.trim(),
            sub: (omset != null && omset > 0) ? '${_pct(x.amount / omset * 100)}% omset' : null,
          ),
    ]);
  }

  Widget _pilAdmin(String pct) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: _warna.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
    child: Text(pct, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: _warna)),
  );

  /// Daftar produk digeser ke samping (bukan menumpuk ke bawah). Tanda > / < muncul
  /// hanya bila masih ada produk di sisi itu, dan hilang sendiri di ujung.
  Widget _rakProdukWidget() => _susunBawah
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (var n = 0; n < _items.length; n++) KeyedSubtree(key: ObjectKey(_items[n]), child: _kartuItem(n))],
        )
      : _rakProdukGeser();

  Widget _rakProdukGeser() => LayoutBuilder(
    builder: (context, c) {
      final lebar = (c.maxWidth - 44).clamp(250.0, 420.0).toDouble();
      return _RakGeser(
        controller: _rakProduk,
        gap: 10,
        langkah: lebar + 10,
        seretMouse: true,
        children: [
          for (var n = 0; n < _items.length; n++)
            SizedBox(key: ObjectKey(_items[n]), width: lebar, child: _kartuItem(n)),
        ],
      );
    },
  );

  /// Pilihan susunan daftar produk: geser ke samping atau turun ke bawah.
  Widget _pilihSusunan() {
    Widget tombol(bool bawah, IconData ikon, String teks) {
      final aktif = _susunBawah == bawah;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _ubah(() => _produkBawah = bawah),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: aktif ? cSurface : Colors.transparent,
              borderRadius: BorderRadius.circular(8.5),
              boxShadow: aktif
                  ? [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 4, offset: const Offset(0, 1))]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(ikon, size: 16, color: aktif ? _warna : cSub),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    teks,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: aktif ? _warna : cSub),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(11)),
        child: Row(
          children: [
            tombol(false, CupertinoIcons.arrow_left_right, 'Geser samping'),
            tombol(true, CupertinoIcons.arrow_up_down, 'Susun ke bawah'),
          ],
        ),
      ),
    );
  }

  void _tambahProduk() {
    _ubah(() => _items.add(_Item()));
    // Setelah tampil, geser otomatis ke produk yang baru ditambah.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_rakProduk.hasClients) return;
      _rakProduk.animateTo(
        _rakProduk.position.maxScrollExtent,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    });
  }

  // -------------------------------------------------------------- input
  List<Widget> _bagianInput() {
    return [
      ..._bagianStatus(),
      _judul(
        'Produk dalam paket',
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(color: _warna.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
          child: Text(
            '${_items.length} produk',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _warna),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(
          'Produk Utama dan Produk Tambahan, masing-masing punya kategori sendiri.',
          style: TextStyle(fontSize: 12.5, height: 1.35, color: cMute),
        ),
      ),
      _pilihSusunan(),
      _rakProdukWidget(),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: _warna,
            minimumSize: const Size.fromHeight(48),
            side: BorderSide(color: _warna.withValues(alpha: 0.45), width: 1.2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _tambahProduk,
          icon: const Icon(CupertinoIcons.plus_circle_fill, size: 20),
          label: const Text('Tambah produk', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
      _judul('Harga paket'),
      _kartu([
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: _KotakIsi(
                controller: _hargaPaket,
                label: 'Harga jual paket',
                prefix: 'Rp',
                hint: '0',
                tebal: true,
                warna: _warna,
                onChanged: _ubah,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: _KotakIsi(
                controller: _beratPaket,
                label: 'Berat paket',
                ket: _gram(_beratPaket.text) == null
                    ? 'gr atau kg'
                    : '= ${rpGroup(_gram(_beratPaket.text)!.round().toString())} gram',
                angka: false,
                tebal: true,
                hint: '500 gr',
                warna: _warna,
                garis: _warna.withValues(alpha: 0.30),
                onChanged: _ubah,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _KotakIsi(
                controller: _extra,
                label: 'Biaya tambahan',
                ket: 'Packing, dus, dll.',
                prefix: 'Rp',
                hint: '0',
                warna: _warna,
                onChanged: _ubah,
              ),
            ),
            if (_m.punyaAff) ...[
              const SizedBox(width: 10),
              Expanded(
                child: _KotakIsi(
                  controller: _aff,
                  label: 'Komisi affiliasi',
                  ket: 'Dari harga jual',
                  suffix: '%',
                  hint: '0',
                  warna: _warna,
                  onChanged: _ubah,
                ),
              ),
            ],
          ],
        ),
        if (_id == 'shopee') ..._blokUkuran(),
      ]),
      ..._bagianSaranCepat(),
    ];
  }

  /// Ukuran paket (Shopee): deteksi otomatis Biasa / Khusus dari berat paket;
  /// dimensi (panjang × lebar × tinggi) disembunyikan di "Tingkat lanjut".
  List<Widget> _blokUkuran() {
    final u = _ukuran();
    final manual = _ukuranManual != null;
    final tone = u.khusus ? _oranyeTeks : _untungWarna;
    final warnaUkuran = u.khusus ? _oranye : _hijauTua;
    final adaDimensi = _pjg.text.trim().isNotEmpty || _lbr.text.trim().isNotEmpty || _tgg.text.trim().isNotEmpty;
    final buka = _ukuranLanjut || adaDimensi;
    final pj = _cm(_pjg.text), lb = _cm(_lbr.text), tg = _cm(_tgg.text);
    final volume = (pj != null && lb != null && tg != null && pj > 0 && lb > 0 && tg > 0) ? pj * lb * tg : null;

    // Pilihan ukuran: tombol terpilih berisi warna penuh supaya jelas mana yang aktif.
    Widget tombol(String kode, String teks, Color warna) {
      final aktif = (_ukuranManual ?? 'otomatis') == kode;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _ubah(() => _ukuranManual = kode == 'otomatis' ? null : kode),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: aktif ? warna : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              boxShadow: aktif
                  ? [BoxShadow(color: warna.withValues(alpha: 0.35), blurRadius: 6, offset: const Offset(0, 2))]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    teks,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: aktif ? Colors.white : cSub),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Kartu hasil: ukuran yang dipakai mesin sekarang, dan alasannya.
    Widget hasil() {
      if (!u.ada) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(12)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'Ukuran belum ditentukan. Isi Berat paket, atau pilih Biasa / Khusus di atas. '
                  'Sementara dihitung Ukuran Biasa.',
                  style: TextStyle(fontSize: 12.5, height: 1.35, color: cSub),
                ),
              ),
            ],
          ),
        );
      }
      final sumber = manual
          ? 'Dipilih manual'
          : (u.berat == null ? 'Otomatis dari dimensi' : 'Otomatis dari berat ${_fmtBerat(u.berat!)}');
      final detail = manual
          ? 'Berat dan dimensi tidak dipakai untuk menentukan ukuran.'
          : (u.khusus ? '${u.alasan.join(' · ')}.' : 'Memenuhi semua syarat Ukuran Biasa.');
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Color.alphaBlend(warnaUkuran.withValues(alpha: isDark ? 0.16 : 0.09), cSurface),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: warnaUkuran.withValues(alpha: 0.5), width: 1.2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    u.khusus ? 'Ukuran Khusus' : 'Ukuran Biasa',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: tone),
                  ),
                  const SizedBox(height: 1),
                  Text(sumber, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cText)),
                  const SizedBox(height: 4),
                  Text(detail, style: TextStyle(fontSize: 12, height: 1.35, color: cSub)),
                  const SizedBox(height: 4),
                  Text(
                    'Tarif Gratis Ongkir XTRA memakai ukuran ${u.khusus ? 'Khusus' : 'Biasa'}.',
                    style: TextStyle(fontSize: 12, height: 1.35, color: cSub),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    Widget sisi(TextEditingController c, String label) => Expanded(
      child: _KotakIsi(
        controller: c,
        label: label,
        suffix: 'cm',
        hint: '0',
        warna: _warna,
        latar: cSurface,
        garis: cLine,
        onChanged: _ubah,
      ),
    );

    Widget aturan(Color warna, String judul, String isi) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Container(width: 8, height: 8, decoration: BoxDecoration(color: warna, shape: BoxShape.circle)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '$judul  ', style: TextStyle(fontWeight: FontWeight.w700, color: cText)),
                  TextSpan(text: isi),
                ],
              ),
              style: TextStyle(fontSize: 12, height: 1.35, color: cSub),
            ),
          ),
        ],
      ),
    );

    // Baris gaya daftar iOS: judul kiri, ringkasan + tanda panah kanan.
    Widget barisIos({
      required String judul,
      required String nilai,
      required bool terbuka,
      required VoidCallback onTap,
    }) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            Expanded(
              child: Text(judul, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: cText)),
            ),
            Flexible(
              child: Text(
                nilai,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: cMute),
              ),
            ),
            const SizedBox(width: 6),
            Icon(terbuka ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down, size: 14, color: cMute),
          ],
        ),
      ),
    );

    return [
      const SizedBox(height: 14),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(14)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ukuran Gratis Ongkir XTRA',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: cText),
            ),
            const SizedBox(height: 3),
            Text(
              'Biarkan Otomatis (dari berat), atau pilih langsung kalau malas isi berat.',
              style: TextStyle(fontSize: 12, height: 1.35, color: cSub),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  tombol('otomatis', 'Otomatis', _warna),
                  const SizedBox(width: 3),
                  tombol('biasa', 'Biasa', _hijauTua),
                  const SizedBox(width: 3),
                  tombol('khusus', 'Khusus', _oranye),
                ],
              ),
            ),
            const SizedBox(height: 10),
            hasil(),
            const SizedBox(height: 10),
            barisIos(
              judul: 'Dimensi paket',
              nilai: manual
                  ? 'Tidak dipakai'
                  : (volume != null
                        ? '${_pct(pj!, 1)} × ${_pct(lb!, 1)} × ${_pct(tg!, 1)} cm'
                        : (adaDimensi ? 'Belum lengkap' : 'Opsional')),
              terbuka: buka,
              onTap: () => _ubah(() => _ukuranLanjut = !buka),
            ),
            if (buka) ...[
              const SizedBox(height: 10),
              Opacity(
                opacity: manual ? 0.45 : 1,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [sisi(_pjg, 'Panjang'), const SizedBox(width: 8), sisi(_lbr, 'Lebar'), const SizedBox(width: 8), sisi(_tgg, 'Tinggi')],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      manual
                          ? 'Ukuran dipilih manual, dimensi tidak dipakai.'
                          : (volume == null
                                ? 'Ketuk kotak untuk mengisi atau mengubah. Ukuran paket setelah dikemas.'
                                : 'Volume ${rpGroup(volume.round().toString())} cm³ · ketuk kotak untuk mengubah.'),
                      style: TextStyle(fontSize: 11.5, height: 1.35, color: cSub),
                    ),
                  ),
                  if (adaDimensi)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _ubah(() {
                        _pjg.clear();
                        _lbr.clear();
                        _tgg.clear();
                      }),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
                        child: Text(
                          'Kosongkan',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _merah),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            barisIos(
              judul: 'Aturan ukuran Shopee',
              nilai: '',
              terbuka: _aturanUkuran,
              onTap: () => _ubah(() => _aturanUkuran = !_aturanUkuran),
            ),
            if (_aturanUkuran)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Column(
                  children: [
                    aturan(_hijauTua, 'Biasa', 'berat di bawah 5 kg, tiap sisi di bawah 60 cm, dan volume di bawah 20.000 cm³.'),
                    aturan(_oranye, 'Khusus', 'berat 5 kg atau lebih, salah satu sisi 60 cm atau lebih, atau volume 20.000 cm³ atau lebih.'),
                  ],
                ),
              ),
          ],
        ),
      ),
    ];
  }

  /// Saran diskon tampil otomatis dari kategori tiap produk dalam paket (dirata-rata sesuai modal).
  /// Aturannya ada di coret_saran.dart, dipakai bersama kalkulator satuan.
  SaranCoret? _saranDiskonCoret() => saranCoretGabungan(
        _items.map((it) => (label: it.kat?.label, bobot: it.modalTotal)),
      );

  /// Diskon yang berlaku di mode diskon: hasil geser manual, atau saran otomatis.
  double get _diskonEfektif => _coretManual ? _coretDiskon : (_saranDiskonCoret()?.pct ?? 0);

  /// Harga coret (markup) dari diskon % (geser / saran) atau harga coret yang diisi, relatif ke harga jual paket.
  ({double? coret, double? diskon, String? pesan}) _hitungCoret() {
    final sell = _angka(_hargaPaket.text);
    final v = _coretPakaiDiskon ? _diskonEfektif : (_angka(_coretIn.text) ?? 0);
    if (v <= 0) return (coret: null, diskon: null, pesan: null);
    if (sell == null || sell <= 0) {
      return (coret: null, diskon: null, pesan: 'Isi harga jual paket dulu.');
    }
    if (_coretPakaiDiskon) {
      final c = (sell / (1 - min(v, kCoretMaks) / 100) / 100).ceil() * 100.0;
      return (coret: c, diskon: (1 - sell / c) * 100, pesan: null);
    }
    if (v <= sell) {
      return (coret: null, diskon: null, pesan: 'Harga coret harus lebih tinggi dari harga jual paket.');
    }
    return (coret: v, diskon: (1 - sell / v) * 100, pesan: null);
  }

  /// Harga coret: pasang harga tampil lebih tinggi supaya harga jual paket terlihat sebagai diskon.
  List<Widget> _bagianCoret() {
    final sell = _angka(_hargaPaket.text);
    final cr = _hitungCoret();
    final saran = _saranDiskonCoret();
    final efektif = _diskonEfektif;

    // Peringatan kalau diskon di luar kisaran wajar kategori.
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
            Icon(CupertinoIcons.info_circle, size: 15, color: _oranye),
            const SizedBox(width: 6),
            Expanded(child: Text(teks, style: TextStyle(fontSize: 11.5, height: 1.35, color: _oranye))),
          ],
        ),
      );
    }

    Widget isiPratinjau() {
      if (cr.coret != null && cr.diskon != null && sell != null) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: _warna.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tampilan di ${_m.nama}', style: TextStyle(fontSize: 11.5, color: cMute)),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        cmpRp(sell),
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _warna, fontFeatures: _tabular),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    cmpRp(cr.coret!),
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
                    decoration: BoxDecoration(color: _warna, borderRadius: BorderRadius.circular(5)),
                    child: Text(
                      '-${_pct(cr.diskon!, 0)}%',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Pembeli membayar ${cmpRp(sell)}. Biaya platform tetap dihitung dari harga jual paket, bukan dari harga coret.',
                style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute),
              ),
            ],
          ),
        );
      }
      return Text(
        cr.pesan ??
            (_coretPakaiDiskon
                ? 'Diskon 0% berarti tanpa harga coret. Geser untuk memasang diskon tampil.'
                : 'Isi harga coret yang ingin dipasang, diskon dihitung otomatis dari harga jual paket.'),
        style: TextStyle(fontSize: 12, height: 1.35, color: cr.pesan != null ? _oranye : cMute),
      );
    }

    Widget kotakSaran() {
      final dipakai = !_coretManual || (saran != null && efektif == saran.pct);
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        decoration: BoxDecoration(
          color: cSurface2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: saran == null
            ? Text(
                'Pilih kategori produk dulu, nanti saran diskon yang menarik pembeli muncul otomatis. '
                'Sementara itu kamu bisa geser sendiri.',
                style: TextStyle(fontSize: 12, height: 1.35, color: cMute),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(CupertinoIcons.sparkles, size: 18, color: _warna),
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
                      decoration: BoxDecoration(
                        color: _warna.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'Dipakai',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _warna),
                      ),
                    )
                  else
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: _warna,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _ubah(() => _coretManual = false),
                      child: const Text('Pakai saran', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
      );
    }

    return [
      _judul('Harga coret (markup diskon)'),
      _kartu([
        Text(
          'Pasang harga coret lebih tinggi supaya harga jual paket tampil sebagai diskon. '
          'Diskon disarankan otomatis sesuai kategori; kalau kurang pas, geser sendiri.',
          style: TextStyle(fontSize: 12.5, height: 1.35, color: cMute),
        ),
        const SizedBox(height: 12),
        _segmen(
          const ['diskon', 'harga'],
          _coretPakaiDiskon ? 'diskon' : 'harga',
          (k) => k == 'diskon' ? 'Geser diskon %' : 'Isi harga coret',
          (k) => _ubah(() {
            _coretPakaiDiskon = k == 'diskon';
            _coretIn.clear();
          }),
        ),
        const SizedBox(height: 14),
        if (_coretPakaiDiskon) ...[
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
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _warna, fontFeatures: _tabular),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: _warna,
              inactiveTrackColor: cMute.withValues(alpha: 0.28),
              thumbColor: _warna,
              overlayColor: _warna.withValues(alpha: 0.12),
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
                _coretManual = true;
                _coretDiskon = v.roundToDouble();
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
                    Icon(CupertinoIcons.arrowtriangle_up_fill, size: 13, color: _warna),
                    Text(
                      'saran ${saran.pct.round()}%',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _warna),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          kotakSaran(),
        ] else
          _KotakIsi(
            controller: _coretIn,
            label: 'Harga coret',
            prefix: 'Rp',
            hint: '0',
            warna: _warna,
            onChanged: _ubah,
          ),
        const SizedBox(height: 12),
        isiPratinjau(),
        if (catatanWajar() != null) catatanWajar()!,
      ]),
    ];
  }

  /// Status toko di paling atas: menentukan tarif admin tiap kategori.
  List<Widget> _bagianStatus() {
    final kode = _m.statusKode;
    if (kode.length < 2) return const [];
    final aktif = _set.status.isEmpty ? kode.first : _set.status;
    return [
      _judul('Status toko'),
      _kartu([
        _segmen([...kode], aktif, _labelStatus, (k) => _ubah(() => _set.status = k)),
        const SizedBox(height: 10),
        Text(
          'Status toko menentukan tarif biaya admin tiap kategori.',
          style: TextStyle(fontSize: 12, color: cMute),
        ),
      ]),
    ];
  }


  // ------------------------------------------------ biaya tambahan kustom
  String _ringkasKustom(_BiayaKustom f) {
    if (!f.persen) return cmpRp(f.nilai);
    final p = '${_pct(f.nilai, 2)}%';
    return f.maks == null ? p : '$p • maks ${cmpRp(f.maks!)}';
  }

  Widget _bagianKustom() {
    final seller = _kustomSeller;
    final tone = seller ? _warna : _oranye;
    final sell = _angka(_hargaPaket.text) ?? 0;
    final daftar = [for (final f in _kustom) if (f.seller == seller) f];

    Widget item(_BiayaKustom f) {
      final amt = f.dari(sell);
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: f.aktif ? tone.withValues(alpha: 0.08) : cSurface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: f.aktif ? tone.withValues(alpha: 0.55) : Colors.transparent),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _ubah(() => f.aktif = !f.aktif),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
              child: Row(
                children: [
                  Icon(
                    f.aktif ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                    size: 20,
                    color: f.aktif ? tone : cMute,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.nama,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cText),
                          ),
                          Text(
                            _ringkasKustom(f),
                            style: TextStyle(fontSize: 11.5, color: f.aktif ? tone : cSub),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (f.aktif && amt > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 2),
                      child: Text(
                        '-${cmpRp(amt)}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tone),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Ubah',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: Icon(CupertinoIcons.pencil, size: 16, color: cSub),
                    onPressed: () => _editKustom(f: f),
                  ),
                  IconButton(
                    tooltip: 'Hapus',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: Icon(CupertinoIcons.trash, size: 16, color: cSub),
                    onPressed: () => _ubah(() => _kustom.removeWhere((e) => e.id == f.id)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _segmen(
          const ['platform', 'seller'],
          seller ? 'seller' : 'platform',
          (k) => k == 'seller' ? 'Biaya seller' : 'Biaya platform',
          (k) => _ubah(() => _kustomSeller = k == 'seller'),
        ),
        Container(
          margin: const EdgeInsets.only(top: 8, bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: seller ? 'Biaya seller · ' : 'Biaya platform · ',
                  style: TextStyle(fontWeight: FontWeight.w700, color: tone),
                ),
                TextSpan(
                  text: seller
                      ? 'Voucher toko, subsidi, atau diskon dari seller. Dikurangkan dari laba satu kali per paket.'
                      : 'Biaya dari platform di luar daftar standar. Masuk ke potongan platform satu kali per paket.',
                ),
              ],
            ),
            style: TextStyle(fontSize: 11.5, height: 1.35, color: cSub),
          ),
        ),
        for (final f in daftar) item(f),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _editKustom(),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: tone.withValues(alpha: 0.45)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.plus_circle, size: 16, color: tone),
                const SizedBox(width: 6),
                Text(
                  'Tambah biaya ${seller ? 'seller' : 'platform'}',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tone),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _editKustom({_BiayaKustom? f}) async {
    final res = await showDialog<_BiayaKustom>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _FormBiayaKustom(
        seller: f?.seller ?? _kustomSeller,
        sell: _angka(_hargaPaket.text) ?? 0,
        fee: f,
        warna: _warna,
      ),
    );
    if (res == null || !mounted) return;
    _ubah(() {
      final i = _kustom.indexWhere((e) => e.id == res.id);
      if (i >= 0) {
        _kustom[i] = res;
      } else {
        _kustom.add(res);
      }
      _kustomSeller = res.seller;
    });
  }

  Widget _kartuItem(int n) {
    final it = _items[n];
    final modalSatuan = _angka(it.modal.text) ?? 0;
    final nt = _netralProduk(n);
    final tint = cText; // aksen netral (putih di dark, hitam di light)
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: nt.kartu,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: nt.garis, width: 1.2),
          boxShadow: const [BoxShadow(color: Color(0x0A000000), blurRadius: 10, offset: Offset(0, 2))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
                  child: Text(
                    '${n + 1}',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: isDark ? Colors.black : Colors.white),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _labelProduk(n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: tint),
                  ),
                ),
                if (n < 2)
                  Tooltip(
                    message: 'Produk wajib (minimal 2)',
                    child: Icon(CupertinoIcons.lock, size: 18, color: cMute),
                  )
                else
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _ubah(() => _items.removeAt(n).dispose()),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(CupertinoIcons.trash, size: 21, color: _merah),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _kotakKategori(it, tint, nt.kotak),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _KotakIsi(
                    controller: it.modal,
                    label: 'Modal / pcs',
                    prefix: 'Rp',
                    hint: '0',
                    warna: tint,
                    latar: nt.kotak,
                    onChanged: _ubah,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _KotakIsi(
                    controller: it.harga,
                    label: 'Harga normal / pcs',
                    ket: 'Untuk hitung diskon',
                    prefix: 'Rp',
                    hint: '0',
                    warna: tint,
                    latar: nt.kotak,
                    onChanged: _ubah,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _KotakIsi(
              controller: it.lain,
              label: 'Biaya lainnya',
              ket: 'Khusus produk ini',
              prefix: 'Rp',
              hint: '0',
              warna: tint,
              latar: nt.kotak,
              onChanged: _ubah,
            ),
            if (modalSatuan > 0) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: nt.kotak,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Modal produk',
                        style: TextStyle(fontSize: 12.5, color: cSub),
                      ),
                    ),
                    Text(
                      cmpRp(it.modalTotal),
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: cText, fontFeatures: _tabular),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Kotak kategori + biaya admin kategori tersebut (mis. Kaos Kaki → 5%).
  Widget _kotakKategori(_Item it, Color tint, [Color? latar]) {
    final adm = _adminKategori(it);
    final kosong = it.kat == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text('Kategori', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cSub)),
        ),
        Material(
          color: latar ?? cSurface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _pilihKategori(it),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: kosong ? tint.withValues(alpha: 0.6) : Colors.transparent, width: 1.2),
              ),
              child: Row(
                children: [
                  Icon(CupertinoIcons.search, size: 20, color: kosong ? tint : cMute),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          it.kat?.label ?? 'Pilih kategori (cari)',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.3,
                            fontWeight: FontWeight.w600,
                            color: kosong ? tint : cText,
                          ),
                        ),
                        if (it.kat != null && _produkKecualiPreOrder.contains(_items.indexOf(it)))
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              children: [
                                Icon(CupertinoIcons.info_circle_fill, size: 14, color: _oranyeTeks),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    'Dikecualikan dari biaya pre-order',
                                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _oranyeTeks),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (adm != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              children: [
                                _pilAdmin(adm.pct),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    adm.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: cMute),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_right, size: 17, color: cMute),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Saran harga cepat: geser ke samping, ketuk untuk memakai harga bertingkat (Impas … Eksklusif).
  List<Widget> _bagianSaranCepat() {
    final sell = _angka(_hargaPaket.text);
    final siap = _items.every((i) => i.kat != null);
    return [
      _judul('Saran harga cepat'),
      _kartu([
        if (!siap)
          Text(
            'Pilih kategori tiap produk dulu untuk melihat saran harga.',
            style: TextStyle(fontSize: 12.5, color: cMute),
          )
        else ...[
          _RakGeser(
            gap: 8,
            langkah: 224,
            tinggiSama: false,
            seretMouse: true,
            children: [
              for (final t in _daftarTingkat) SizedBox(width: 108, child: _chipSaran(t, sell)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Margin dihitung dari harga jual paket, setelah potongan platform dan biaya tambahan. Ketuk untuk memakai harganya. Geser ke samping untuk margin yang lebih tinggi.',
            style: TextStyle(fontSize: 12, color: cMute),
          ),
        ],
      ]),
    ];
  }

  Widget _chipSaran(_Tingkat t, double? sell) {
    final p = _saran(t.margin);
    final aktif = p != null && sell != null && (sell - p).abs() < 1;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: p == null ? null : () => _ubah(() => _hargaPaket.text = p.round().toString()),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: t.warna.withValues(alpha: aktif ? 0.18 : 0.09),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: aktif ? t.warna : Colors.transparent, width: 1.4),
        ),
        child: Column(
          children: [
            Text(t.nama, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: t.warna)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                p == null ? '—' : cmpRp(p),
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: cText, fontFeatures: _tabular),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              t.margin == 0 ? 'balik modal' : 'margin ${_pct(t.margin)}%',
              style: TextStyle(fontSize: 11, color: cMute),
            ),
          ],
        ),
      ),
    );
  }

  /// Peringatan: pre-order aktif, tapi sebagian / semua produk berkategori yang dikecualikan.
  Widget _bannerPreOrder(List<int> kec) {
    final semua = kec.length == _items.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(color: _oranye.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(CupertinoIcons.exclamationmark_circle_fill, size: 16, color: _oranye),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                semua
                    ? 'Pre-order aktif, tapi semua produk dalam paket termasuk jenis yang dikecualikan dari biaya '
                          'pre-order Shopee. Biayanya tidak dipotong dan tidak dihitung di Rincian Penghasilan.'
                    : 'Pre-order aktif, tapi ${_namaKecuali(kec)} termasuk jenis yang dikecualikan dari biaya '
                          'pre-order Shopee. Biaya hanya dipotong dari produk lainnya.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: isDark ? Colors.orange.shade200 : const Color(0xFF7A4A12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _bagianProgram() {
    final out = <Widget>[];
    final programs = _m.program;
    if (programs.isNotEmpty) {
      out.add(_judul('Program & biaya opsional'));
      final kecPo = _produkKecualiPreOrder;
      if (_set.program.contains('preorder') && kecPo.isNotEmpty) out.add(_bannerPreOrder(kecPo));
      out.add(_gridProgram(programs));
      out.add(_ringkasProgram());
    }

    final catatan = _m.catatanProgram;
    if (catatan != null) {
      out.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('Catatan ${_m.nama}: ${_catatanBersih(catatan)}', style: TextStyle(fontSize: 12, color: cMute)),
        ),
      );
    }

    // Biaya tambahan buatan sendiri (platform / seller): tepat di bawah program & biaya opsional.
    out.add(_judul('Biaya tambahan lainnya'));
    out.add(_kartu([_bagianKustom()]));

    // Pilihan tambahan bergantung program (mis. ukuran, tenor, ongkir).
    final daftar = _m.opsi(_set);
    final baris = <Widget>[];
    for (var n = 0; n < daftar.length; n++) {
      final o = daftar[n];
      if (o.pilihan.isEmpty) continue;
      if (o.hanyaJika != null && !_set.program.contains(o.hanyaJika)) continue;
      final dipilih = _set.pilih[o.kode];
      final aktif = dipilih != null && o.pilihan.contains(dipilih) ? dipilih : o.pilihan.first;
      baris.add(
        Padding(
          padding: EdgeInsets.only(top: baris.isEmpty ? 0 : 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(o.judul, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cText)),
              const SizedBox(height: 8),
              _segmen(
                [...o.pilihan],
                aktif,
                (s) => s,
                (x) => _ubah(() {
                  _set.pilih[o.kode] = x;
                  for (var k = n + 1; k < daftar.length; k++) {
                    _set.pilih.remove(daftar[k].kode);
                  }
                }),
              ),
            ],
          ),
        ),
      );
    }
    if (baris.isNotEmpty) {
      out.add(_judul('Pilihan tambahan'));
      out.add(_kartu(baris));
    }
    return out;
  }

  /// Program & biaya opsional: grid 2 kolom, tiap program satu kotak dengan toggle iOS.
  /// Catatan dari mesin disesuaikan dengan layar ini: berat dibaca dari kolom Berat paket,
  /// dan dimensi sudah bisa diisi di Tingkat lanjut.
  String _catatanBersih(String t) => t
      .replaceAll(RegExp(r'Dimensi \([^)]*\) belum dibaca;\s*'), 'Dimensi paket bisa diisi di Tingkat lanjut (kartu Harga paket); ')
      .replaceAll('kolom berat', 'kolom Berat paket');

  Widget _gridProgram(List<BulkProgram> semua) {
    final baris = <Widget>[];
    for (var i = 0; i < semua.length; i += 2) {
      final kanan = i + 1 < semua.length ? semua[i + 1] : null;
      baris.add(
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _kotakProgram(semua[i], semua)),
                const SizedBox(width: 10),
                Expanded(child: kanan == null ? const SizedBox.shrink() : _kotakProgram(kanan, semua)),
              ],
            ),
          ),
        ),
      );
    }
    return Column(children: baris);
  }

  // ------------------------------------------- biaya program: tampil langsung
  /// Hitung paket dengan himpunan program [program]; pengaturan asli dipulihkan sesudahnya.
  _Hasil? _hasilDengan(Set<String> program, double sell) {
    final awal = {..._set.program};
    try {
      _set.program
        ..clear()
        ..addAll(program);
      return _jalankan(sell).hasil;
    } catch (_) {
      return null;
    } finally {
      _set.program
        ..clear()
        ..addAll(awal);
    }
  }

  final Map<String, _DampakProgram?> _dampakCache = {};
  String? _sigDampak;

  /// Kosongkan cache biaya program bila ada isian yang berubah.
  void _segarkanDampak() {
    final sig = '${_sigInput()}|${_hargaPaket.text}';
    if (sig != _sigDampak) {
      _sigDampak = sig;
      _dampakCache.clear();
    }
  }

  /// Biaya satu program pada paket saat ini (null bila belum bisa dihitung:
  /// harga paket kosong atau ada produk tanpa kategori).
  _DampakProgram? _dampak(BulkProgram p, List<BulkProgram> semua) {
    final sell = _angka(_hargaPaket.text);
    if (sell == null || sell <= 0 || _items.any((i) => i.kat == null)) return null;
    _segarkanDampak();
    return _dampakCache.putIfAbsent('${p.kode}|${_set.program.contains(p.kode)}', () => _hitungDampak(p, semua, sell));
  }

  /// Selisih potongan platform: paket dengan program ini aktif dibanding tanpa program ini.
  /// Program pilih-salah-satu se-grup dimatikan di keduanya, jadi angkanya murni biaya program ini.
  _DampakProgram? _hitungDampak(BulkProgram p, List<BulkProgram> semua, double sell) {
    final serumpun = {
      for (final q in semua)
        if (p.grup != null && q.grup == p.grup) q.kode,
    };
    final dasar = {..._set.program}
      ..removeAll(serumpun)
      ..remove(p.kode);
    final mati = _hasilDengan(dasar, sell);
    final aktif = _hasilDengan({...dasar, p.kode}, sell);
    if (mati == null || aktif == null) return null;
    final jumlah = aktif.potongan - mati.potongan;

    final lama = {for (final r in mati.rincian) '${r.grup}|${r.label}': r};
    final baris = <_InfoBaris>[];
    final tarif = <({String nama, String? tag})>[];
    for (final r in aktif.rincian) {
      final prev = lama['${r.grup}|${r.label}'];
      final selisih = r.amount - (prev?.amount ?? 0);
      if (selisih.abs() < 0.5) continue;
      final perProduk = prev == null ? r.bagian.where((b) => !b.tetap).toList() : <_Bagian>[];
      if (perProduk.isNotEmpty) {
        for (final b in perProduk) {
          final tag = _tagDari(b.note);
          tarif.add((nama: b.nama.replaceFirst('Produk ', ''), tag: tag));
          baris.add(
            _InfoBaris('${r.label}\n${b.nama}', tag == null ? '-${_sp(b.amount)}' : '$tag · -${_sp(b.amount)}'),
          );
        }
      } else {
        tarif.add((nama: r.label, tag: _tagDari(r.note)));
        baris.add(_InfoBaris(r.label, '-${_sp(selisih)}'));
      }
    }
    if (baris.isNotEmpty) {
      baris
        ..add(_InfoBaris('Total potongan', '-${_sp(jumlah)}', tebal: true, warna: _rugiWarna))
        ..add(_InfoBaris('Porsi dari harga jual', '${_pct(jumlah / sell * 100, 2)}%'));
    }

    if (p.kode == 'preorder') {
      final kec = _produkKecualiPreOrder;
      if (kec.isNotEmpty) baris.add(_InfoBaris('Dikecualikan (tidak dipotong)', _namaKecuali(kec)));
    }

    // Tarif ringkas untuk tile: satu angka bila semua produk sama, jika beda disebut per produk.
    String? ringkas;
    if (tarif.isNotEmpty && tarif.every((t) => t.tag != null)) {
      final unik = {for (final t in tarif) t.tag!};
      ringkas = unik.length == 1 ? unik.first : {for (final t in tarif) '${t.nama} ${t.tag}'}.join(' · ');
    }
    return _DampakProgram(jumlah: jumlah, tarif: ringkas, baris: baris);
  }

  /// Kotak ringkas di bawah grid: total biaya semua program yang sedang aktif.
  Widget _ringkasProgram() {
    final sell = _angka(_hargaPaket.text);
    if (sell == null || sell <= 0 || _set.program.isEmpty || _items.any((i) => i.kat == null)) {
      return const SizedBox.shrink();
    }
    _segarkanDampak();
    final total = _dampakCache.putIfAbsent('TOTAL', () {
      final tanpa = _hasilDengan(<String>{}, sell);
      final dengan = _jalankan(sell).hasil;
      if (tanpa == null || dengan == null) return null;
      return _DampakProgram(jumlah: dengan.potongan - tanpa.potongan, tarif: null, baris: const []);
    });
    if (total == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: cSurface, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total biaya program aktif',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: cText),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_set.program.length} program · ${_pct(total.jumlah / sell * 100)}% dari harga jual',
                    style: TextStyle(fontSize: 12, color: cSub),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '-${cmpRp(total.jumlah)}',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: _rugiWarna, fontFeatures: _tabular),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kotakProgram(BulkProgram p, List<BulkProgram> semua) {
    final on = _set.program.contains(p.kode);
    final radio = p.grup != null;
    final tone = p.kode == 'pph22' ? _merah : _warna;
    final judul = p.label ?? _labelKode(p.kode);
    final ket = radio ? '${p.keterangan} (pilih salah satu)' : p.keterangan;
    final d = _dampak(p, semua);
    final sell = _angka(_hargaPaket.text) ?? 0;
    void ketuk() => _ubah(() {
      if (on) {
        _set.program.remove(p.kode);
      } else {
        if (p.grup != null) {
          for (final q in semua) {
            if (q.grup == p.grup) _set.program.remove(q.kode);
          }
        }
        _set.program.add(p.kode);
      }
    });

    // Isi tile: tarif + nominal yang dipotong (live), seperti tile di kalkulator satuan.
    Widget isi;
    if (d == null) {
      isi = Text(ket, style: TextStyle(fontSize: 11.5, height: 1.35, color: cMute));
    } else {
      final ada = d.jumlah >= 0.5;
      final tarif = d.tarif ?? (ada && sell > 0 ? '≈ ${_pct(d.jumlah / sell * 100)}% dari harga paket' : null);
      isi = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (tarif != null)
            Text(
              tarif,
              style: TextStyle(fontSize: 12, height: 1.3, fontWeight: FontWeight.w600, color: on ? tone : cSub),
            ),
          if (on)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        ada ? '-${cmpRp(d.jumlah)}' : 'Tidak menambah potongan',
                        style: TextStyle(
                          fontSize: ada ? 15 : 12,
                          fontWeight: ada ? FontWeight.w800 : FontWeight.w600,
                          color: ada ? tone : cSub,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ),
                  ),
                  if (ada && sell > 0) ...[
                    const SizedBox(width: 6),
                    Text('${_pct(d.jumlah / sell * 100)}%', style: TextStyle(fontSize: 11.5, color: cSub)),
                  ],
                ],
              ),
            )
          else if (ada)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                'bila aktif -${cmpRp(d.jumlah)}',
                style: TextStyle(fontSize: 11.5, color: cMute, fontFeatures: _tabular),
              ),
            ),
        ],
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: ketuk,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 11),
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(tone.withValues(alpha: isDark ? 0.16 : 0.07), cSurface) : cSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: on ? tone.withValues(alpha: 0.6) : cLine.withValues(alpha: 0.6), width: on ? 1.3 : 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: judul),
                          const TextSpan(text: ' '),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: _ikonInfo(
                              judul,
                              isi: ket,
                              baris: d?.baris ?? const [],
                              catatan: d == null
                                  ? null
                                  : 'Dihitung dari seluruh produk dalam paket pada harga jual saat ini, '
                                        'dengan batas maks per produk.',
                            ),
                          ),
                        ],
                      ),
                      style: TextStyle(fontSize: 13.5, height: 1.25, fontWeight: FontWeight.w700, color: cText),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Transform.scale(
                  scale: 0.85,
                  alignment: Alignment.topRight,
                  child: CupertinoSwitch(value: on, activeTrackColor: tone, onChanged: (_) => ketuk()),
                ),
              ],
            ),
            const SizedBox(height: 2),
            isi,
            if (p.kode == 'preorder' && _produkKecualiPreOrder.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _produkKecualiPreOrder.length == _items.length
                      ? 'Semua produk dikecualikan, tidak dipotong'
                      : 'Dikecualikan: ${_namaKecuali(_produkKecualiPreOrder)}',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _oranyeTeks),
                ),
              ),
            if (_id == 'shopee' && (p.kode == 'gratis_ongkir' || p.kode == 'promo_iklan') && _ukuran().ada)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Ukuran ${_ukuran().khusus ? 'Khusus' : 'Biasa'} (${_ukuranManual == null ? 'otomatis' : 'manual'})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: _ukuran().khusus ? _oranyeTeks : _untungWarna,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pilihKategori(_Item it) async {
    final hasil = await showDialog<BulkCat>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _DialogKategori(daftar: _m.kategori, warna: _warna),
    );
    if (hasil != null) _ubah(() => it.kat = hasil);
  }

  /// Harga paket untuk margin target (hasil di-cache, tidak dihitung ulang tiap ketikan).
  List<Widget> _bagianTarget() {
    final siap = _items.every((i) => i.kat != null);
    final tgt = _angka(_target.text);
    final valid = tgt != null && tgt > 0 && tgt < 90;
    final saran = (siap && valid) ? _saran(tgt) : null;
    final sekarang = _angka(_hargaPaket.text);
    final dipakai = saran != null && sekarang != null && (sekarang - saran).abs() < 1;

    Widget isiHasil() {
      if (!siap) {
        return Text('Pilih kategori tiap produk dulu.', style: TextStyle(fontSize: 13.5, color: cSub));
      }
      if (saran == null) {
        return Text(
          valid ? 'Margin ini tidak tercapai dengan tarif yang berlaku.' : 'Isi margin target antara 1 dan 89%.',
          style: TextStyle(fontSize: 13.5, color: cSub),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Jual paket di', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cSub)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    cmpRp(saran),
                    style: TextStyle(
                      fontSize: 28,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: cText,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _warna,
                  disabledBackgroundColor: _untungWarna.withValues(alpha: 0.18),
                  disabledForegroundColor: _untungWarna,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: dipakai ? null : () => _ubah(() => _hargaPaket.text = saran.round().toString()),
                child: Text(dipakai ? 'Dipakai' : 'Pakai', style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'untuk margin ${_pct(tgt!)}%',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cSub),
          ),
        ],
      );
    }

    return [
      _judul('Harga paket untuk margin target'),
      _kartu([
        _KotakIsi(
          controller: _target,
          label: 'Margin target',
          suffix: '%',
          hint: '10',
          warna: _warna,
          onChanged: _ubah,
        ),
        const SizedBox(height: 6),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 6,
            activeTrackColor: _warna,
            inactiveTrackColor: cMute.withValues(alpha: 0.28),
            thumbColor: _warna,
            overlayColor: _warna.withValues(alpha: 0.12),
            trackShape: const RoundedRectSliderTrackShape(),
            tickMarkShape: SliderTickMarkShape.noTickMark,
            showValueIndicator: ShowValueIndicator.never,
          ),
          child: Slider(
            value: (tgt ?? 0).clamp(1.0, 60.0).toDouble(),
            min: 1,
            max: 60,
            divisions: 59,
            onChanged: (v) => _ubah(() => _target.text = v.round().toString()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('1%', style: TextStyle(fontSize: 11, color: cMute)),
              Text('60%', style: TextStyle(fontSize: 11, color: cMute)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in const [5, 10, 20, 30, 40])
              _pil('$v%', tgt != null && tgt == v.toDouble(), () => _ubah(() => _target.text = '$v')),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(14)),
          child: isiHasil(),
        ),
      ]),
    ];
  }

  List<Widget> _peringatanWidget(_Hasil h) => [
    for (final w in h.peringatan)
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(CupertinoIcons.exclamationmark_triangle_fill, size: 18, color: _oranye),
            const SizedBox(width: 8),
            Expanded(child: Text(w, style: TextStyle(fontSize: 12.5, color: cSub))),
          ],
        ),
      ),
  ];

  // ---------------------------------------------------------------- hasil ringkas
  /// Satu baris di kartu "alur uang": label kiri, nilai kanan, kontras penuh (tidak samar).
  Widget _barisHasil(
    String label,
    String nilai, {
    String? sub,
    Color? warna,
    bool tebal = false,
    bool latar = false,
  }) => Container(
    color: latar ? cSurface2.withValues(alpha: isDark ? 0.55 : 0.7) : null,
    padding: EdgeInsets.symmetric(horizontal: 16, vertical: tebal ? 13 : 11),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: tebal ? 15 : 14.5,
                  fontWeight: tebal ? FontWeight.w700 : FontWeight.w500,
                  color: cText,
                ),
              ),
              if (sub != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub, style: TextStyle(fontSize: 12, color: cSub)),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          nilai,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: tebal ? 16 : 14.5,
            fontWeight: tebal ? FontWeight.w800 : FontWeight.w700,
            color: warna ?? cText,
            fontFeatures: _tabular,
          ),
        ),
      ],
    ),
  );

  /// Satu produk di "Kategori dipakai": nomor, kategori, porsi harga, dan tarif admin.
  Widget _barisProduk(int n, _Prod pr) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: cText, shape: BoxShape.circle),
          child: Text(
            '${n + 1}',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: isDark ? Colors.black : Colors.white),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pr.kategori,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, height: 1.3, fontWeight: FontWeight.w700, color: cText),
              ),
              const SizedBox(height: 3),
              Text(
                'Porsi harga ${cmpRp(pr.sell)}  ·  potongan ${cmpRp(pr.biaya)}',
                style: TextStyle(fontSize: 12, color: cSub, fontFeatures: _tabular),
              ),
            ],
          ),
        ),
        if (pr.admin != null) ...[
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _pilAdmin(pr.admin!.pct),
              const SizedBox(height: 3),
              Text('biaya admin', style: TextStyle(fontSize: 11, color: cSub)),
            ],
          ),
        ],
      ],
    ),
  );

  List<Widget> _bagianHasil() {
    final sell = _angka(_hargaPaket.text);
    final modal = _modalTotal;
    final out = <Widget>[_judul('Hasil paket')];

    if (sell == null || sell <= 0) {
      out.add(
        _kosong(
          CupertinoIcons.plus_slash_minus,
          'Isi produk (modal), harga jual paket, dan kategori untuk melihat hasilnya. '
          'Atau ketuk salah satu saran harga cepat. Belum tahu mulai dari mana? Tekan Contoh di kanan atas.',
        ),
      );
      return out;
    }

    final r = _jalankan(sell);
    final h = r.hasil;
    if (h == null) {
      final netral = r.pesan?.startsWith('Pilih kategori') ?? false;
      out.add(
        _kartu([
          Row(
            children: [
              Icon(CupertinoIcons.info_circle, size: 20, color: netral ? cMute : _rugiWarna),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  r.pesan ?? 'Tidak bisa dihitung.',
                  style: TextStyle(fontSize: 13.5, color: netral ? cSub : _rugiWarna),
                ),
              ),
            ],
          ),
        ]),
      );
      return out;
    }

    final st = _status(h);
    final ws = _warnaStatus(st);
    final normal = _hargaNormalTotal;
    final diskon = (normal != null && normal > 0) ? (1 - sell / normal) * 100 : null;
    final extra = _extraTotal(sell);
    final lain = max(0.0, h.dana - modal - extra - h.laba); // pajak / biaya lain di luar rincian
    final biayaLain = extra + lain;
    final cr = _hitungCoret();

    // ---- 1. Kartu utama: status, laba bersih, margin, dan ke mana uang pembeli pergi.
    final segmen = <({String nama, double nilai, Color warna})>[
      (nama: 'Modal', nilai: modal, warna: _biru),
      (nama: 'Potongan platform', nilai: h.potongan, warna: _oranye),
      (nama: 'Biaya lain', nilai: biayaLain, warna: _ungu),
      (nama: 'Laba', nilai: h.laba, warna: _untungWarna),
    ].where((s) => s.nilai >= 1).toList();
    final totalSegmen = segmen.fold<double>(0, (a, s) => a + s.nilai);

    out.add(
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Color.alphaBlend(ws.withValues(alpha: isDark ? 0.20 : 0.10), cSurface),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ws.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: ws, borderRadius: BorderRadius.circular(20)),
                  child: Text(
                    st,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.black : Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Laba bersih per paket',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cSub),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      cmpRp(h.laba),
                      style: TextStyle(
                        fontSize: 34,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: ws,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${h.margin.toStringAsFixed(1)}%',
                      style: TextStyle(fontSize: 24, height: 1.1, fontWeight: FontWeight.w800, color: ws),
                    ),
                    Text('margin', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cSub)),
                  ],
                ),
              ],
            ),
            if (segmen.isNotEmpty && totalSegmen > 0) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  height: 12,
                  child: Row(
                    children: [
                      for (var i = 0; i < segmen.length; i++)
                        Expanded(
                          flex: max(1, (segmen[i].nilai / totalSegmen * 1000).round()),
                          child: Container(
                            margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                            color: segmen[i].warna,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  for (final s in segmen)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(color: s.warna, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${s.nama} ${_pct(s.nilai / sell * 100)}%',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cSub),
                        ),
                      ],
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    // ---- 2. Alur uang: dari harga jual sampai laba bersih, urut dan mudah dibaca.
    out.add(const SizedBox(height: 12));
    out.add(
      _grup([
        _barisHasil('Harga jual paket', cmpRp(sell), tebal: true),
        _barisHasil(
          'Potongan platform',
          '− ${cmpRp(h.potongan)}',
          warna: _rugiWarna,
          sub: '${_pct(h.potongan / sell * 100)}% dari harga jual',
        ),
        _barisHasil('Dana diterima', cmpRp(h.dana), tebal: true, latar: true),
        _barisHasil('Modal paket', '− ${cmpRp(modal)}', warna: _rugiWarna),
        if (extra > 0) _barisHasil('Biaya lainnya', '− ${cmpRp(extra)}', warna: _rugiWarna),
        if (lain >= 1) _barisHasil('Pajak & biaya lain', '− ${cmpRp(lain)}', warna: _rugiWarna),
        _barisHasil(
          'Laba bersih',
          cmpRp(h.laba),
          tebal: true,
          latar: true,
          warna: h.laba < 0 ? _rugiWarna : _untungWarna,
          sub: 'Margin ${h.margin.toStringAsFixed(1)}% dari harga jual',
        ),
      ]),
    );

    // ---- 3. Harga tampil & diskon bundling (hanya bila ada datanya).
    if (cr.coret != null || normal != null) {
      out.add(_judul('Harga tampil & diskon'));
      out.add(
        _grup([
          if (cr.coret != null && cr.diskon != null)
            _barisHasil(
              'Harga coret (tampil)',
              cmpRp(cr.coret!),
              sub: 'Tampil diskon -${_pct(cr.diskon!, 0)}%',
            ),
          if (normal != null) _barisHasil('Harga normal (tanpa bundling)', cmpRp(normal)),
          if (diskon != null)
            _barisHasil(
              diskon >= 0 ? 'Diskon bundling' : 'Harga paket lebih mahal',
              '${diskon.abs().toStringAsFixed(1)}%',
              warna: diskon >= 0 ? _untungWarna : _rugiWarna,
            ),
        ]),
      );
    }

    // ---- 4. Kategori dipakai: satu baris per produk.
    out.add(_judul('Kategori dipakai'));
    out.add(_grup([for (var n = 0; n < h.produk.length; n++) _barisProduk(n, h.produk[n])]));

    if (h.kategori.length > 1) {
      out.add(const SizedBox(height: 10));
      out.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '${_id == 'shopee' ? 'Combo' : 'Paket'} lintas ${h.kategori.length} kategori: harga dibagi ke tiap produk '
            'sesuai ${_hargaNormalTotal != null ? 'harga normal' : 'modal'}. Biaya per produk (admin, XTRA, dll.) '
            'dihitung dengan batas maks per produk, dan biaya tetap per pesanan dihitung sekali.',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: cSub),
          ),
        ),
      );
    }

    out.add(const SizedBox(height: 10));
    out.addAll(_peringatanWidget(h));
    return out;
  }

  // ------------------------------------------- halaman 3: rincian penghasilan
  String _sp(num v) => cmpRp(v).replaceFirst('Rp', 'Rp ');

  /// Tarif singkat di samping nama biaya, dibaca dari catatan mesin ("5% dari harga produk",
  /// "Biaya tetap Rp1.250").
  String? _tagDari(String? note) {
    if (note == null) return null;
    final p =
        RegExp(r'(\d+(?:[.,]\d+)?)\s*%\s*dari harga').firstMatch(note) ??
        RegExp(r'(\d+(?:[.,]\d+)?)\s*%').firstMatch(note);
    if (p != null) return '${p.group(1)}%';
    final t = RegExp(r'Biaya tetap\s*(Rp\s?[\d.,]+)').firstMatch(note);
    return t?.group(1)?.replaceAll(RegExp(r'\s'), '');
  }

  OverlayEntry? _pop;
  BuildContext? _popIkon;
  bool _popPin = false;

  void _tutupPop() {
    _pop?.remove();
    _pop = null;
    _popPin = false;
  }

  /// Mouse keluar dari ikon: tutup gelembung yang muncul lewat hover (yang di-ketuk tetap).
  void _hoverKeluar(BuildContext ikonCtx) {
    if (_pop != null && !_popPin && identical(_popIkon, ikonCtx)) _tutupPop();
  }

  /// Ikon ? : arahkan mouse = gelembung muncul; ketuk / sentuh = muncul dan menetap.
  Widget _ikonInfo(String judul, {String? isi, List<_InfoBaris> baris = const [], String? catatan}) {
    return Builder(
      builder: (ikonCtx) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _info(ikonCtx, judul, isi: isi, baris: baris, catatan: catatan, pin: false),
        onExit: (_) => _hoverKeluar(ikonCtx),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _info(ikonCtx, judul, isi: isi, baris: baris, catatan: catatan, pin: true),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(CupertinoIcons.question_circle, size: 15, color: accent),
          ),
        ),
      ),
    );
  }

  /// Gelembung rincian gaya iOS yang menempel di ikon ?.
  void _info(
    BuildContext ikonCtx,
    String judul, {
    String? isi,
    List<_InfoBaris> baris = const [],
    String? catatan,
    required bool pin,
  }) {
    if (_pop != null && _popPin && !pin) return; // hover tidak menimpa yang sudah menetap
    final sama = _pop != null && identical(_popIkon, ikonCtx);
    if (sama && !pin) return; // sudah tampil
    if (sama && pin && _popPin) {
      _tutupPop(); // ketuk lagi = tutup
      return;
    }
    _tutupPop();
    final box = ikonCtx.findRenderObject();
    if (box is! RenderBox || !box.attached) return;
    final overlay = Overlay.maybeOf(ikonCtx);
    if (overlay == null) return;

    final pos = box.localToGlobal(Offset.zero);
    final ukuran = box.size;
    final layar = MediaQuery.of(ikonCtx).size;
    final lebar = min(330.0, layar.width - 24);
    final pusat = pos.dx + ukuran.width / 2;
    final kiri = (pusat - lebar / 2).clamp(12.0, max(12.0, layar.width - lebar - 12)).toDouble();
    final panahX = (pusat - kiri - 7).clamp(18.0, max(18.0, lebar - 32)).toDouble();
    final ruangBawah = layar.height - (pos.dy + ukuran.height);
    final ruangAtas = pos.dy;
    final diBawah = ruangBawah >= 260 || ruangBawah >= ruangAtas;
    final tinggiMaks = max(140.0, (diBawah ? ruangBawah : ruangAtas) - 24);
    final garis = cLine.withValues(alpha: 0.7);

    // Dua kolom: label di kiri (lebar tetap), nilai rata kiri di kolom yang sama di semua baris.
    final lebarLabel = (lebar - 28) * 0.42;
    Widget kotakBaris(List<_InfoBaris> b) => Container(
      decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(10)),
      child: Column(
        children: [
          for (var n = 0; n < b.length; n++) ...[
            if (n > 0) Divider(height: 0.5, thickness: 0.5, indent: 10, color: cLine),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: lebarLabel,
                    child: Text(
                      b[n].k,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: b[n].tebal ? FontWeight.w700 : FontWeight.w400,
                        color: b[n].tebal ? cText : cSub,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      b[n].v,
                      textAlign: TextAlign.left,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: b[n].tebal ? FontWeight.w800 : FontWeight.w600,
                        fontFeatures: _tabular,
                        color: b[n].warna ?? cText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final gelembung = Material(
      color: cSurface,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: lebar,
        constraints: BoxConstraints(maxHeight: tinggiMaks),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: garis, width: 0.8),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  judul,
                  style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w800, color: cText),
                ),
                if (isi != null && isi.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(isi, style: TextStyle(fontSize: 12.5, height: 1.4, color: cSub)),
                  ),
                if (baris.isNotEmpty) ...[const SizedBox(height: 10), kotakBaris(baris)],
                if (catatan != null && catatan.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(catatan, style: TextStyle(fontSize: 11.5, height: 1.4, color: cMute)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final panah = Positioned(
      left: panahX,
      top: diBawah ? -5 : null,
      bottom: diBawah ? null : -5,
      child: Transform.rotate(
        angle: 0.7853981634,
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(color: cSurface, border: Border.all(color: garis, width: 0.8)),
        ),
      ),
    );

    _pop = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          if (pin)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _tutupPop,
                onPanDown: (_) => _tutupPop(),
                child: const SizedBox.expand(),
              ),
            ),
          Positioned(
            left: kiri,
            top: diBawah ? pos.dy + ukuran.height + 9 : null,
            bottom: diBawah ? null : layar.height - pos.dy + 9,
            child: IgnorePointer(
              ignoring: !pin,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                builder: (_, v, child) => Opacity(
                  opacity: v,
                  child: Transform.scale(
                    scale: 0.92 + 0.08 * v,
                    alignment: Alignment((panahX + 7) / lebar * 2 - 1, diBawah ? -1 : 1),
                    child: child,
                  ),
                ),
                child: Stack(clipBehavior: Clip.none, children: [gelembung, panah]),
              ),
            ),
          ),
        ],
      ),
    );
    _popIkon = ikonCtx;
    _popPin = pin;
    overlay.insert(_pop!);
  }

  /// Kartu Rincian Penghasilan (tampil langsung, bukan lewat tombol).
  List<Widget> _halRincian() {
    final out = <Widget>[_judul('Rincian penghasilan')];
    final sell = _angka(_hargaPaket.text);
    if (sell == null || sell <= 0) {
      out.add(_kosong(CupertinoIcons.doc_text, 'Isi harga jual paket untuk melihat rincian penghasilan.'));
      return out;
    }
    final r = _jalankan(sell);
    final h = r.hasil;
    if (h == null) {
      final netral = r.pesan?.startsWith('Pilih kategori') ?? false;
      out.add(
        _kartu([
          Row(
            children: [
              Icon(CupertinoIcons.info_circle, size: 20, color: netral ? cMute : _merah),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  r.pesan ?? 'Tidak bisa dihitung.',
                  style: TextStyle(fontSize: 13.5, color: netral ? cMute : _merah),
                ),
              ),
            ],
          ),
        ]),
      );
      return out;
    }
    out.add(_kartuPenghasilan(h));
    out.add(const SizedBox(height: 10));
    out.addAll(_peringatanWidget(h));
    return out;
  }

  /// Kartu Rincian Penghasilan: susunan dan gaya sama dengan kalkulator satuan.
  Widget _kartuPenghasilan(_Hasil h) {
    final sell = h.sell;
    final modal = _modalTotal;
    final extra = _extraTotal(sell);
    final fees = h.potongan;
    final income = h.dana - extra; // dana masuk seller (sebelum modal)
    final profit = h.laba;
    final good = _hijauTua, bad = _merah;
    final profitColor = profit < 0 ? bad : good;
    final lain = h.dana - (modal + extra) - profit; // pajak / biaya lain di luar rincian
    String pctOf(double v) => sell > 0 ? '${_pct(v * 100 / sell)}%' : '0%';

    final groups = <String, List<_Gab>>{};
    for (final x in h.rincian) {
      (groups[x.grup] ??= []).add(x);
    }

    Widget box(List<Widget> c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
    Widget line() => Divider(height: 1, thickness: 1, color: cLine);

    Widget head(String t, String v, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(t, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: cText)),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              fontFeatures: _tabular,
              color: color ?? cText,
            ),
          ),
        ],
      ),
    );

    Widget row(
      String k,
      String v, {
      String? tag,
      String? sub,
      String? help,
      List<_InfoBaris>? helpRows,
      String? helpNote,
      String? helpTitle,
      Color? vColor,
      bool bold = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text(
                      k,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                        color: bold ? cText : cSub,
                      ),
                    ),
                    if (tag != null)
                      Text(
                        tag.startsWith('Rp') ? tag.replaceFirst('Rp', 'Rp ') : tag,
                        style: TextStyle(fontSize: 11.5, color: cMute),
                      ),
                    if (help != null || helpRows != null)
                      _ikonInfo(helpTitle ?? k, isi: help, baris: helpRows ?? const [], catatan: helpNote),
                  ],
                ),
                if (sub != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub, style: TextStyle(fontSize: 11, height: 1.3, color: cMute)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            v,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: _tabular,
              color: vColor ?? (bold ? cText : cSub),
            ),
          ),
        ],
      ),
    );

    // "Biaya Layanan" ditampilkan sebagai "Biaya Layanan Opsional".
    String namaGrup(String g) => g.trim().toLowerCase() == 'biaya layanan' ? 'Biaya Layanan Opsional' : g;

    /// Detail kategori satu produk untuk satu biaya (dipakai popup ikon ?).
    List<_InfoBaris> detailBagian(_Bagian x) => [
      _InfoBaris('Kategori', x.kategori),
      if (x.note != null && x.note!.trim().isNotEmpty) _InfoBaris('Tarif / aturan', x.note!),
      _InfoBaris('Dasar harga', _sp(x.porsi)),
      _InfoBaris('Nominal', '-${_sp(x.amount)}', tebal: true, warna: bad),
      _InfoBaris('Porsi dari harga jual', pctOf(x.amount)),
    ];

    /// Baris turunan di bawah satu biaya: satu produk dan tarif kategorinya.
    Widget subRow(_Bagian x, String biaya) {
      final tag = _tagDari(x.note);
      return Padding(
        padding: const EdgeInsets.fromLTRB(26, 3, 12, 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                children: [
                  Text(x.nama, style: TextStyle(fontSize: 12, color: cSub)),
                  if (tag != null) Text(tag, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _warna)),
                  _ikonInfo('$biaya · ${x.nama}', baris: detailBagian(x)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '-${_sp(x.amount)}',
              style: TextStyle(fontSize: 12, fontFeatures: _tabular, color: cSub),
            ),
          ],
        ),
      );
    }

    List<Widget> rows(List<Widget> r) => [
      for (final w in r) ...[line(), w],
    ];

    Widget feeRow(_Gab l) {
      final perProduk = l.bagian.where((x) => !x.tetap).toList();
      final perPesanan = l.perPesanan || (l.bagian.isNotEmpty && perProduk.isEmpty);
      // Tarif di judul hanya bila semua produk memakai tarif yang sama.
      final tarif = perProduk.map((x) => _tagDari(x.note)).toSet();
      final tagJudul = perProduk.isEmpty ? _tagDari(l.note) : (tarif.length == 1 ? tarif.first : null);
      final persen = (l.note ?? '').contains('%');
      final utama = row(
        l.label,
        '-${_sp(l.amount)}',
        tag: tagJudul,
        sub: perPesanan ? (persen ? 'Per pesanan, dari total pesanan' : 'Per pesanan, dihitung sekali') : null,
        helpTitle: l.label,
        help: l.note,
        helpRows: [
          _InfoBaris('Kelompok', namaGrup(l.grup)),
          if (perPesanan) _InfoBaris('Berlaku', 'Per pesanan, bukan per produk'),
          for (final x in perProduk) _InfoBaris(x.nama, '${x.kategori}\n${x.note ?? ''}\n-${_sp(x.amount)}'.replaceAll('\n\n', '\n')),
          _InfoBaris('Nominal', '-${_sp(l.amount)}', tebal: true, warna: bad),
          _InfoBaris('Porsi dari harga jual', pctOf(l.amount)),
        ],
      );
      if (perPesanan || perProduk.isEmpty) return utama;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          utama,
          for (final x in perProduk) subRow(x, l.label),
          const SizedBox(height: 4),
        ],
      );
    }

    // ----- kartu paling atas: dana akan diterima -----
    final profitPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: profitColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
      child: Text(
        profit >= 0 ? 'Profit +${_sp(profit)}' : 'Rugi ${_sp(profit)}',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: profitColor),
      ),
    );

    final top = box([
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('DANA AKAN DITERIMA', style: TextStyle(fontSize: 11, letterSpacing: 0.4, color: cSub)),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _sp(income),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: cText,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                profitPill,
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Estimasi dana masuk seller setelah potongan platform',
              style: TextStyle(fontSize: 11.5, color: cSub),
            ),
          ],
        ),
      ),
    ]);

    // ----- total pesanan -----
    final orderBox = box([
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Total Pesanan',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: cText),
              ),
            ),
            Text(
              _sp(sell),
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, fontFeatures: _tabular, color: cText),
            ),
          ],
        ),
      ),
      line(),
      Container(
        margin: const EdgeInsets.fromLTRB(10, 8, 10, 2),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: isDark ? 0.16 : 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Color(0xFFFF9800), shape: BoxShape.circle),
              child: const Text(
                '!',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Hasil kalkulasi mengikuti ketentuan biaya platform yang berlaku, dan '
                'kebijakan tersebut dapat berubah sewaktu-waktu. Pastikan data tarif '
                'selalu diperbarui.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: isDark ? Colors.orange.shade200 : const Color(0xFF7A4A12),
                ),
              ),
            ),
          ],
        ),
      ),
    ]);

    // ----- kartu biaya per kelompok -----
    final feeBoxes = [
      for (final e in groups.entries)
        box([
          head(namaGrup(e.key), '-${_sp(e.value.fold<double>(0, (a, x) => a + x.amount))}', color: bad),
          ...rows([for (final l in e.value) feeRow(l)]),
        ]),
    ];

    final otherBox = extra > 0
        ? box([
            head('Biaya Lain', '-${_sp(extra)}', color: bad),
            ...rows([
              if (_extraPaket > 0)
                row(
                  'Biaya tambahan paket',
                  '-${_sp(_extraPaket)}',
                  help: 'Biaya tambahan yang Anda isi sendiri, mis. packing atau dus. Dikurangkan satu kali untuk seluruh paket.',
                  helpRows: [
                    _InfoBaris('Nominal', '-${_sp(_extraPaket)}', tebal: true, warna: bad),
                    _InfoBaris('Porsi dari harga jual', pctOf(_extraPaket)),
                  ],
                ),
              for (final f in _kustom)
                if (f.seller && f.aktif && f.dari(sell) > 0)
                  row(
                    f.nama,
                    '-${_sp(f.dari(sell))}',
                    tag: f.persen ? '${_pct(f.nilai, 2)}%' : null,
                    help: 'Biaya tambahan dari sisi seller (mis. voucher seller), '
                        '${f.persen ? 'dihitung dari harga jual paket' : 'nominal tetap'}. Dikurangkan satu kali untuk seluruh pesanan.',
                    helpRows: [
                      _InfoBaris('Mode', f.persen ? 'Persen dari harga jual' : 'Rupiah'),
                      if (f.persen && f.maks != null) _InfoBaris('Batas maksimal', cmpRp(f.maks!)),
                      _InfoBaris('Nominal', '-${_sp(f.dari(sell))}', tebal: true, warna: bad),
                      _InfoBaris('Porsi dari harga jual', pctOf(f.dari(sell))),
                    ],
                  ),
              for (var n = 0; n < _items.length; n++)
                if (_items[n].lainNilai > 0)
                  row(
                    'Biaya lainnya ${_labelProduk(n)}',
                    '-${_sp(_items[n].lainNilai)}',
                    help: 'Biaya lainnya yang Anda isi khusus untuk ${_labelProduk(n)}.',
                    helpRows: [
                      _InfoBaris('Nominal', '-${_sp(_items[n].lainNilai)}', tebal: true, warna: bad),
                      _InfoBaris('Porsi dari harga jual', pctOf(_items[n].lainNilai)),
                    ],
                  ),
            ]),
          ])
        : null;

    // ----- ringkasan & hasil akhir -----
    final summary = box([
      head('Ringkasan Penghasilan', _sp(income), color: good),
      ...rows([
        row('Total Biaya Platform', '-${_sp(fees)}', vColor: bad),
        if (extra > 0) row('Biaya Lain', '-${_sp(extra)}', vColor: bad),
        row(
          'Omset',
          _sp(income),
          bold: true,
          help: 'Dana yang masuk ke seller: harga jual paket dikurangi semua biaya platform dan biaya lain. Belum dikurangi modal.',
          helpRows: [
            _InfoBaris('Harga jual paket', _sp(sell)),
            _InfoBaris('Total biaya platform', '-${_sp(fees)}', warna: bad),
            if (extra > 0) _InfoBaris('Biaya lain', '-${_sp(extra)}', warna: bad),
            _InfoBaris('Omset (dana masuk)', _sp(income), tebal: true, warna: good),
          ],
        ),
      ]),
    ]);

    final modalBaris = <_InfoBaris>[
      for (var n = 0; n < _items.length; n++)
        _InfoBaris(
          _labelProduk(n),
          _sp(_items[n].modalTotal),
        ),
      _InfoBaris('Total modal', _sp(modal), tebal: true, warna: bad),
    ];

    final result = box([
      head('Hasil Akhir', 'Margin ${_pct(h.margin)}%', color: good),
      line(),
      row(
        'Modal / HPP',
        '-${_sp(modal)}',
        vColor: bad,
        help: 'Modal seluruh produk dalam paket.',
        helpRows: modalBaris,
      ),
      if (lain.abs() >= 1) row('Pajak & Biaya Lain', '-${_sp(lain)}', vColor: bad),
      Container(
        margin: const EdgeInsets.fromLTRB(0, 2, 0, 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Profit Bersih Estimasi',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: cText),
              ),
            ),
            Text(
              _sp(profit),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFeatures: _tabular,
                color: profitColor,
              ),
            ),
          ],
        ),
      ),
    ]);

    // Satu kartu utuh; antar bagian dipisah garis tipis.
    final sections = <Widget>[
      top,
      orderBox,
      ...feeBoxes,
      if (otherBox != null) otherBox,
      summary,
      result,
    ];

    return Container(
      decoration: BoxDecoration(
        color: cSurface,
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 2))],
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) line(),
            sections[i],
          ],
        ],
      ),
    );
  }
}

/// Dialog pilih kategori dengan kolom cari. Ketuk di luar = tutup.
class _DialogKategori extends StatefulWidget {
  const _DialogKategori({required this.daftar, required this.warna});

  final List<BulkCat> daftar;
  final Color warna;

  @override
  State<_DialogKategori> createState() => _DialogKategoriState();
}

class _DialogKategoriState extends State<_DialogKategori> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final tampil = [
      for (final k in widget.daftar)
        if (q.isEmpty || k.label.toLowerCase().contains(q)) k,
    ];
    return Dialog(
      backgroundColor: cBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            children: [
              TextField(
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Cari kategori',
                  prefixIcon: Icon(CupertinoIcons.search, color: cMute),
                  isDense: true,
                  filled: true,
                  fillColor: cSurface2,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: tampil.isEmpty
                    ? Center(child: Text('Tidak ada kategori.', style: TextStyle(color: cMute)))
                    : ListView.separated(
                        itemCount: tampil.length,
                        separatorBuilder: (_, __) => Divider(height: 1, color: cLine),
                        itemBuilder: (context, i) => ListTile(
                          dense: true,
                          title: Text(tampil[i].label, style: TextStyle(fontSize: 13.5, color: cText)),
                          onTap: () => Navigator.of(context).pop(tampil[i]),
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


/// Kotak isian modern: label di atas, kotak berisi di bawah, garis warna brand saat fokus.
/// Rak horizontal: isi digeser ke samping, dengan tanda > / < (gaya iOS) yang muncul
/// otomatis bila masih ada isi di sisi itu dan hilang sendiri saat sampai di ujung.
class _RakGeser extends StatefulWidget {
  const _RakGeser({
    required this.children,
    this.controller,
    this.gap = 10,
    this.langkah = 220,
    this.tinggiSama = true,
    this.seretMouse = false,
  });

  final List<Widget> children;
  final ScrollController? controller;
  final double gap; // jarak antar isi
  final double langkah; // jarak geser saat tanda diketuk
  final bool tinggiSama; // semua isi dipaksa setinggi yang tertinggi
  final bool seretMouse; // izinkan seret pakai mouse

  @override
  State<_RakGeser> createState() => _RakGeserState();
}

class _RakGeserState extends State<_RakGeser> {
  late final ScrollController _sc = widget.controller ?? ScrollController();
  bool _kiri = false, _kanan = false;

  @override
  void initState() {
    super.initState();
    _sc.addListener(_cek);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
  }

  @override
  void didUpdateWidget(covariant _RakGeser old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
  }

  @override
  void dispose() {
    _sc.removeListener(_cek);
    if (widget.controller == null) _sc.dispose();
    super.dispose();
  }

  void _cek() {
    if (!mounted || !_sc.hasClients) return;
    final p = _sc.position;
    if (!p.hasContentDimensions) return;
    final k = p.pixels > 8;
    final r = p.pixels < p.maxScrollExtent - 8;
    if (k != _kiri || r != _kanan) {
      setState(() {
        _kiri = k;
        _kanan = r;
      });
    }
  }

  void _geser(double arah) {
    if (!_sc.hasClients) return;
    final p = _sc.position;
    final t = (p.pixels + arah * widget.langkah).clamp(0.0, p.maxScrollExtent).toDouble();
    _sc.animateTo(t, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  Widget _panah(bool kanan) {
    final tampil = kanan ? _kanan : _kiri;
    return Positioned(
      top: 0,
      bottom: 0,
      left: kanan ? null : 2,
      right: kanan ? 2 : null,
      child: Center(
        child: IgnorePointer(
          ignoring: !tampil,
          child: AnimatedOpacity(
            opacity: tampil ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: Material(
              color: cSurface,
              elevation: 3,
              shadowColor: const Color(0x33000000),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _geser(kanan ? 1 : -1),
                child: Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: cLine.withValues(alpha: 0.8)),
                  ),
                  child: Icon(
                    kanan ? CupertinoIcons.chevron_right : CupertinoIcons.chevron_left,
                    size: 17,
                    color: cText,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final perilaku = ScrollConfiguration.of(context).copyWith(
      scrollbars: false,
      dragDevices: {
        PointerDeviceKind.touch,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        if (widget.seretMouse) PointerDeviceKind.mouse,
      },
    );
    Widget isi = Row(
      spacing: widget.gap,
      crossAxisAlignment: widget.tinggiSama ? CrossAxisAlignment.stretch : CrossAxisAlignment.start,
      children: widget.children,
    );
    if (widget.tinggiSama) isi = IntrinsicHeight(child: isi);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _cek();
        return false;
      },
      child: Stack(
        children: [
          ScrollConfiguration(
            behavior: perilaku,
            child: SingleChildScrollView(
              controller: _sc,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: isi,
            ),
          ),
          _panah(false),
          _panah(true),
        ],
      ),
    );
  }
}

class _KotakIsi extends StatefulWidget {
  const _KotakIsi({
    required this.controller,
    required this.label,
    required this.warna,
    required this.onChanged,
    this.prefix,
    this.suffix,
    this.hint,
    this.ket,
    this.angka = true,
    this.tebal = false,
    this.latar,
    this.trailingLabel,
    this.garis,
    this.ikonEdit = false,
  });

  final Widget? trailingLabel;
  final Color? latar;
  final Color? garis; // warna garis tepi saat tidak fokus (supaya kotak terlihat bisa diisi)
  final bool ikonEdit; // tampilkan ikon pensil di kanan kotak
  final TextEditingController controller;
  final String label;
  final Color warna;
  final VoidCallback onChanged;
  final String? prefix, suffix, hint, ket;
  final bool angka, tebal;

  @override
  State<_KotakIsi> createState() => _KotakIsiState();
}

class _KotakIsiState extends State<_KotakIsi> {
  final FocusNode _fokus = FocusNode();

  @override
  void initState() {
    super.initState();
    _fokus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _fokus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final gayaSatuan = TextStyle(
      fontSize: w.tebal ? 15 : 13.5,
      fontWeight: FontWeight.w600,
      color: cMute,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: w.trailingLabel == null
              ? Text(w.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cSub))
              : Row(
                  children: [
                    Expanded(
                      child: Text(w.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: cSub)),
                    ),
                    w.trailingLabel!,
                  ],
                ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _fokus.requestFocus,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            constraints: BoxConstraints(minHeight: w.tebal ? 54 : 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: w.latar ?? cSurface2,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _fokus.hasFocus ? w.warna : (w.garis ?? Colors.transparent), width: 1.4),
            ),
            child: Row(
              children: [
                if (w.prefix != null) ...[Text(w.prefix!, style: gayaSatuan), const SizedBox(width: 6)],
                Expanded(
                  child: TextField(
                    controller: w.controller,
                    focusNode: _fokus,
                    cursorColor: w.warna,
                    keyboardType: w.angka
                        ? TextInputType.numberWithOptions(decimal: w.prefix != 'Rp')
                        : TextInputType.text,
                    inputFormatters: w.prefix == 'Rp' ? const [RpFormatter()] : null,
                    style: TextStyle(
                      fontSize: w.tebal ? 18 : 14.5,
                      fontWeight: w.tebal ? FontWeight.w700 : FontWeight.w600,
                      color: cText,
                      fontFeatures: w.angka ? const [FontFeature.tabularFigures()] : null,
                    ),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                      hintText: w.hint,
                      hintStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: cMute),
                    ),
                    onChanged: (_) => w.onChanged(),
                  ),
                ),
                if (w.suffix != null) ...[const SizedBox(width: 6), Text(w.suffix!, style: gayaSatuan)],
                if (w.ikonEdit) ...[
                  const SizedBox(width: 6),
                  Icon(CupertinoIcons.pencil, size: 14, color: _fokus.hasFocus ? w.warna : cMute),
                ],
              ],
            ),
          ),
        ),
        if (w.ket != null)
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 4),
            child: Text(w.ket!, style: TextStyle(fontSize: 11.5, color: cMute)),
          ),
      ],
    );
  }
}


/// Biaya tambahan buatan sendiri (platform / seller), sama seperti di kalkulator satuan.
/// [persen] = true -> persen dari harga jual paket (+ batas maksimal [maks]); false -> Rupiah tetap.
class _BiayaKustom {
  _BiayaKustom({
    required this.id,
    required this.nama,
    required this.seller,
    required this.persen,
    required this.nilai,
    this.maks,
    this.aktif = true,
  });
  final String id, nama;
  final bool seller, persen;
  final double nilai;
  final double? maks;
  bool aktif;

  double dari(double harga) {
    if (!persen) return nilai;
    if (harga <= 0) return 0;
    final v = harga * nilai / 100;
    return maks == null ? v : min(v, maks!);
  }
}

/// Popup tambah / ubah biaya tambahan.
class _FormBiayaKustom extends StatefulWidget {
  const _FormBiayaKustom({required this.seller, required this.sell, required this.warna, this.fee});
  final bool seller;
  final double sell;
  final Color warna;
  final _BiayaKustom? fee;

  @override
  State<_FormBiayaKustom> createState() => _FormBiayaKustomState();
}

class _FormBiayaKustomState extends State<_FormBiayaKustom> {
  late final TextEditingController _nama, _nilai, _maks;
  late bool _persen;

  Color get _tone => widget.seller ? widget.warna : _oranye;

  static String _txt(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v'.replaceAll('.', ',');

  @override
  void initState() {
    super.initState();
    final f = widget.fee;
    _nama = TextEditingController(text: f?.nama ?? '');
    _nilai = TextEditingController(
      text: f == null ? '' : (f.persen ? _txt(f.nilai) : rpGroup('${f.nilai.round()}')),
    );
    _maks = TextEditingController(text: f?.maks == null ? '' : rpGroup('${f!.maks!.round()}'));
    _persen = f?.persen ?? false;
  }

  @override
  void dispose() {
    _nama.dispose();
    _nilai.dispose();
    _maks.dispose();
    super.dispose();
  }

  double get _v => _angka(_nilai.text) ?? 0;
  double? get _mk {
    final c = _angka(_maks.text);
    return (_persen && c != null && c > 0) ? c : null;
  }

  bool get _ok => _nama.text.trim().isNotEmpty && _v > 0 && (!_persen || _v <= 100);

  _BiayaKustom _bangun() => _BiayaKustom(
        id: widget.fee?.id ?? '${DateTime.now().microsecondsSinceEpoch}',
        nama: _nama.text.trim(),
        seller: widget.seller,
        persen: _persen,
        nilai: _v,
        maks: _mk,
        aktif: widget.fee?.aktif ?? true,
      );

  Widget _pil(String t, bool on, VoidCallback ketuk) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ketuk,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          decoration: BoxDecoration(
            color: on ? _tone : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            t,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? Colors.white : cSub),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final jenis = widget.seller ? 'seller' : 'platform';
    final edit = widget.fee != null;
    final amt = _ok ? _bangun().dari(widget.sell) : null;
    return Dialog(
      backgroundColor: cBg,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                edit ? 'Ubah biaya $jenis' : 'Tambah biaya $jenis',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: cText),
              ),
              const SizedBox(height: 2),
              Text(
                widget.seller ? 'Ditanggung oleh seller' : 'Dipotong oleh platform',
                style: TextStyle(fontSize: 12.5, color: _tone),
              ),
              const SizedBox(height: 16),
              _KotakIsi(
                controller: _nama,
                label: 'Nama biaya',
                hint: widget.seller ? 'Mis. Voucher toko' : 'Mis. Biaya program',
                angka: false,
                warna: _tone,
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 12),
              _KotakIsi(
                controller: _nilai,
                label: 'Nilai',
                hint: '0',
                prefix: _persen ? null : 'Rp',
                suffix: _persen ? '%' : null,
                warna: _tone,
                onChanged: () => setState(() {}),
                trailingLabel: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(color: cSurface2, borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _pil('Rp', !_persen, () => setState(() {
                        // % boleh desimal; Rp bulat + titik ribuan.
                        if (_persen) _nilai.text = rpGroup(_nilai.text.split(RegExp(r'[.,]')).first);
                        _persen = false;
                      })),
                      _pil('%', _persen, () => setState(() {
                        if (!_persen) _nilai.text = rpDigits(_nilai.text);
                        _persen = true;
                      })),
                    ],
                  ),
                ),
              ),
              if (_persen) ...[
                const SizedBox(height: 12),
                _KotakIsi(
                  controller: _maks,
                  label: 'Batas maksimal (opsional)',
                  ket: 'Biaya tidak melebihi nilai ini',
                  hint: '0',
                  prefix: 'Rp',
                  warna: _tone,
                  onChanged: () => setState(() {}),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _tone.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Biaya per paket (dari harga jual ${widget.sell > 0 ? cmpRp(widget.sell) : '-'})',
                        style: TextStyle(fontSize: 12.5, color: cSub),
                      ),
                    ),
                    Text(
                      amt == null ? '-' : '-${cmpRp(amt)}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: amt == null ? cMute : _tone),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Batal'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _tone),
                      onPressed: _ok ? () => Navigator.pop(context, _bangun()) : null,
                      child: const Text('Simpan', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _TeksBar extends StatelessWidget {
  const _TeksBar(this.teks);
  final String teks;

  @override
  Widget build(BuildContext context) => Text(
    teks,
    style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600, letterSpacing: -0.2),
  );
}

/// Tombol title bar dengan tooltip. Title bar digambar di luar Navigator (tidak ada Overlay
/// di atasnya), jadi widget Tooltip biasa gagal; tooltip di sini dipasang di overlay Navigator utama.
class _TombolBar extends StatefulWidget {
  const _TombolBar({
    required this.tip,
    required this.onTap,
    required this.child,
    this.width,
    this.padding,
    this.kiri = false,
  });
  final String tip;
  final VoidCallback onTap;
  final Widget child;
  final double? width;
  final EdgeInsets? padding;

  /// true = tooltip rata kiri dengan tombol (tombol di sisi kiri); false = rata kanan.
  final bool kiri;

  @override
  State<_TombolBar> createState() => _TombolBarState();
}

class _TombolBarState extends State<_TombolBar> {
  bool _hover = false;
  Timer? _timer;
  OverlayEntry? _entry;

  void _lepas() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }

  void _jadwal() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 450), _tampil);
  }

  void _tampil() {
    if (!mounted || _entry != null) return;
    final ov = appNavKey.currentState?.overlay;
    final box = context.findRenderObject();
    final ovBox = ov?.context.findRenderObject();
    if (ov == null || box is! RenderBox || !box.attached || ovBox is! RenderBox) return;
    final lokal = ovBox.globalToLocal(box.localToGlobal(Offset.zero));
    final atas = max(4.0, lokal.dy + box.size.height + 6);
    final lebarOv = ovBox.size.width;
    final kiri = max(8.0, lokal.dx);
    final kanan = max(8.0, lebarOv - (lokal.dx + box.size.width));
    _entry = OverlayEntry(
      builder: (_) => Positioned(
        top: atas,
        left: widget.kiri ? kiri : null,
        right: widget.kiri ? null : kanan,
        child: IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 260),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xE61F2937),
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 2))],
              ),
              child: Text(
                widget.tip,
                style: const TextStyle(fontSize: 12, height: 1.3, color: Colors.white, fontWeight: FontWeight.w500),
              ),
            ),
          ),
        ),
      ),
    );
    ov.insert(_entry!);
  }

  @override
  void dispose() {
    _lepas();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hover = true);
        _jadwal();
      },
      onExit: (_) {
        setState(() => _hover = false);
        _lepas();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _lepas();
          widget.onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: widget.width,
          height: 34,
          padding: widget.padding,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
