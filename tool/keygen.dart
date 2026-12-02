// Jalankan SEKALI SAJA dari folder proyek:
//   dart run tool/keygen.dart
//
// Membuat sepasang kunci Ed25519:
//  - kunci PRIVAT disimpan di  %USERPROFILE%\sellulator-keys\sellulator_signing.key
//    (di luar folder proyek, jangan pernah di-commit atau dibagikan)
//  - kunci PUBLIK dicetak di layar: tempel ke update.dart
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' show Ed25519;

Future<void> main() async {
  final home =
      Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
  if (home == null) {
    stderr.writeln('Folder pengguna tidak ditemukan.');
    exit(1);
  }
  final sep = Platform.pathSeparator;
  final dir = Directory('$home${sep}sellulator-keys');
  final keyFile = File('${dir.path}${sep}sellulator_signing.key');

  if (await keyFile.exists()) {
    stderr.writeln('BERHENTI: kunci sudah ada di ${keyFile.path}');
    stderr.writeln('Menimpa kunci lama akan membuat semua pengguna tidak');
    stderr.writeln('bisa update. Hapus file itu manual hanya bila yakin.');
    exit(1);
  }

  await dir.create(recursive: true);

  final algo = Ed25519();
  final keyPair = await algo.newKeyPair();
  final seed = await keyPair.extractPrivateKeyBytes();
  final pub = await keyPair.extractPublicKey();

  await keyFile.writeAsString(base64Encode(seed));

  stdout.writeln('');
  stdout.writeln('Kunci privat disimpan di:');
  stdout.writeln('  ${keyFile.path}');
  stdout.writeln('');
  stdout.writeln('KUNCI PUBLIK (tempel ke _kSigningPublicKey di update.dart):');
  stdout.writeln('  ${base64Encode(pub.bytes)}');
  stdout.writeln('');
  stdout.writeln('PENTING: salin file kunci privat ke tempat aman (flashdisk).');
  stdout.writeln('Bila hilang, pengguna harus memasang ulang aplikasi manual.');
}
