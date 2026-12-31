import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../models/study_models.dart';
import '../../services/audio_service.dart';
import '../../services/storage_service.dart';

class AudioRecorderBar extends StatefulWidget {
  const AudioRecorderBar({
    super.key,
    required this.notebook,
    required this.currentPageIndex,
    required this.storage,
    required this.audioService,
    required this.onRecordingAdded,
    required this.onRecordingDeleted,
    required this.onJumpToPage,
    required this.onClose,
  });

  final Notebook notebook;
  final int currentPageIndex;
  final StorageService storage;
  final AudioService audioService;
  final void Function(AudioRecording rec) onRecordingAdded;
  final void Function(AudioRecording rec) onRecordingDeleted;
  final void Function(int pageIndex) onJumpToPage;
  final VoidCallback onClose;

  @override
  State<AudioRecorderBar> createState() => AudioRecorderBarState();
}

class AudioRecorderBarState extends State<AudioRecorderBar> {
  static const _uuid = Uuid();

  bool _isRecording = false;
  bool _isPaused = false;
  int _elapsedMs = 0;
  int _recordStartPage = 0;
  String? _activeFileName;
  Timer? _timer;

  String? _playingId;
  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _playbackRate = 1.0;

  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;

  @override
  void initState() {
    super.initState();
    _posSub = widget.audioService.positionStream.listen((d) {
      if (mounted) setState(() => _position = d);
    });
    _durSub = widget.audioService.durationStream.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _stateSub = widget.audioService.playerStateStream.listen((s) {
      if (mounted) {
        setState(() {
          _playerState = s;
          if (s == PlayerState.completed || s == PlayerState.stopped) {
            _position = Duration.zero;
            _duration = Duration.zero;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    super.dispose();
  }

  bool _busy = false;
  String? _recordPageId;
  final _clock = Stopwatch();

  Future<bool> _run(Future<void> Function() operation) async {
    if (_busy || !mounted) return false;
    setState(() => _busy = true);
    try {
      await operation();
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Audio operation failed. Check microphone access and free space.',
            ),
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> finishRecording() => _run(() async {
    if (_isRecording) await _stopRec();
    if (mounted) await widget.audioService.stopPlayback();
  });

  Future<void> _startRec() async {
    final fileName = 'rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
    final file = await widget.storage.getAssetFile(
      widget.notebook.id,
      fileName,
    );
    if (!mounted) return;
    final service = widget.audioService;
    final ok = await service.startRecording(file.path);
    if (!mounted) {
      if (ok) await service.stopRecording();
      return;
    }
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Microphone permission denied or unavailable.'),
          ),
        );
      }
      return;
    }
    if (widget.notebook.pages.isEmpty) {
      await service.stopRecording();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No page available for this recording.')),
        );
      }
      return;
    }
    _activeFileName = fileName;
    _recordStartPage = widget.currentPageIndex.clamp(
      0,
      widget.notebook.pages.length - 1,
    );
    _recordPageId = widget.notebook.pages[_recordStartPage].id;
    _clock
      ..reset()
      ..start();
    _elapsedMs = 0;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_isRecording && !_isPaused && mounted) {
        setState(() => _elapsedMs = _clock.elapsedMilliseconds);
      }
    });
    setState(() {
      _isRecording = true;
      _isPaused = false;
    });
  }

  Future<void> _togglePauseRec() async {
    if (_isPaused) {
      await widget.audioService.resumeRecording();
    } else {
      await widget.audioService.pauseRecording();
    }
    if (!mounted) return;
    if (_isPaused) {
      _clock.start();
    } else {
      _clock.stop();
    }
    setState(() => _isPaused = !_isPaused);
  }

  Future<void> _stopRec() async {
    final fileName = _activeFileName;
    if (fileName == null) return;
    await widget.audioService.stopRecording();
    _clock.stop();
    _timer?.cancel();
    if (!mounted) return;
    final dur = _clock.elapsedMilliseconds;
    final file = await widget.storage.getAssetFile(
      widget.notebook.id,
      fileName,
    );
    final exists = await file.exists() && await file.length() > 0;
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _activeFileName = null;
      _elapsedMs = 0;
    });
    if (!exists) throw StateError('No recording saved');
    final pages = widget.notebook.pages;
    final linked = pages.indexWhere((p) => p.id == _recordPageId);
    _recordStartPage = pages.isEmpty
        ? 0
        : (linked < 0 ? _recordStartPage.clamp(0, pages.length - 1) : linked);
    final rec = AudioRecording(
      id: _uuid.v4(),
      title:
          'Lecture ${widget.notebook.recordings.length + 1} (Page ${_recordStartPage + 1})',
      fileName: fileName,
      durationMs: dur,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      pageIndex: _recordStartPage,
    );
    widget.onRecordingAdded(rec);
  }

  Future<void> _togglePlay(AudioRecording rec) async {
    final file = await widget.storage.getAssetFile(
      widget.notebook.id,
      rec.fileName,
    );
    if (!await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Audio file not found.')));
      }
      return;
    }

    if (!mounted) return;
    if (_playingId == rec.id && _playerState == PlayerState.playing) {
      await widget.audioService.pausePlayback();
      return;
    }
    if (_playingId == rec.id && _playerState == PlayerState.paused) {
      await widget.audioService.resumePlayback();
      return;
    }

    final prevPlayingId = _playingId;
    final prevDuration = _duration;
    setState(() {
      _playingId = rec.id;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    try {
      await widget.audioService.playFile(file.path, rate: _playbackRate);
    } catch (_) {
      if (mounted && _playingId == rec.id) {
        setState(() {
          _playingId = prevPlayingId == rec.id ? null : prevPlayingId;
          _duration = prevPlayingId == rec.id ? Duration.zero : prevDuration;
        });
      }
      rethrow;
    }
  }

  Future<void> _cycleSpeed() async {
    const speeds = [1.0, 1.25, 1.5, 2.0, 0.75];
    final nextIdx = (speeds.indexOf(_playbackRate) + 1) % speeds.length;
    final next = speeds[nextIdx];
    setState(() => _playbackRate = next);
    await widget.audioService.setSpeed(next);
  }

  String _fmt(int ms) {
    final totalSec = (ms / 1000).floor();
    final min = (totalSec ~/ 60).toString().padLeft(2, '0');
    final sec = (totalSec % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recordings = widget.notebook.recordings;

    return Material(
      elevation: 6,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 520.0),
          maxHeight: 300,
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.mic_rounded,
                  color: _isRecording ? Colors.red : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Lecture Audio Notes',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (_isRecording) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _fmt(_elapsedMs),
                      style: const TextStyle(
                        color: Colors.red,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: _isPaused ? 'Resume' : 'Pause',
                    onPressed: _busy ? null : () => _run(_togglePauseRec),
                    icon: Icon(_isPaused ? Icons.play_arrow : Icons.pause),
                  ),
                  const SizedBox(width: 4),
                  IconButton.filled(
                    style: IconButton.styleFrom(backgroundColor: Colors.red),
                    tooltip: 'Stop & Save',
                    onPressed: _busy ? null : () => _run(_stopRec),
                    icon: const Icon(Icons.stop_rounded, color: Colors.white),
                  ),
                ] else
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _run(_startRec),
                    icon: const Icon(
                      Icons.fiber_manual_record_rounded,
                      size: 16,
                    ),
                    label: const Text('Record'),
                  ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Close Audio Bar',
                  onPressed: _busy
                      ? null
                      : () async {
                          if (await finishRecording() && mounted) {
                            widget.onClose();
                          }
                        },
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            if (recordings.isNotEmpty) ...[
              const Divider(height: 16),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: recordings.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) {
                    final rec = recordings[idx];
                    final isCurrent = _playingId == rec.id;
                    final isPlaying =
                        isCurrent && _playerState == PlayerState.playing;
                    final totalMs = isCurrent && _duration.inMilliseconds > 0
                        ? _duration.inMilliseconds
                        : rec.durationMs;
                    final posMs = isCurrent ? _position.inMilliseconds : 0;

                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: _busy
                                    ? null
                                    : () => _run(() => _togglePlay(rec)),
                                icon: Icon(
                                  isPlaying
                                      ? Icons.pause_circle_filled_rounded
                                      : Icons.play_circle_filled_rounded,
                                  size: 28,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      rec.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    Text(
                                      '${_fmt(posMs)} / ${_fmt(totalMs)}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: Text('P.${rec.pageIndex + 1}'),
                                onPressed: () =>
                                    widget.onJumpToPage(rec.pageIndex),
                              ),
                              const SizedBox(width: 4),
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _run(_cycleSpeed),
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(40, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                ),
                                child: Text('${_playbackRate}x'),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                        final confirmed =
                                            await showDialog<bool>(
                                              context: context,
                                              builder: (ctx) => AlertDialog(
                                                title: const Text(
                                                  'Delete recording?',
                                                ),
                                                content: Text(rec.title),
                                                actions: [
                                                  TextButton(
                                                    onPressed: () =>
                                                        Navigator.pop(
                                                          ctx,
                                                          false,
                                                        ),
                                                    child: const Text('Cancel'),
                                                  ),
                                                  FilledButton(
                                                    onPressed: () =>
                                                        Navigator.pop(
                                                          ctx,
                                                          true,
                                                        ),
                                                    child: const Text('Delete'),
                                                  ),
                                                ],
                                              ),
                                            );
                                        if (!mounted || confirmed != true) {
                                          return;
                                        }
                                        if (isCurrent) {
                                          await widget.audioService
                                              .stopPlayback();
                                          if (mounted) {
                                            setState(() {
                                              _playingId = null;
                                              _position = Duration.zero;
                                              _duration = Duration.zero;
                                            });
                                          }
                                        }
                                        if (mounted) {
                                          widget.onRecordingDeleted(rec);
                                        }
                                      }),
                              ),
                            ],
                          ),
                          if (isCurrent && totalMs > 0)
                            Slider(
                              value: posMs.clamp(0, totalMs).toDouble(),
                              max: totalMs.toDouble(),
                              onChanged: (v) {
                                widget.audioService.seek(
                                  Duration(milliseconds: v.round()),
                                );
                              },
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ] else if (!_isRecording)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Record a voice note linked to the page where you start.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
