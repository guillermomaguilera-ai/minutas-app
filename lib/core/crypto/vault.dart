// Cifrado de archivos y datos sensibles con AES-256-GCM (paquete `cryptography`).
// La clave maestra la provee el sistema operativo mediante [KeyProvider]
// (Android Keystore / Windows DPAPI a través de flutter_secure_storage).

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const _magic = [0x4D, 0x4E, 0x54, 0x31]; // "MNT1"

abstract class KeyProvider {
  /// Devuelve la clave maestra de 32 bytes; la crea si no existe.
  Future<List<int>> masterKey();
}

class InMemoryKeyProvider implements KeyProvider {
  InMemoryKeyProvider([List<int>? key]) : _key = key ?? randomBytes(32);
  final List<int> _key;
  @override
  Future<List<int>> masterKey() async => _key;
}

List<int> randomBytes(int n) {
  final r = Random.secure();
  return List<int>.generate(n, (_) => r.nextInt(256));
}

class Vault {
  Vault(this._keys);
  final KeyProvider _keys;
  final _aes = AesGcm.with256bits();
  SecretKey? _cached;

  Future<SecretKey> _key() async => _cached ??= SecretKey(await _keys.masterKey());

  Future<Uint8List> encrypt(List<int> plain) async => encryptWith(await _key(), plain);
  Future<Uint8List> decrypt(List<int> data) async => decryptWith(await _key(), data);

  Future<Uint8List> encryptWith(SecretKey key, List<int> plain) async {
    final nonce = _aes.newNonce();
    final box = await _aes.encrypt(plain, secretKey: key, nonce: nonce);
    return Uint8List.fromList([..._magic, ...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<Uint8List> decryptWith(SecretKey key, List<int> data) async {
    if (data.length < 4 + 12 + 16 || !_hasMagic(data)) {
      throw const FormatException('Datos cifrados inválidos o de otra versión.');
    }
    final nonce = data.sublist(4, 16);
    final mac = Mac(data.sublist(data.length - 16));
    final ct = data.sublist(16, data.length - 16);
    try {
      return Uint8List.fromList(await _aes.decrypt(SecretBox(ct, nonce: nonce, mac: mac), secretKey: key));
    } on SecretBoxAuthenticationError {
      throw const FormatException('No se pudo descifrar: contraseña o clave incorrecta, o archivo alterado.');
    }
  }

  static bool _hasMagic(List<int> d) => d[0] == _magic[0] && d[1] == _magic[1] && d[2] == _magic[2] && d[3] == _magic[3];

  /// Deriva una clave desde una contraseña (paquetes de traslado y respaldos).
  static Future<SecretKey> keyFromPassword(String password, List<int> salt, {int iterations = 210000}) =>
      Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  /// Clave de base de datos derivada de la maestra (hex), para SQLite3MultipleCiphers.
  Future<String> databaseKey() async {
    final k = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(secretKey: await _key(), info: utf8.encode('minutas-db-v1'), nonce: const []);
    final bytes = await k.extractBytes();
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// Codificación de embeddings (float32 LE) para almacenarlos cifrados.
Uint8List floatsToBytes(List<double> v) {
  final b = ByteData(v.length * 4);
  for (var i = 0; i < v.length; i++) {
    b.setFloat32(i * 4, v[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

List<double> bytesToFloats(List<int> bytes) {
  final b = ByteData.sublistView(Uint8List.fromList(bytes));
  return List<double>.generate(bytes.length ~/ 4, (i) => b.getFloat32(i * 4, Endian.little));
}
