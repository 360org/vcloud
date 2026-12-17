import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:video_player/video_player.dart';

import '../theme/chat_v2_theme.dart';

/// Kết quả trả về từ màn hình Camera hợp nhất (ảnh hoặc video).
class ChatV2CameraResult {
  const ChatV2CameraResult({
    required this.file,
    required this.isVideo,
  });

  final XFile file;
  final bool isVideo;
}

/// Màn hình Camera kiểu Messenger / Zalo:
/// - Chạm nút chụp: chụp ảnh
/// - Nhấn giữ nút chụp: quay video (tối đa 60 giây) kèm vòng tiến độ đỏ
class ChatV2CameraScreen extends StatefulWidget {
  const ChatV2CameraScreen({
    super.key,
    this.maxVideoDuration = const Duration(seconds: 60),
    this.camerasLoader,
  });

  final Duration maxVideoDuration;

  /// Cho phép inject danh sách camera giả lập trong unit/widget test.
  final Future<List<CameraDescription>> Function()? camerasLoader;

  static Future<ChatV2CameraResult?> open(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push<ChatV2CameraResult>(
      MaterialPageRoute<ChatV2CameraResult>(
        fullscreenDialog: true,
        builder: (_) => const ChatV2CameraScreen(),
      ),
    );
  }

  /// Định dạng mm:ss cho bộ đếm thời gian quay video.
  static String formatDuration(Duration d) {
    final totalSeconds = d.inSeconds.clamp(0, 3599);
    final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  /// Tính tiến độ [0.0..1.0] cho vòng tròn quay video.
  static double computeProgress(Duration elapsed, Duration maxDuration) {
    if (maxDuration.inMilliseconds <= 0) return 0.0;
    return (elapsed.inMilliseconds / maxDuration.inMilliseconds).clamp(0.0, 1.0);
  }

  @override
  State<ChatV2CameraScreen> createState() => _ChatV2CameraScreenState();
}

class _ChatV2CameraScreenState extends State<ChatV2CameraScreen>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const [];
  int _selectedCameraIndex = 0;
  CameraController? _controller;
  bool _isInitializing = true;
  String? _errorMessage;
  bool _permissionDenied = false;

  FlashMode _flashMode = FlashMode.off;
  bool _isTakingPhoto = false;
  bool _isRecording = false;
  bool _isStoppingRecording = false;
  Duration _recordingElapsed = Duration.zero;
  Timer? _recordTimer;

