// Tanda tangani zip rilis. Jalankan dari folder proyek:
//   dart run tool/sign.dart "C:\path\sellulator-windows.zip" 1.0.5
//
// Hasil: file  sellulator-windows.zip.sig  di sebelah zip.
// Upload file .sig itu ke halaman Release di GitHub.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart'
    show Ed25519, KeyPairType, SimplePublicKey;

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln('Pemakaian: dart run tool/sign.dart <file.zip> <versi>');
    stderr.writeln('Contoh   : dart run tool/sign.dart "C:\\x\\sellulator-windows.zip" 1.0.5');
    exit(64);
  }

  final zip = File(args[0]);
  final version = args[1].replaceFirst(RegExp(r'^[vV]'), '');

  if (!await zip.exists()) {
    stderr.writeln('File tidak ditemukan: ${zip.path}');
    exit(1);
  }
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    stderr.writeln('Format versi harus X.Y.Z, contoh 1.0.5');
    exit(1);
  }

  final keyPath = Platform.environment['SELLULATOR_KEY'] ??
      '${Platform.environment['USERPROFILE'] ?? Platform.environment['HOME']}'
          '${Platform.pathSeparator}sellulator-keys'
          '${Platform.pathSeparator}sellulator_signing.key';
  final keyFile = File(keyPath);
  if (!await keyFile.exists()) {
    stderr.writeln('Kunci privat tidak ditemukan di: $keyPath');
    stderr.writeln('Jalankan dulu: dart run tool/keygen.dart');
    exit(1);
  }

  final seed = base64Decode((await keyFile.readAsString()).trim());
  final algo = Ed25519();
  final keyPair = await algo.newKeyPairFromSeed(seed);
  final pub = await keyPair.extractPublicKey();

  // Yang ditandatangani: nama + versi + hash zip. Versi ikut terikat supaya
  // zip lama tidak bisa dipasang sebagai versi baru.
  final digest = await crypto.sha256.bind(zip.openRead()).first;
  final hashHex = digest.toString();
  final message = utf8.encode('sellulator-update\n$version\n$hashHex');

  final sig = await algo.sign(message, keyPair: keyPair);

  // Cek sendiri bahwa tanda tangan sah sebelum disimpan.
  final ok = await algo.verify(
    message,
    signature: sig,
  );
  if (!ok) {
    stderr.writeln('Tanda tangan gagal diverifikasi. Jangan dipakai.');
    exit(1);
  }

  final sigFile = File('${zip.path}.sig');
  await sigFile.writeAsString(base64Encode(sig.bytes));

  final pubB64 = base64Encode(
    SimplePublicKey(pub.bytes, type: KeyPairType.ed25519).bytes,
  );

  stdout.writeln('');
  stdout.writeln('Selesai. Upload file ini ke Release v$version:');
  stdout.writeln('  ${sigFile.path}');
  stdout.writeln('SHA-256 zip : $hashHex');
  stdout.writeln('Kunci publik: $pubB64  (harus sama dengan di update.dart)');
}
