// Reparación automática de la base al abrir: registro WAL de otra copia de la base
// (lo que ocurre si dos procesos escriben en copias distintas) y verificación de
// que se conserva una copia de seguridad y las reuniones consolidadas.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/db/database.dart';

void main() {
  test('base con WAL ajeno: se repara, hay respaldo y no se pierden reuniones consolidadas', () {
    final dir = Directory.systemTemp.createTempSync('minutas_rec');
    final path = '${dir.path}/minutas.db';
    const key = 'clave-de-prueba';
    // Estado consolidado con una reunión.
    var db = AppDatabase.open(path, encryptionKey: key);
    db.db.execute("INSERT INTO meetings (id, title, scheduled_at, status, created_at, updated_at) VALUES ('m1', 'Reunión consolidada', 0, 'draft', 0, 0)");
    db.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    db.close();
    // Otra copia de la misma base evoluciona por su lado y deja su WAL.
    final other = Directory('${dir.path}/otra')..createSync();
    File(path).copySync('${other.path}/minutas.db');
    final db2 = AppDatabase.open('${other.path}/minutas.db', encryptionKey: key);
    db2.db.execute('PRAGMA wal_autocheckpoint = 0');
    for (var i = 0; i < 200; i++) {
      db2.db.execute("INSERT INTO settings (key, value) VALUES ('k$i', '${'x' * 300}')");
    }
    db2.db.execute("DELETE FROM meetings");
    final wal = File('${other.path}/minutas.db-wal');
    expect(wal.existsSync(), isTrue);
    // Mientras db2 sigue abierta, se mezcla su WAL con la base original.
    // Primero la base original cambia por su lado (otro proceso), así el WAL ya no corresponde.
    db = AppDatabase.open(path, encryptionKey: key);
    db.db.execute('VACUUM');
    db.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    db.close();
    wal.copySync('$path-wal');
    final shm = File('${other.path}/minutas.db-shm');
    if (shm.existsSync()) shm.copySync('$path-shm');
    db2.close();

    final (fixed, notice) = AppDatabase.openChecked(path, encryptionKey: key, backupDir: () => Directory('${dir.path}/respaldo'));
    final titles = fixed.db.select('SELECT title FROM meetings').map((r) => r['title']).toList();
    expect(notice, isNotNull, reason: 'el WAL ajeno daña la base: debe repararse');
    expect(titles, contains('Reunión consolidada'));
    expect(File('${dir.path}/respaldo/minutas.db').existsSync(), isTrue, reason: 'debe quedar copia antes de reparar');
    expect(File('${dir.path}/respaldo/minutas.db-wal').existsSync(), isTrue);
    expect(fixed.quickCheck(), isNull);
    fixed.close();
    dir.deleteSync(recursive: true);
  });

  test('base sana: se abre sin avisos ni respaldos', () {
    final dir = Directory.systemTemp.createTempSync('minutas_rec2');
    final path = '${dir.path}/minutas.db';
    AppDatabase.open(path, encryptionKey: 'k').close();
    final (db, notice) = AppDatabase.openChecked(path, encryptionKey: 'k', backupDir: () => Directory('${dir.path}/respaldo'));
    expect(notice, isNull);
    expect(Directory('${dir.path}/respaldo').existsSync(), isFalse);
    db.close();
    dir.deleteSync(recursive: true);
  });

  test('página dañada en la base sin WAL: no se borra nada y se informa la copia', () {
    final dir = Directory.systemTemp.createTempSync('minutas_rec3');
    final path = '${dir.path}/minutas.db';
    final db = AppDatabase.open(path, encryptionKey: 'k');
    for (var i = 0; i < 300; i++) {
      db.db.execute("INSERT INTO settings (key, value) VALUES ('k$i', '${'y' * 200}')");
    }
    db.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    db.close();
    final raf = File(path).openSync(mode: FileMode.append);
    raf.setPositionSync(4096 * 3 + 100);
    raf.writeFromSync(List.filled(64, 0x5A));
    raf.closeSync();
    final before = File(path).lengthSync();
    try {
      final (d, n) = AppDatabase.openChecked(path, encryptionKey: 'k', backupDir: () => Directory('${dir.path}/respaldo'));
      d.close();
      fail('debía informar daño, aviso: $n');
    } on DatabaseDamaged catch (e) {
      expect(File('${e.backupPath}/minutas.db').lengthSync(), before);
      expect(File(path).existsSync(), isTrue, reason: 'nunca se borra la base');
    }
    dir.deleteSync(recursive: true);
  });
}