  // Preview state sau khi chụp/quay xong
  ChatV2CameraResult? _capturedResult;
  VideoPlayerController? _previewVideoController;
  bool _previewMuted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCameras();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _recordTimer = null;
    _disposePreviewVideo();
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    if (state == AppLifecycleState.inactive) {
      _recordTimer?.cancel();
      _recordTimer = null;
      _isRecording = false;
      controller.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed && _capturedResult == null) {
      _setupCameraController(_selectedCameraIndex);
    }
  }

  void _disposePreviewVideo() {
    final vc = _previewVideoController;
    _previewVideoController = null;
    if (vc != null) {
      vc.pause();
      vc.dispose();
    }
  }

  Future<void> _initCameras() async {
    if (!mounted) return;
    setState(() {
      _isInitializing = true;
      _errorMessage = null;
      _permissionDenied = false;
    });

    try {
      if (!kIsWeb && widget.camerasLoader == null) {
        final camStatus = await Permission.camera.request();
        if (!camStatus.isGranted) {
          if (!mounted) return;
          setState(() {
            _isInitializing = false;
            _permissionDenied = true;
            _errorMessage = 'Ứng dụng cần quyền Máy ảnh để chụp ảnh và quay video.';
          });
          return;
        }
        // Xin quyền micro trước để quay video có tiếng (nếu từ chối vẫn cho chụp ảnh)
        await Permission.microphone.request();
      }

      final loader = widget.camerasLoader ?? availableCameras;
      final cameras = await loader();
      if (!mounted) return;

      if (cameras.isEmpty) {
        setState(() {
          _isInitializing = false;
          _errorMessage = 'Không tìm thấy máy ảnh khả dụng trên thiết bị này.';
        });
        return;
      }

      _cameras = cameras;
      // Ưu tiên camera sau làm mặc định
      final backIdx = cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _selectedCameraIndex = backIdx >= 0 ? backIdx : 0;
      await _setupCameraController(_selectedCameraIndex);
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] _initCameras error: $e');
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorMessage = 'Không thể khởi động máy ảnh. Vui lòng thử lại.';
      });
    }
  }

  Future<void> _setupCameraController(int cameraIndex) async {
    if (_cameras.isEmpty || cameraIndex < 0 || cameraIndex >= _cameras.length) {
      return;
    }
    final oldController = _controller;
    _controller = null;
    if (oldController != null) {
      await oldController.dispose();
    }

    final controller = CameraController(
      _cameras[cameraIndex],
      ResolutionPreset.high,
      enableAudio: true,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await controller.initialize();
      try {
        await controller.setFlashMode(_flashMode);
      } catch (_) {
        // Một số camera trước/emulator không hỗ trợ flash
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _isInitializing = false;
        _errorMessage = null;
      });
    } on CameraException catch (e) {
      debugPrint('[ChatV2CameraScreen] CameraException: ${e.code} - ${e.description}');
      await controller.dispose();
      if (!mounted) return;
      final denied = e.code.toLowerCase().contains('access') ||
          e.code.toLowerCase().contains('permission');
      setState(() {
        _isInitializing = false;
        _permissionDenied = denied;
        _errorMessage = denied
            ? 'Ứng dụng chưa được cấp quyền Máy ảnh. Vui lòng bật trong Cài đặt.'
            : 'Không thể khởi động máy ảnh (${e.code}).';
      });
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] init controller error: $e');
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _isInitializing = false;
        _errorMessage = 'Không thể khởi động máy ảnh. Vui lòng thử lại.';
      });
    }
  }

  Future<void> _toggleCamera() async {
    if (_cameras.length < 2 || _isRecording || _isTakingPhoto) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isInitializing = true;
      _selectedCameraIndex = (_selectedCameraIndex + 1) % _cameras.length;
    });
    await _setupCameraController(_selectedCameraIndex);
  }

  Future<void> _cycleFlashMode() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    HapticFeedback.selectionClick();
    final nextMode = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.always,
      _ => FlashMode.off,
    };
    try {
      await controller.setFlashMode(nextMode);
      if (mounted) {
        setState(() => _flashMode = nextMode);
      }
    } catch (_) {
      // Bỏ qua nếu thiết bị không hỗ trợ flash
    }
  }

  Future<void> _handleTapCapturePhoto() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isRecording ||
        _isTakingPhoto) {
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() => _isTakingPhoto = true);

    try {
      final XFile photo = await controller.takePicture();
      if (!mounted) return;
      setState(() {
        _isTakingPhoto = false;
        _capturedResult = ChatV2CameraResult(file: photo, isVideo: false);
      });
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] takePicture error: $e');
      if (!mounted) return;
      setState(() => _isTakingPhoto = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể chụp ảnh. Vui lòng thử lại.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleStartVideoRecording() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isRecording ||
        _isTakingPhoto ||
        _isStoppingRecording) {
      return;
    }

    HapticFeedback.heavyImpact();
    try {
      await controller.prepareForVideoRecording();
    } catch (_) {}

    try {
      await controller.startVideoRecording();
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _recordingElapsed = Duration.zero;
      });

      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(milliseconds: 100), (timer) {
        if (!mounted || !_isRecording) {
          timer.cancel();
          return;
        }
        final next = _recordingElapsed + const Duration(milliseconds: 100);
        if (next >= widget.maxVideoDuration) {
          setState(() => _recordingElapsed = widget.maxVideoDuration);
          _handleStopVideoRecording();
        } else {
          setState(() => _recordingElapsed = next);
        }
      });
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] startVideoRecording error: $e');
      if (!mounted) return;
      setState(() => _isRecording = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể bắt đầu quay video.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleStopVideoRecording() async {
    final controller = _controller;
    if (controller == null || !_isRecording || _isStoppingRecording) return;

    _isStoppingRecording = true;
    _recordTimer?.cancel();
    _recordTimer = null;

    try {
      final XFile video = await controller.stopVideoRecording();
      if (!mounted) return;

      // Nếu quay quá ngắn (< 400ms), tránh video lỗi khung hình
      if (_recordingElapsed.inMilliseconds < 400) {
        setState(() {
          _isRecording = false;
          _isStoppingRecording = false;
          _recordingElapsed = Duration.zero;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Nhấn giữ lâu hơn một chút để quay video, hoặc chạm để chụp ảnh.'),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }

      final result = ChatV2CameraResult(file: video, isVideo: true);
      await _initPreviewVideo(video);
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isStoppingRecording = false;
        _capturedResult = result;
      });
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] stopVideoRecording error: $e');
      if (!mounted) return;
      setState(() {
        _isRecording = false;
        _isStoppingRecording = false;
        _recordingElapsed = Duration.zero;
      });
    }
  }

  Future<void> _initPreviewVideo(XFile video) async {
    _disposePreviewVideo();
    if (kIsWeb) return;
    final vc = VideoPlayerController.file(File(video.path));
    try {
      await vc.initialize();
      await vc.setLooping(true);
      await vc.setVolume(_previewMuted ? 0 : 1);
      await vc.play();
      if (!mounted) {
        await vc.dispose();
        return;
      }
      _previewVideoController = vc;
    } catch (e) {
      debugPrint('[ChatV2CameraScreen] preview video init error: $e');
      await vc.dispose();
    }
  }

  void _handleRetake() {
    HapticFeedback.lightImpact();
    _disposePreviewVideo();
    setState(() {
      _capturedResult = null;
      _recordingElapsed = Duration.zero;
      _previewMuted = false;
    });
  }

  void _handleConfirmSend() {
    final result = _capturedResult;
    if (result == null) return;
    HapticFeedback.lightImpact();
    Navigator.of(context).pop(result);
  }

  IconData get _flashIcon => switch (_flashMode) {
        FlashMode.always => LucideIcons.zap,
        FlashMode.auto => LucideIcons.sparkles,
        _ => LucideIcons.zapOff,
      };

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: _capturedResult != null
            ? _buildPreviewView(_capturedResult!)
            : _buildCameraView(),
      ),
    );
  }

  Widget _buildCameraView() {
    final controller = _controller;
    final isReady = controller != null && controller.value.isInitialized;
    final progress = ChatV2CameraScreen.computeProgress(
      _recordingElapsed,
      widget.maxVideoDuration,
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Live camera viewfinder
        if (isReady)
          GestureDetector(
            onTapUp: (details) {
              final box = context.findRenderObject() as RenderBox?;
              if (box == null) return;
              final offset = Offset(
                (details.localPosition.dx / box.size.width).clamp(0.0, 1.0),
                (details.localPosition.dy / box.size.height).clamp(0.0, 1.0),
              );
              try {
                controller.setFocusPoint(offset);
              } catch (_) {}
            },
            child: Center(
              child: CameraPreview(controller),
            ),
          )
        else if (_isInitializing)
          const Center(
            child: CircularProgressIndicator(color: Colors.white),
          )
        else
          _buildErrorState(),

        // 2. Top controls (Close, Recording timer, Flash, Switch camera)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  _CircleOverlayButton(
                    icon: LucideIcons.x,
                    tooltip: 'Đóng',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  if (_isRecording)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            ChatV2CameraScreen.formatDuration(_recordingElapsed),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Spacer(),
                  if (isReady && !_isRecording) ...[
                    _CircleOverlayButton(
                      icon: _flashIcon,
                      tooltip: 'Đèn flash',
                      onTap: _cycleFlashMode,
                    ),
                    if (_cameras.length > 1) ...[
                      const SizedBox(width: 10),
                      _CircleOverlayButton(
                        icon: LucideIcons.refreshCw,
                        tooltip: 'Đổi camera',
                        onTap: _toggleCamera,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),

        // 3. Bottom shutter bar (Tap = Photo, Hold = Video)
        if (isReady)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 28, top: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _isRecording
                            ? 'Thả tay để dừng quay'
                            : 'Chạm để chụp · Nhấn giữ để quay',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    GestureDetector(
                      onTap: _handleTapCapturePhoto,
                      onLongPressStart: (_) => _handleStartVideoRecording(),
                      onLongPressEnd: (_) => _handleStopVideoRecording(),
                      onLongPressCancel: _handleStopVideoRecording,
                      child: _CameraShutterButton(
                        isRecording: _isRecording,
                        isTakingPhoto: _isTakingPhoto,
                        progress: progress,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.cameraOff,
              color: Colors.white70,
              size: 48,
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage ?? 'Không thể mở máy ảnh.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  child: const Text('Đóng'),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _permissionDenied ? openAppSettings : _initCameras,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: ChatV2Colors.accentLight,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(_permissionDenied ? 'Mở Cài đặt' : 'Thử lại'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewView(ChatV2CameraResult result) {
    final vc = _previewVideoController;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!result.isVideo)
          Center(
            child: Image.file(
              File(result.file.path),
              fit: BoxFit.contain,
            ),
          )
        else if (vc != null && vc.value.isInitialized)
          GestureDetector(
            onTap: () {
              setState(() {
                if (vc.value.isPlaying) {
                  vc.pause();
                } else {
                  vc.play();
                }
              });
            },
            child: Center(
              child: AspectRatio(
                aspectRatio: vc.value.aspectRatio,
                child: VideoPlayer(vc),
              ),
            ),
          )
        else
          const Center(
            child: CircularProgressIndicator(color: Colors.white),
          ),

        // Top bar on preview
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  _CircleOverlayButton(
                    icon: LucideIcons.arrowLeft,
                    tooltip: result.isVideo ? 'Quay lại' : 'Chụp lại',
                    onTap: _handleRetake,
                  ),
                  const Spacer(),
                  if (result.isVideo && vc != null)
                    _CircleOverlayButton(
                      icon: _previewMuted
                          ? LucideIcons.volumeX
                          : LucideIcons.volume2,
                      tooltip: _previewMuted ? 'Bật tiếng' : 'Tắt tiếng',
                      onTap: () {
                        setState(() {
                          _previewMuted = !_previewMuted;
                          vc.setVolume(_previewMuted ? 0 : 1);
                        });
                      },
                    ),
                ],
              ),
            ),
          ),
        ),

        // Bottom confirm bar (Retake / Send)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.78),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _handleRetake,
                    icon: const Icon(LucideIcons.rotateCcw, size: 18),
                    label: Text(result.isVideo ? 'Quay lại' : 'Chụp lại'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                  ),
                  const Spacer(),
                  ElevatedButton.icon(
                    onPressed: _handleConfirmSend,
                    icon: const Icon(LucideIcons.send, size: 18),
                    label: const Text('Gửi'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ChatV2Colors.accentLight,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CircleOverlayButton extends StatelessWidget {
  const _CircleOverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}

class _CameraShutterButton extends StatelessWidget {
  const _CameraShutterButton({
    required this.isRecording,
    required this.isTakingPhoto,
    required this.progress,
  });

  final bool isRecording;
  final bool isTakingPhoto;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final outerSize = isRecording ? 88.0 : 76.0;
    final innerSize = isRecording ? 32.0 : (isTakingPhoto ? 54.0 : 60.0);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: outerSize,
      height: outerSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(outerSize, outerSize),
            painter: _ShutterRingPainter(
              progress: isRecording ? progress : 0,
              isRecording: isRecording,
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            width: innerSize,
            height: innerSize,
            decoration: BoxDecoration(
              color: isRecording ? const Color(0xFFEF4444) : Colors.white,
              borderRadius: BorderRadius.circular(isRecording ? 8 : 32),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShutterRingPainter extends CustomPainter {
  const _ShutterRingPainter({
    required this.progress,
    required this.isRecording,
  });

  final double progress;
  final bool isRecording;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 3;

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: isRecording ? 0.35 : 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5;
    canvas.drawCircle(center, radius, trackPaint);

    if (isRecording && progress > 0) {
      final progressPaint = Paint()
        ..color = const Color(0xFFEF4444)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_ShutterRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isRecording != isRecording;
  }
}
