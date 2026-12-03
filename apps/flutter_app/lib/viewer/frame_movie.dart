import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// A QuickTime PNG video track. Write frames straight to disk and retain only
// sample sizes and timestamps until the movie is finalized.
List<int> _u32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();
List<int> _u64(int v) => (ByteData(8)..setUint64(0, v)).buffer.asUint8List();
List<int> _u16(int v) => (ByteData(2)..setUint16(0, v)).buffer.asUint8List();
List<int> _zero(int n) => List.filled(n, 0);
List<int> _atom(String name, List<int> data) => [
  ..._u32(8 + data.length),
  ...ascii.encode(name),
  ...data,
];
final _matrix = [
  for (final n in [65536, 0, 0, 0, 65536, 0, 0, 0, 1 << 30]) ..._u32(n),
];

class FrameMovie {
  FrameMovie._(this.file, this._out);
  final File file;
  final RandomAccessFile _out;
  final _samples = <({int time, int size})>[];
  int _width = 0, _height = 0;
  final _clock = Stopwatch();
  static Future<FrameMovie> create(File file) async {
    final out = await file.open(mode: FileMode.write);
    await out.writeFrom([..._u32(1), ...ascii.encode('mdat'), ..._u64(0)]);
    return FrameMovie._(file, out);
  }

  Future<void> add(Uint8List png) async {
    if (_samples.isEmpty) {
      final header = ByteData.sublistView(png);
      _width = header.getUint32(16);
      _height = header.getUint32(20);
      _clock.start();
    }
    final time = _clock.elapsedMilliseconds;
    await _out.writeFrom(png);
    _samples.add((time: time, size: png.length));
  }

  Future<void> finish() async {
    try {
      if (_samples.isEmpty) throw StateError('录像没有收到画面');
      final end = await _out.position();
      final duration = _clock.elapsedMilliseconds + 1;
      final header = _atom('mvhd', [
        ..._zero(12),
        ..._u32(1000),
        ..._u32(duration),
        ..._u32(65536),
        ..._u16(256),
        ..._zero(10),
        ..._matrix,
        ..._zero(24),
        ..._u32(2),
      ]);
      final trackHeader = _atom('tkhd', [
        ..._u32(7),
        ..._zero(8),
        ..._u32(1),
        ..._zero(4),
        ..._u32(duration),
        ..._zero(16),
        ..._matrix,
        ..._u32(_width << 16),
        ..._u32(_height << 16),
      ]);
      final description = _atom('png ', [
        ..._zero(6),
        ..._u16(1),
        ..._zero(16),
        ..._u16(_width),
        ..._u16(_height),
        ..._u32(72 << 16),
        ..._u32(72 << 16),
        ..._zero(4),
        ..._u16(1),
        ..._zero(32),
        ..._u16(24),
        ..._u16(65535),
      ]);
      final samples = _atom('stbl', [
        ..._atom('stsd', [..._zero(4), ..._u32(1), ...description]),
        ..._atom('stts', [
          ..._zero(4),
          ..._u32(_samples.length),
          for (var i = 0; i < _samples.length; i++) ...[
            ..._u32(1),
            ..._u32(
              (i + 1 < _samples.length ? _samples[i + 1].time : duration) -
                  _samples[i].time,
            ),
          ],
        ]),
        ..._atom('stsc', [
          ..._zero(4),
          ..._u32(1),
          ..._u32(1),
          ..._u32(_samples.length),
          ..._u32(1),
        ]),
        ..._atom('stsz', [
          ..._zero(8),
          ..._u32(_samples.length),
          for (final s in _samples) ..._u32(s.size),
        ]),
        ..._atom('stco', [..._zero(4), ..._u32(1), ..._u32(16)]),
      ]);
      final media = _atom('mdia', [
        ..._atom('mdhd', [
          ..._zero(12),
          ..._u32(1000),
          ..._u32(duration),
          ..._zero(4),
        ]),
        ..._atom('hdlr', [
          ..._zero(4),
          ...ascii.encode('mhlrvide'),
          ..._zero(13),
        ]),
        ..._atom('minf', [
          ..._atom('vmhd', [..._u32(1), ..._zero(8)]),
          ..._atom(
            'dinf',
            _atom('dref', [..._zero(4), ..._u32(1), ..._atom('url ', _u32(1))]),
          ),
          ...samples,
        ]),
      ]);
      await _out.setPosition(8);
      await _out.writeFrom(_u64(end));
      await _out.setPosition(end);
      await _out.writeFrom(
        _atom('moov', [
          ...header,
          ..._atom('trak', [...trackHeader, ...media]),
        ]),
      );
    } finally {
      await _out.close();
      if (_samples.isEmpty) await file.delete();
    }
  }
}
