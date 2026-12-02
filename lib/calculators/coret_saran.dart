// Mesin saran harga coret (markup diskon) yang dipakai bersama oleh kalkulator satuan
// dan bundling massal, supaya saran diskonnya konsisten dan sesuai kewajaran kategori.
//
// Cara kerja:
//  - Label kategori ("Mobil › Aksesoris Interior Mobil" / "Fashion Accessories › Jewellery")
//    dipecah per tingkat. Tingkat yang lebih dalam (lebih spesifik) bobotnya lebih besar,
//    jadi "Fashion Bayi & Anak › Ransel" dinilai sebagai kategori anak, bukan fashion dewasa.
//  - Kata kunci mencakup bahasa Indonesia dan Inggris (Lazada memakai nama kategori Inggris).
//  - Hasil: diskon yang disarankan + rentang wajar. Di luar rentang wajar, pembeli cenderung
//    curiga harga coret itu hanya akal-akalan.
//
// Batas diskon: 99%. Diskon 100% berarti harga coret tak terhingga (harga jual / (1 - 100%)),
// jadi tidak bisa dihitung.

import 'dart:math' show max, min;

/// Batas atas diskon tampil yang masih bisa dihitung.
const double kCoretMaks = 99;

class SaranCoret {
  const SaranCoret({
    required this.pct,
    required this.min,
    required this.max,
    required this.alasan,
  });

  /// Diskon yang disarankan (%), kelipatan 5.
  final double pct;

  /// Batas bawah dan atas diskon yang dianggap wajar untuk kategori ini (%).
  final double min;
  final double max;
  final String alasan;

  bool wajar(double diskon) => diskon >= min && diskon <= max;
}

class _Aturan {
  const _Aturan(this.kata, this.pct, this.min, this.max, this.nama);
  final List<String> kata;
  final double pct;
  final double min;
  final double max;
  final String nama;
}

const List<_Aturan> _aturan = [
  _Aturan(
    ['handphone', 'smartphone', 'ponsel', 'phone', 'mobile', 'hp', 'tablet'],
    12, 5, 20,
    'HP & tablet: pembeli membandingkan harga, diskon besar terasa tidak wajar',
  ),
  _Aturan(
    ['komputer', 'laptop', 'computer', 'notebook', 'pc', 'printer', 'monitor', 'networking'],
    12, 5, 20,
    'Komputer & laptop: harga mudah dibandingkan, diskon kecil lebih dipercaya',
  ),
  _Aturan(
    ['elektronik', 'electronics', 'gadget', 'kamera', 'camera', 'audio', 'tv', 'speaker', 'headphone', 'wearable', 'drone', 'console', 'gaming'],
    15, 8, 28,
    'Elektronik: pembeli membandingkan harga, diskon besar terasa tidak wajar',
  ),
  _Aturan(
    ['makanan', 'minuman', 'snack', 'kuliner', 'food', 'beverage', 'grocery', 'groceries', 'bahan pokok', 'sembako'],
    25, 12, 40,
    'Makanan & minuman: diskon kecil sampai sedang sudah menarik',
  ),
  _Aturan(
    ['otomotif', 'motor', 'mobil', 'sparepart', 'automotive', 'car', 'motorcycle', 'vehicle', 'helm'],
    25, 12, 40,
    'Otomotif: harga relatif stabil, diskon sedang lebih dipercaya',
  ),
  _Aturan(
    ['kesehatan', 'obat', 'suplemen', 'vitamin', 'health', 'medical', 'supplement', 'alat kesehatan'],
    30, 15, 45,
    'Kesehatan: diskon sedang lebih dipercaya pembeli',
  ),
  _Aturan(
    ['kecantikan', 'perawatan', 'kosmetik', 'makeup', 'skincare', 'parfum', 'beauty', 'cosmetic', 'fragrance', 'perfume', 'bodycare', 'haircare'],
    40, 25, 55,
    'Kecantikan: pembeli suka promo menengah sampai tinggi',
  ),
  _Aturan(
    ['pakaian', 'baju', 'kaos', 'hijab', 'busana', 'muslim', 'clothing', 'apparel', 'dress', 'jaket', 'celana', 'wanita', 'pria', 'women', 'men', 'fashion'],
    55, 35, 75,
    'Fashion: pembeli terbiasa dengan diskon besar',
  ),
  _Aturan(
    ['aksesoris', 'accessories', 'perhiasan', 'jewellery', 'jewelry', 'jam', 'watch', 'watches', 'kacamata', 'eyewear'],
    55, 35, 75,
    'Aksesoris & perhiasan: pembeli terbiasa dengan diskon besar',
  ),
  _Aturan(
    ['sepatu', 'shoes', 'footwear', 'sandal', 'tas', 'bag', 'bags', 'dompet', 'wallet', 'luggage', 'koper'],
    50, 30, 70,
    'Sepatu & tas: promo menengah sampai besar lazim',
  ),
  _Aturan(
    ['bayi', 'anak', 'mainan', 'baby', 'kids', 'toys', 'toy', 'ibu', 'maternity'],
    40, 25, 55,
    'Ibu, bayi & mainan: promo menengah sampai tinggi menarik',
  ),
  _Aturan(
    ['rumah', 'dapur', 'perabot', 'dekorasi', 'furnitur', 'furniture', 'taman', 'home', 'kitchen', 'decor', 'garden', 'living', 'appliances', 'tools', 'perkakas'],
    45, 25, 60,
    'Rumah tangga: diskon cukup besar efektif menarik klik',
  ),
  _Aturan(
    ['olahraga', 'outdoor', 'hobi', 'koleksi', 'sports', 'sport', 'hobby', 'collectibles', 'fitness', 'travel'],
    35, 20, 50,
    'Hobi & olahraga: diskon menengah',
  ),
  _Aturan(
    ['buku', 'books', 'book', 'alat tulis', 'stationery', 'office', 'kantor'],
    25, 10, 40,
    'Buku & alat tulis: diskon kecil sampai sedang',
  ),
  _Aturan(
    ['hewan', 'pet', 'pets', 'peliharaan', 'kucing', 'anjing'],
    30, 15, 45,
    'Perlengkapan hewan: diskon sedang',
  ),
  _Aturan(
    ['voucher', 'tiket', 'ticket', 'pulsa', 'digital', 'top-up', 'topup', 'game'],
    8, 2, 15,
    'Produk digital & voucher: margin tipis, diskon kecil saja',
  ),
];

