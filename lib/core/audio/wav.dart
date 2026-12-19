// Lectura/escritura WAV PCM16 mono, reparación de encabezados y remuestreo.
// Formatos de importación soportados y documentados: WAV PCM 16 bits (cualquier
// frecuencia, mono o estéreo). Otros formatos (MP3, M4A, OGG) se rechazan con un
// mensaje claro; ver docs/IMPORTACION.md.

import 'dart:io';
import 'dart:typed_data';

class WavInfo {
  WavInfo({required this.sampleRate, required this.channels, required this.bitsPerSample, required this.dataOffset, required this.dataBytes});
  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final int dataOffset;
  final int dataBytes;
  int get frames => dataBytes ~/ (channels * bitsPerSample ~/ 8);
  int get durationMs => sampleRate == 0 ? 0 : frames * 1000 ~/ sampleRate;
}

class UnsupportedAudioFormat implements Exception {
  UnsupportedAudioFormat(this.message);
  final String message;
  @override
  String toString() => message;
}

Uint8List wavHeader({required int sampleRate, required int channels, required int dataBytes, int bits = 16}) {
  final b = ByteData(44);
  void str(int o, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  b.setUint32(4, 36 + dataBytes, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, channels, Endian.little);
  b.setUint32(24, sampleRate, Endian.little);
  b.setUint32(28, sampleRate * channels * bits ~/ 8, Endian.little);
  b.setUint16(32, channels * bits ~/ 8, Endian.little);
  b.setUint16(34, bits, Endian.little);
  str(36, 'data');
  b.setUint32(40, dataBytes, Endian.little);
  return b.buffer.asUint8List();
}

/// Analiza el encabezado. Si [fileLength] es mayor que lo declarado (grabación
/// interrumpida), [repairable] indica cuántos bytes reales hay.
WavInfo parseWav(Uint8List bytes, {int? fileLength, bool useAllData = false}) {
  if (bytes.length < 12) throw UnsupportedAudioFormat('Archivo demasiado corto o vacío.');
  final b = ByteData.sublistView(bytes);
  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    final head = String.fromCharCodes(bytes.sublist(0, 4));
    if (head.startsWith('ID3') || (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0)) {
      throw UnsupportedAudioFormat('MP3 no soportado en esta versión. Convierta a WAV PCM 16 bits.');
    }
    if (tag(4) == 'ftyp') throw UnsupportedAudioFormat('M4A/MP4 no soportado en esta versión. Convierta a WAV PCM 16 bits.');
    if (head == 'OggS') throw UnsupportedAudioFormat('OGG/Opus no soportado en esta versión. Convierta a WAV PCM 16 bits.');
    throw UnsupportedAudioFormat('El archivo no es un WAV válido.');
  }
  var o = 12;
  int? sr, ch, bits, fmtTag;
  while (o + 8 <= bytes.length) {
    final id = tag(o);
    var size = b.getUint32(o + 4, Endian.little);
    if (id == 'fmt ') {
      fmtTag = b.getUint16(o + 8, Endian.little);
      ch = b.getUint16(o + 10, Endian.little);
      sr = b.getUint32(o + 12, Endian.little);
      bits = b.getUint16(o + 22, Endian.little);
    } else if (id == 'data') {
      if (fmtTag == null) throw UnsupportedAudioFormat('WAV sin bloque de formato.');
      if (fmtTag != 1 && fmtTag != 0xFFFE) throw UnsupportedAudioFormat('WAV comprimido no soportado (sólo PCM).');
      if (bits != 16) throw UnsupportedAudioFormat('Sólo se admite WAV PCM de 16 bits (el archivo tiene $bits bits).');
      final available = (fileLength ?? bytes.length) - (o + 8);
      if (size == 0 || size > available || useAllData) size = available; // encabezado incompleto: usar lo disponible
      size -= size % (ch! * 2);
      return WavInfo(sampleRate: sr!, channels: ch, bitsPerSample: bits!, dataOffset: o + 8, dataBytes: size);
    }
    o += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw UnsupportedAudioFormat('WAV sin datos de audio.');
}

/// Lee un WAV como float32 mono a la frecuencia original.
(Float32List, int) readWavMono(File f) {
  final bytes = f.readAsBytesSync();
  final info = parseWav(bytes);
  final bd = ByteData.sublistView(bytes, info.dataOffset, info.dataOffset + info.dataBytes);
  final frames = info.frames;
  final out = Float32List(frames);
  for (var i = 0; i < frames; i++) {
    var acc = 0.0;
    for (var c = 0; c < info.channels; c++) {
      acc += bd.getInt16((i * info.channels + c) * 2, Endian.little) / 32768.0;
    }
    out[i] = acc / info.channels;
  }
  return (out, info.sampleRate);
}

Float32List resampleLinear(Float32List x, int from, int to) {
  if (from == to) return x;
  final n = (x.length * to / from).floor();
  final out = Float32List(n);
  final ratio = from / to;
  for (var i = 0; i < n; i++) {
    final pos = i * ratio;
    final j = pos.floor();
    final frac = pos - j;
    final a = x[j.clamp(0, x.length - 1)], b = x[(j + 1).clamp(0, x.length - 1)];
    out[i] = a + (b - a) * frac;
  }
  return out;
}

Uint8List floatToPcm16(Float32List x) {
  final b = ByteData(x.length * 2);
  for (var i = 0; i < x.length; i++) {
    b.setInt16(i * 2, (x[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

void writeWavMono(File f, Float32List x, int sampleRate) {
  final pcm = floatToPcm16(x);
  final out = BytesBuilder()
    ..add(wavHeader(sampleRate: sampleRate, channels: 1, dataBytes: pcm.length))
    ..add(pcm);
  f.writeAsBytesSync(out.toBytes(), flush: true);
}

/// Repara el encabezado de un WAV cuya escritura se interrumpió. Devuelve la duración recuperada.
int repairWavHeader(File f) {
  final raf = f.openSync(mode: FileMode.append);
  try {
    final len = raf.lengthSync();
    raf.setPositionSync(0);
    final head = raf.readSync(len < 4096 ? len : 4096);
    final info = parseWav(head, fileLength: len, useAllData: true);
    raf.setPositionSync(0);
    raf.writeFromSync(wavHeader(sampleRate: info.sampleRate, channels: info.channels, dataBytes: info.dataBytes));
    raf.truncateSync(44 + info.dataBytes);
    raf.flushSync();
    return info.durationMs;
  } finally {
    raf.closeSync();
  }
}

/// Nivel RMS y pico de un bloque PCM16 (para el vúmetro).
(double rms, double peak) levelPcm16(Uint8List chunk) {
  final bd = ByteData.sublistView(chunk);
  final n = chunk.length ~/ 2;
  if (n == 0) return (0, 0);
  var sum = 0.0, peak = 0.0;
  for (var i = 0; i < n; i++) {
    final v = bd.getInt16(i * 2, Endian.little) / 32768.0;
    sum += v * v;
    if (v.abs() > peak) peak = v.abs();
  }
  return ((sum / n).isNaN ? 0 : _sqrt(sum / n), peak);
}

double _sqrt(double v) {
  if (v <= 0) return 0;
  var x = v;
  for (var i = 0; i < 20; i++) {
    x = 0.5 * (x + v / x);
  }
  return x;
}
