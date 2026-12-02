// massal_engine.dart
//
// Letak file: lib/calculators/massal_engine.dart
//
// Kontrak bersama untuk fitur "Hitung Massal". Tiap brand punya satu kelas
// turunan BulkEngine (ditempel di akhir file kalkulatornya, lihat
// ShopeeBulk, LazadaBulk, TikTokBulk, BlibliBulk, AkulakuBulk) yang memakai
// FUNGSI HITUNG YANG SAMA dengan kalkulator satuan (_computeFees, _sellerLines,
// _profitAt, termasuk batas maksimal per biaya dan pembulatan rupiah). Jadi
// hasil massal sama persis dengan hasil satuan, tanpa rumus kedua.
//
// File ini sengaja tidak mengimpor file brand mana pun (hindari impor melingkar).

/// Kesalahan data satu baris (platform salah, kategori tak ketemu, dll.).
class BulkError implements Exception {
  BulkError(this.pesan);
  final String pesan;
  @override
  String toString() => pesan;
}

/// Satu kategori yang bisa dipilih di sebuah brand.
class BulkCat {
  const BulkCat({
    required this.label,
    required this.nama,
    this.alias = const [],
    this.bobot,
  });

  /// Nama lengkap unik-ish, mis. "Fashion Pria › Kaos". Ini yang ditulis di
  /// sheet Daftar_Kategori pada template.
  final String label;

  /// Nama kategori terdalam saja, mis. "Kaos".
  final String nama;

  /// Penanda lain yang boleh diketik (mis. kode kategori Shopee).
  final List<String> alias;

  /// Pemberat penentu bila beberapa kategori bernama sama tak bisa dibedakan
  /// dari teks sel (mis. tarif admin): yang terbesar dipilih (aman, tidak
  /// menaksir laba terlalu tinggi). null = tidak ada.
  final double? bobot;
}

/// Satu program / biaya opsional yang bisa diisi di kolom opsi_program.
class BulkProgram {
  const BulkProgram(this.kode, this.keterangan, {this.grup, this.label});
  final String kode;
  final String keterangan;

  /// Nama singkat untuk tampilan di aplikasi (null = dibuat dari [kode]).
  final String? label;

  /// Program dengan [grup] sama saling menggantikan (pilih salah satu).
  final String? grup;
}

/// Biaya wajib brand: selalu dihitung, tidak bisa dimatikan. Hanya untuk
/// ditampilkan di pengaturan dan Petunjuk template (rumusnya ada di mesin brand).
class BulkWajib {
  const BulkWajib(this.judul, this.keterangan);
  final String judul;
  final String keterangan;
}

/// Pilihan bernilai teks di pengaturan brand (mis. layanan & asal ongkir TikTok).
class BulkOpsi {
  const BulkOpsi(this.kode, this.judul, this.pilihan, {this.hanyaJika});
  final String kode;
  final String judul;
  final List<String> pilihan;

  /// Tampil hanya bila program ini aktif (null = selalu).
  final String? hanyaJika;
}

/// Biaya tambahan buatan sendiri (di pengaturan Hitung Massal).
/// [seller] true = voucher / subsidi (mengurangi harga jual); false = biaya
/// platform. [persen] true = % dari harga (+ batas [cap]); false = Rupiah tetap.
class BulkBiaya {
  const BulkBiaya({
    required this.nama,
    required this.seller,
    required this.persen,
    required this.nilai,
    this.cap,
  });
  final String nama;
  final bool seller, persen;
  final double nilai;
  final double? cap;

  Map<String, dynamic> toJson() => {
    'nama': nama,
    'seller': seller,
    'persen': persen,
    'nilai': nilai,
    'cap': cap,
  };

  factory BulkBiaya.fromJson(Map<String, dynamic> j) => BulkBiaya(
    nama: '${j['nama']}',
    seller: j['seller'] == true,
    persen: j['persen'] != false,
    nilai: (j['nilai'] as num?)?.toDouble() ?? 0,
    cap: (j['cap'] as num?)?.toDouble(),
  );
}

