import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import '../models/lesson.dart';

class DeviceVault {
  DeviceVault._(this._box);
  final Box<Uint8List> _box;
  static const secure = FlutterSecureStorage();
  static const offlineAccountKey = 'pmti.offline.account';
  static final _cipher = AesGcm.with256bits();

  static Future<DeviceVault> open() async {
    if (!kIsWeb) {
      final folder = await getApplicationSupportDirectory();
      Hive.init(folder.path);
    }
    return DeviceVault._(await Hive.openBox<Uint8List>('pmti_vault'));
  }

  Future<SecretKey> _loadKey(String user) async {
    final label = 'pmti.encryption.$user';
    final existing = await secure.read(key: label);
    if (existing != null) return SecretKey(base64Decode(existing));
    final fresh = await _cipher.newSecretKey();
    await secure.write(
      key: label,
      value: base64Encode(await fresh.extractBytes()),
    );
    return fresh;
  }

  final Map<String, Future<SecretKey>> _keys = {};
  Future<SecretKey> _key(String user) => _keys.putIfAbsent(user, () async {
    try {
      return await _loadKey(user);
    } catch (_) {
      _keys.remove(user);
      rethrow;
    }
  });

  String _entry(String user, String name) => '$user/$name';

  Future<void> put(String user, String name, List<int> value) async {
    final entry = _entry(user, name);
    final encrypted = await _cipher.encrypt(
      value,
      secretKey: await _key(user),
      aad: utf8.encode(entry),
    );
    await _box.put(entry, encrypted.concatenation());
  }

  Future<Uint8List?> get(String user, String name) async {
    final entry = _entry(user, name);
    final value = _box.get(entry);
    if (value == null) return null;
    final encrypted = SecretBox.fromConcatenation(
      value,
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    return Uint8List.fromList(
      await _cipher.decrypt(
        encrypted,
        secretKey: await _key(user),
        aad: utf8.encode(entry),
      ),
    );
  }

  bool has(String user, String name) => _box.containsKey(_entry(user, name));
  Future<void> remove(String user, String name) =>
      _box.delete(_entry(user, name));

  Future<Json> getJson(String user, String name) async {
    final value = await get(user, name);
    return value == null
        ? {}
        : Map<String, dynamic>.from(jsonDecode(utf8.decode(value)) as Map);
  }

  Future<void> putJson(String user, String name, Json value) =>
      put(user, name, utf8.encode(jsonEncode(value)));
}
