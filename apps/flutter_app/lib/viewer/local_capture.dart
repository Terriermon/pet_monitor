import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';

import 'frame_movie.dart';

class LocalCapture {
  LocalCapture(this.track, this.report);
  final MediaStreamTrack track;
  final void Function(String) report;
  FrameMovie? _movie;
  MediaRecorder? _recorder;
  File? _recordedFile;
  Timer? _timer;
  Future<void>? _writing;
  Future<Uint8List>? _frame;

  bool get recording => _movie != null || _recorder != null;

  Future<File> _file(String ext) async {
    final documents = await getApplicationDocumentsDirectory();
    final dir = await Directory(
      '${documents.path}/Pet Monitor',
    ).create(recursive: true);
    return File('${dir.path}/${DateTime.now().microsecondsSinceEpoch}.$ext');
  }

  Future<Uint8List> _read() => _frame ??= track
      .captureFrame()
      .timeout(const Duration(seconds: 3))
      .then((b) => b.asUint8List())
      .whenComplete(() => _frame = null);

  Future<void> screenshot() async {
    final frame = await _read();
    final jpeg = frame.length > 2 && frame[0] == 0xff && frame[1] == 0xd8;
    final file = await _file(jpeg ? 'jpg' : 'png');
    await file.writeAsBytes(frame);
    report('截图已保存到 ${file.path}');
  }

  Future<void> start() async {
    if (Platform.isAndroid || Platform.isIOS) {
      final file = await _file('mp4');
      final recorder = MediaRecorder();
      await recorder.start(
        file.path,
        videoTrack: track,
        audioChannel: RecorderAudioChannel.OUTPUT,
      );
      _recorder = recorder;
      _recordedFile = file;
      report('正在录像');
      return;
    }
    final first = await _read();
    final movie = _movie = await FrameMovie.create(await _file('mov'));
    await movie.add(first);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_writing != null) return;
      _writing = _read()
          .then(movie.add)
          .catchError((Object _) {
            _timer?.cancel();
            report('画面采集中断，请停止并保存录像');
          })
          .whenComplete(() => _writing = null);
    });
    report('正在录像');
  }

  Future<void> stop() async {
    final recorder = _recorder;
    if (recorder != null) {
      _recorder = null;
      await recorder.stop();
      report('录像已保存到 ${_recordedFile!.path}');
      _recordedFile = null;
      return;
    }
    _timer?.cancel();
    await _writing;
    final movie = _movie;
    _movie = null;
    if (movie == null) return;
    await movie.finish();
    report('录像已保存到 ${movie.file.path}');
  }
}