/// Pengaturan satu brand yang ditentukan di aplikasi (bukan di Excel).
class BulkSetting {
  BulkSetting({
    this.status = '',
    Set<String>? program,
    this.aff,
    Map<String, String>? pilih,
    List<BulkBiaya>? biaya,
  }) : program = program ?? <String>{},
       pilih = pilih ?? <String, String>{},
       biaya = biaya ?? <BulkBiaya>[];

  String status; // kode status toko ('' = bawaan brand)
  final Set<String> program; // kode program aktif
  double? aff; // komisi affiliasi bawaan (%), boleh ditimpa kolom Excel
  final Map<String, String> pilih; // nilai BulkOpsi
  final List<BulkBiaya> biaya;

  Map<String, dynamic> toJson() => {
    'status': status,
    'program': program.toList(),
    'aff': aff,
    'pilih': pilih,
    'biaya': [for (final b in biaya) b.toJson()],
  };

  factory BulkSetting.fromJson(Map<String, dynamic> j) => BulkSetting(
    status: (j['status'] as String?) ?? '',
    program: {for (final e in (j['program'] as List?) ?? const []) '$e'},
    aff: (j['aff'] as num?)?.toDouble(),
    pilih: {
      for (final e in ((j['pilih'] as Map?) ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    biaya: [
      for (final e in (j['biaya'] as List?) ?? const [])
        if (e is Map) BulkBiaya.fromJson(Map<String, dynamic>.from(e)),
    ],
  );
}

/// Masukan hitung satu baris: data dari Excel + pengaturan brand dari aplikasi.
class BulkInput {
  const BulkInput({
    required this.sell,
    required this.modal,
    required this.extra,
    required this.kategori,
    required this.status,
    required this.program,
    this.idKategori = '',
    this.berat,
    this.aff,
    this.biaya = const [],
    this.pilih = const {},
  });

  final double sell; // harga jual per pcs
  final double modal; // modal / HPP per pcs
  final double extra; // biaya tambahan per pcs dari Excel
  final double? aff; // komisi affiliasi (%), null = tidak diisi
  final double? berat; // berat produk (gram), null = tidak diisi
  final String kategori; // teks kategori dari sel ('' bila kosong)
  final String idKategori; // ID kategori dari sel ('' bila kosong)
  final String status; // kode status toko (dari pengaturan)
  final Set<String> program; // kode program aktif (dari pengaturan)
  final List<BulkBiaya> biaya; // biaya tambahan (dari pengaturan)
  final Map<String, String> pilih; // nilai BulkOpsi (dari pengaturan)
}

/// Hasil hitung satu baris. Sama dengan BrandHasil di layar Bandingkan:
/// potongan = harga jual - modal - biaya lain - laba.
class BulkCalc {
  BulkCalc({
    required this.kategori,
    required double sell,
    required double modal,
    required double extra,
    required this.laba,
    required this.rincian,
    this.peringatan = const [],
  }) : potongan = sell - modal - extra - laba,
       dana = laba + modal + extra,
       margin = sell > 0 ? laba / sell * 100 : 0;

  /// Kategori yang akhirnya dipakai (nama lengkap).
  final String kategori;

  /// Total potongan platform per pcs (di luar modal dan biaya lain).
  final double potongan;

  /// Estimasi dana cair per pcs = harga jual - potongan.
  final double dana;

  /// Laba bersih per pcs (boleh negatif).
  final double laba;

  /// Margin laba terhadap harga jual (%).
  final double margin;

  /// Rincian semua biaya aktif (label, Rp, kelompok, catatan tarif).
  final List<({String label, double amount, String grup, String? note})> rincian;

  /// Hal yang tidak menggagalkan hitungan tapi perlu diketahui user,
  /// mis. "Gratis Ongkir tidak tersedia untuk kategori ini (diabaikan)".
  final List<String> peringatan;
}

String bulkNorm(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

/// Normalkan kode program / status: huruf kecil, spasi dan tanda hubung jadi
/// garis bawah ("Gratis Ongkir" -> "gratis_ongkir").
String bulkKode(String s) => s
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[\s\-]+'), '_')
    .replaceAll(RegExp(r'[^a-z0-9_+]'), '')
    .replaceAll(RegExp(r'_+'), '_');

/// Pecah isi sel opsi_program ("gratis_ongkir; pph22") jadi himpunan kode.
Set<String> bulkPecahProgram(String raw) {
  final out = <String>{};
  for (final p in raw.split(RegExp(r'[;,|\n]'))) {
    final k = bulkKode(p);
    if (k.isNotEmpty && k != 'reguler' && k != '-' && k != 'tidak_ada') {
      out.add(k);
    }
  }
  return out;
}

abstract class BulkEngine {
  String get id;
  String get nama;

  /// Muat data tarif (idempoten).
  Future<void> ensureLoaded();
  bool get ready;
  String? get error;

  /// Semua kategori brand ini (urutan stabil; boleh di-cache oleh turunan).
  List<BulkCat> get kategori;

  /// Kode status toko yang diterima. Elemen pertama = bawaan bila sel kosong.
  List<String> get statusKode;

  /// Program / biaya opsional yang dikenali kolom opsi_program.
  List<BulkProgram> get program;

  /// Biaya wajib brand ini (selalu aktif, hanya ditampilkan).
  List<BulkWajib> get wajib => const [];

  /// Alias status → kode status (mis. "reguler" → "non_star").
  Map<String, String> get statusAlias => const {};

  /// Pilihan teks tambahan di pengaturan (bergantung pengaturan saat ini).
  List<BulkOpsi> opsi(BulkSetting s) => const [];

  /// Catatan singkat di bawah daftar program (cara brand ini membaca data
  /// Excel, mis. ukuran khusus dari berat). null = tidak ada.
  String? get catatanProgram => null;

  /// Apakah brand ini punya komisi affiliasi / biaya tambahan kustom.
  bool get punyaAff => true;
  bool get punyaBiaya => true;

  /// Hitung satu baris. Lempar [BulkError] bila data baris tak bisa dihitung.
  BulkCalc hitung(BulkInput i);

  // ---------------------------------------------------------------- helper

  /// Catatan dari pencarian kategori terakhir (mis. ID dipakai beberapa
  /// kategori sehingga dipilih yang tarifnya tertinggi). Dibaca UI setelah
  /// [hitung]; null = tidak ada.
  String? catatanKategori;

  List<BulkCat>? _idxSrc;
  List<String> _idxLabel = const [];
  List<String> _idxNama = const [];

  void _bangunIndeks() {
    final k = kategori;
    if (identical(_idxSrc, k)) return;
    _idxSrc = k;
    _idxLabel = [for (final c in k) bulkNorm(c.label)];
    _idxNama = [for (final c in k) bulkNorm(c.nama)];
  }

  /// Cari indeks kategori dari teks sel. KODE / ID kategori dipakai LEBIH DULU
  /// (nama di template platform bisa berbahasa Inggris, di aplikasi berbahasa
  /// Indonesia, sedangkan kodenya sama). Kategori (nama) hanya dipakai bila
  /// tidak ada kode atau kodenya tidak ketemu.
  ///
  /// Kode boleh ada di kolom [id], atau di dalam sel kategori sebagai awalan /
  /// akhiran, mis. "101479 - Motorcycles/Motorcycle Accessories/Locks &
  /// Security" atau "Locks & Security (101479)". Kode di sel dipakai bila [id]
  /// kosong; sisanya dianggap nama.
  ///
  /// Urutan nama: nama lengkap persis (jalur) → nama terdalam persis → alias →
  /// sebagian nama lengkap. Bila beberapa kategori bernama sama dan tak bisa
  /// dibedakan, dipilih yang [BulkCat.bobot]-nya terbesar dan [catatanKategori]
  /// diisi; tanpa bobot, error dengan contoh.
  int cariKategori(String raw, {String id = ''}) {
    _bangunIndeks();
    catatanKategori = null;

    var idEff = id;
    var namaEff = raw;
    final depan = RegExp(r'^\s*(\d{3,})\s*[-–—:|]?\s*(.*)$').firstMatch(raw);
    final belakang = RegExp(
      r'^(.*?)\s*[-–—:|]?\s*[\(\[]\s*(\d{3,})\s*[\)\]]\s*$',
    ).firstMatch(raw);
    if (depan != null) {
      if (bulkNorm(id).isEmpty) idEff = depan.group(1)!;
      namaEff = depan.group(2)!.trim();
    } else if (belakang != null) {
      if (bulkNorm(id).isEmpty) idEff = belakang.group(2)!;
      namaEff = belakang.group(1)!.trim();
    }

    final adaNama = bulkNorm(namaEff).isNotEmpty;
    final adaId = bulkNorm(idEff).isNotEmpty;
    if (!adaNama && !adaId) throw BulkError('kategori dan ID kategori kosong');

    // 1) KODE dulu.
    if (adaId) {
      final r = _cariId(idEff, tanpaNama: !adaNama);
      if (r != null) return r;
    }

    // 2) Tidak ada kode / kode tak ketemu: pakai nama lengkap (jalur), mis.
    //    "Perlengkapan Rumah/Perlengkapan Dapur/Cling Wrap". Pemisah " › ", "/",
    //    spasi, huruf besar-kecil tidak berpengaruh.
    if (adaNama) {
      int? r;
      BulkError? gagalNama;
      try {
        r = _cariNama(namaEff);
      } on BulkError catch (e) {
        gagalNama = e;
        // nama aslinya memang diawali angka (mis. "1000 Gadget")?
        if (raw.trim() != namaEff) {
          try {
            r = _cariNama(raw);
          } on BulkError {
            // lanjut ke pesan error
          }
        }
      }
      if (r != null) {
        if (adaId) {
          // kode ada di sel tapi tidak ada di data: beri tahu, hasil dari nama.
          catatanKategori =
              'Kode kategori "$idEff" tidak ditemukan; kategori dicocokkan '
              'lewat nama "$namaEff". ${catatanKategori ?? ''}'.trim();
        }
        return r;
      }
      if (adaId) {
        throw BulkError(
          'Kategori tidak ditemukan untuk $nama: kode "$idEff" tidak ada di '
          'data dan nama "$namaEff" tidak cocok. Salin kode atau nama lengkap '
          'dari sheet Daftar_Kategori.',
        );
      }
      throw gagalNama ??
          BulkError('Kategori "$namaEff" tidak ditemukan untuk $nama.');
    }
    throw BulkError(
      'Kategori tidak ditemukan untuk $nama: kode "$idEff" tidak ada di data '
      'dan nama kategori kosong. Cek kode di sheet Daftar_Kategori.',
    );
  }

  /// Cari lewat kode. null = kode tak ada. Bila satu kode dipakai
  /// beberapa kategori, dipilih bobot terbesar + [catatanKategori].
  int? _cariId(String id, {required bool tanpaNama}) {
    final k = kategori;
    final qid = bulkNorm(id);
    final hid = [
      for (var i = 0; i < k.length; i++)
        if (k[i].alias.any((a) => bulkNorm(a) == qid)) i,
    ];
    if (hid.isEmpty) return null;
    if (hid.length == 1) return hid.first;
    final pilih = _terberat(hid);
    final lain = hid
        .where((i) => i != pilih)
        .take(2)
        .map((i) => '"${k[i].label}"')
        .join(', ');
    catatanKategori =
        'Kode "$id" dipakai ${hid.length} kategori; dipakai "${k[pilih].label}" '
        '(tarif admin tertinggi). Lainnya: $lain. Isi kolom kategori dengan '
        'jalur lengkap agar tepat.';
    return pilih;
  }

  /// Indeks dengan bobot terbesar (seri = yang pertama).
  int _terberat(List<int> hits) {
    final k = kategori;
    var pilih = hits.first;
    for (final i in hits) {
      if ((k[i].bobot ?? -1) > (k[pilih].bobot ?? -1)) pilih = i;
    }
    return pilih;
  }

  int _cariNama(String raw) {
    final k = kategori;
    final q = bulkNorm(raw);
    if (q.isEmpty) throw BulkError('kategori dan ID kategori kosong');

    // [boleh] = boleh memilih otomatis (tarif tertinggi) saat nama sama.
    int? satu(List<int> hits, String cara, {bool boleh = false}) {
      if (hits.isEmpty) return null;
      if (hits.length == 1) return hits.first;
      if (boleh && hits.any((i) => k[i].bobot != null)) {
        final pilih = _terberat(hits);
        final lain = hits
            .where((i) => i != pilih)
            .take(2)
            .map((i) => '"${k[i].label}"')
            .join(', ');
        catatanKategori =
            'Nama kategori "$raw" dipakai ${hits.length} kategori; dipakai '
            '"${k[pilih].label}" (tarif admin tertinggi). Lainnya: $lain. '
            'Tulis jalur lengkap di kolom kategori bila yang dimaksud berbeda.';
        return pilih;
      }
      final contoh = hits.take(3).map((i) => '"${k[i].label}"').join(', ');
      throw BulkError(
        'kategori "$raw" cocok dengan ${hits.length} kategori ($cara), '
        'tulis lebih lengkap sesuai sheet Daftar_Kategori. Contoh: $contoh',
      );
    }

    var h = <int>[
      for (var i = 0; i < k.length; i++)
        if (_idxLabel[i] == q) i,
    ];
    var r = satu(h, 'nama lengkap', boleh: true);
    if (r != null) return r;

    h = [
      for (var i = 0; i < k.length; i++)
        if (_idxNama[i] == q) i,
    ];
    r = satu(h, 'nama sama', boleh: true);
    if (r != null) return r;

    h = [
      for (var i = 0; i < k.length; i++)
        if (k[i].alias.any((a) => bulkNorm(a) == q)) i,
    ];
    r = satu(h, 'kode sama');
    if (r != null) return r;

    if (q.length >= 4) {
      h = [
        for (var i = 0; i < k.length; i++)
          if (_idxLabel[i].contains(q)) i,
      ];
      r = satu(h, 'mengandung kata itu');
      if (r != null) return r;
    }
    throw BulkError(
      'Kategori "$raw" tidak ditemukan untuk $nama (tidak ada kode, nama '
      'lengkap tidak cocok). Salin kode atau nama lengkap dari sheet '
      'Daftar_Kategori.',
    );
  }

  /// Ubah teks status jadi kode status brand ini. Kosong = bawaan.
  String normalStatus(String raw) {
    if (statusKode.isEmpty) return ''; // platform tanpa status toko
    final k = bulkKode(raw);
    if (k.isEmpty) return statusKode.first;
    if (statusKode.contains(k)) return k;
    final a = statusAlias[k];
    if (a != null) return a;
    throw BulkError(
      'status_toko "$raw" tidak dikenal untuk $nama. Pilihan: '
      '${statusKode.join(', ')}.',
    );
  }

  /// Pastikan semua kode di [dipakai] dikenal. [tambahan] = awalan yang boleh
  /// (mis. "spaylater_" untuk spaylater_6).
  void cekProgram(
    Set<String> dipakai, {
    List<String> awalan = const [],
  }) {
    final sah = {for (final p in program) p.kode};
    final salah = [
      for (final k in dipakai)
        if (!sah.contains(k) && !awalan.any(k.startsWith)) k,
    ];
    if (salah.isNotEmpty) {
      throw BulkError(
        'opsi_program tidak dikenal untuk $nama: ${salah.join(', ')}. '
        'Pilihan: ${sah.join(', ')}.',
      );
    }
  }
}