/// Nilai bawaan kalau kategori tidak cocok dengan aturan mana pun.
const SaranCoret _umum = SaranCoret(
  pct: 35,
  min: 20,
  max: 50,
  alasan: 'Kategori umum: diskon menengah',
);

final RegExp _pemisahTingkat = RegExp(r'\s*[›>/]\s*');
final RegExp _bukanHuruf = RegExp(r'[^a-z0-9]+');

/// Saran untuk satu label kategori. null kalau [label] kosong.
SaranCoret? saranCoretKategori(String? label) {
  if (label == null || label.trim().isEmpty) return null;
  final tingkat = label.toLowerCase().split(_pemisahTingkat);
  _Aturan? terbaik;
  var skorTerbaik = 0;
  for (final a in _aturan) {
    var skor = 0;
    for (var i = 0; i < tingkat.length; i++) {
      final low = tingkat[i];
      final kata = low.split(_bukanHuruf).where((e) => e.isNotEmpty).toSet();
      var cocok = 0;
      for (final k in a.kata) {
        final ok = k.contains(' ') || k.length > 3 ? low.contains(k) : kata.contains(k);
        if (ok) cocok++;
      }
      // Tingkat paling dalam (spesifik) bobotnya paling besar.
      skor += cocok * (i + 1) * (i + 1);
    }
    if (skor > skorTerbaik) {
      skorTerbaik = skor;
      terbaik = a;
    }
  }
  if (terbaik == null) return _umum;
  return SaranCoret(pct: terbaik.pct, min: terbaik.min, max: terbaik.max, alasan: terbaik.nama);
}

/// Gabungan beberapa kategori (mis. produk-produk dalam satu paket bundling), dirata-rata
/// sesuai bobot (modal tiap produk). null kalau tidak ada kategori sama sekali.
SaranCoret? saranCoretGabungan(Iterable<({String? label, double bobot})> daftar) {
  var tp = 0.0, tmin = 0.0, tmax = 0.0, bobot = 0.0;
  final alasan = <String>{};
  for (final d in daftar) {
    final s = saranCoretKategori(d.label);
    if (s == null) continue;
    final w = max(1.0, d.bobot);
    tp += s.pct * w;
    tmin += s.min * w;
    tmax += s.max * w;
    bobot += w;
    alasan.add(s.alasan);
  }
  if (bobot == 0) return null;
  final pct = (((tp / bobot) / 5).round() * 5.0).clamp(1.0, kCoretMaks).toDouble();
  final lo = min(((tmin / bobot) / 5).round() * 5.0, pct);
  final hi = max(((tmax / bobot) / 5).round() * 5.0, pct);
  return SaranCoret(
    pct: pct,
    min: lo,
    max: hi,
    alasan: alasan.length == 1
        ? alasan.first
        : 'Campuran kategori: dirata-rata sesuai modal tiap produk',
  );
}
