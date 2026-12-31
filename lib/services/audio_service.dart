import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

class AudioService {
  AudioRecorder? _recorder;
  AudioPlayer? _player;

  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playerStateController = StreamController<PlayerState>.broadcast();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  String? _currentlyPlayingPath;
  String? get currentlyPlayingPath => _currentlyPlayingPath;

  AudioRecorder _ensureRecorder() {
    return _recorder ??= AudioRecorder();
  }

  AudioPlayer _ensurePlayer() {
    if (_player != null) return _player!;
    final p = AudioPlayer();
    _positionSub = p.onPositionChanged.listen((d) {
      if (!_positionController.isClosed) _positionController.add(d);
    });
    _durationSub = p.onDurationChanged.listen((d) {
      if (!_durationController.isClosed) _durationController.add(d);
    });
    _stateSub = p.onPlayerStateChanged.listen((s) {
      if (s == PlayerState.completed) _currentlyPlayingPath = null;
      if (!_playerStateController.isClosed) _playerStateController.add(s);
    });
    _player = p;
    return p;
  }

  Future<bool> startRecording(String outputPath) async {
    final rec = _ensureRecorder();
    final hasPerm = await rec.hasPermission();
    if (!hasPerm) return false;
    await rec.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
      ),
      path: outputPath,
    );
    return true;
  }

  Future<void> pauseRecording() async => _recorder?.pause();
  Future<void> resumeRecording() async => _recorder?.resume();

  Future<String?> stopRecording() async => _recorder?.stop();

  int _playRequestId = 0;

  Future<void> playFile(String path, {double rate = 1.0}) async {
    if (!await File(path).exists()) return;
    final requestId = ++_playRequestId;
    final p = _ensurePlayer();
    await p.stop();
    if (requestId != _playRequestId) return;
    _currentlyPlayingPath = path;
    try {
      await p.play(DeviceFileSource(path));
      await p.setPlaybackRate(rate);
    } catch (_) {
      if (requestId == _playRequestId) {
        _currentlyPlayingPath = null;
        await p.stop().catchError((_) {});
      }
      rethrow;
    }
  }

  Future<void> pausePlayback() async => _player?.pause();
  Future<void> resumePlayback() async => _player?.resume();

  Future<void> stopPlayback() async {
    _currentlyPlayingPath = null;
    await _player?.stop();
  }

  Future<void> seek(Duration pos) async => _player?.seek(pos);
  Future<void> setSpeed(double rate) async => _player?.setPlaybackRate(rate);

  Future<void> dispose() async {
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _stateSub?.cancel();
    await _positionController.close();
    await _durationController.close();
    await _playerStateController.close();
    await _recorder?.dispose();
    await _player?.dispose();
  }
}
