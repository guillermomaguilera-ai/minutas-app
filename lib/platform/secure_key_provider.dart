// Clave maestra guardada con las capacidades seguras del sistema operativo:
// Android Keystore (EncryptedSharedPreferences) y Windows DPAPI (Credential
// Locker), a través de flutter_secure_storage. Límites documentados en
// docs/PRIVACIDAD_Y_SEGURIDAD.md.

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/crypto/vault.dart';

class SecureStorageKeyProvider implements KeyProvider {
  SecureStorageKeyProvider();
  static const _name = 'minutas.master_key.v1';
  final _storage = const FlutterSecureStorage();
  List<int>? _cache;

  @override
  Future<List<int>> masterKey() async {
    if (_cache != null) return _cache!;
    final existing = await _storage.read(key: _name);
    if (existing != null) return _cache = base64Decode(existing);
    final k = randomBytes(32);
    await _storage.write(key: _name, value: base64Encode(k));
    return _cache = k;
  }
}
