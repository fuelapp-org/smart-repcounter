import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/workout_viewmodel.dart';
import 'widgets/pose_overlay_painter.dart';

/// Schermata fotocamera CameraX/AVFoundation integrata con WebSocket `/ws/analyze`.
class CameraView extends StatefulWidget {
  const CameraView({super.key});

  @override
  State<CameraView> createState() => _CameraViewState();
}

class _CameraViewState extends State<CameraView> with WidgetsBindingObserver {
  late final WorkoutViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    _viewModel = context.read<WorkoutViewModel>();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _viewModel.initializeCamera();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_viewModel.disposeCamera());
    } else if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_viewModel.initializeCamera());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_viewModel.disposeCamera(notify: false));
    unawaited(_viewModel.disconnectWebSocket(notify: false));
    super.dispose();
  }

  Future<void> _showBackendDialog(
    BuildContext context,
    WorkoutViewModel vm,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _BackendConfigDialog(initialUrl: vm.wsUrl),
    );
  }

  Future<void> _handleEndSession(
    BuildContext context,
    WorkoutViewModel vm,
  ) async {
    await vm.endSession();
    if (!context.mounted) return;
    final message = vm.summaryNotification;
    if (message != null && message.isNotEmpty) {
      final saved = vm.lastSummarySaved;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: saved ? Colors.green.shade700 : Colors.orange.shade800,
          behavior: SnackBarBehavior.floating,
        ),
      );
      vm.clearSummaryNotification();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final exercise = vm.selectedExercise;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(exercise?.name ?? 'Sessione'),
        actions: [
          IconButton(
            onPressed: vm.toggleSound,
            tooltip: vm.isSoundEnabled ? 'Silenzia suoni' : 'Attiva suoni',
            icon: Icon(
              vm.isSoundEnabled
                  ? Icons.volume_up_outlined
                  : Icons.volume_off_outlined,
            ),
          ),
          IconButton(
            onPressed: () => _showBackendDialog(context, vm),
            tooltip: 'Configura WebSocket',
            icon: Icon(
              vm.isWsConnected ? Icons.cloud_done : Icons.cloud_off_outlined,
              color: vm.isWsConnected ? Colors.green : null,
            ),
          ),
          if (vm.canSwitchCamera)
            IconButton(
              onPressed: vm.isCameraLoading ? null : vm.switchCamera,
              tooltip: 'Cambia fotocamera',
              icon: const Icon(Icons.cameraswitch_outlined),
            ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!vm.isBodyInFrame) ...[
                _BannerCard(
                  icon: Icons.warning_amber_rounded,
                  text:
                      vm.framingWarningMessage ??
                      WorkoutViewModel.framingAlertText,
                  backgroundColor: const Color(0xFFFEF08A),
                  foregroundColor: const Color(0xFF713F12),
                ),
                const SizedBox(height: 8),
              ] else if (vm.wsError != null) ...[
                _BannerCard(
                  icon: Icons.warning_amber_rounded,
                  text: vm.wsError!,
                  backgroundColor: colorScheme.errorContainer,
                  foregroundColor: colorScheme.onErrorContainer,
                ),
                const SizedBox(height: 8),
              ] else if (vm.liveFeedback.isNotEmpty) ...[
                _BannerCard(
                  icon: Icons.record_voice_over_outlined,
                  text: '${vm.liveState}: ${vm.liveFeedback}',
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.onPrimaryContainer,
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ColoredBox(
                    color: Colors.black87,
                    child: _buildCameraBody(vm, textTheme),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (vm.isSessionRunning) ...[
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: vm.pauseSession,
                        icon: const Icon(Icons.pause, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Pausa',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: colorScheme.error,
                          foregroundColor: colorScheme.onError,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: vm.isSavingSummary
                            ? null
                            : () => _handleEndSession(context, vm),
                        icon: vm.isSavingSummary
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.stop, size: 18),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            vm.isSavingSummary ? 'Salvataggio...' : 'Termina',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                  ] else if (vm.isSessionPaused) ...[
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: (vm.isCameraReady && !vm.isSavingSummary)
                            ? vm.startSession
                            : null,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Riprendi',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          foregroundColor: colorScheme.error,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: vm.isSavingSummary
                            ? null
                            : () => _handleEndSession(context, vm),
                        icon: vm.isSavingSummary
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.stop, size: 18),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            vm.isSavingSummary ? 'Salvataggio...' : 'Termina',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                  ] else
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: vm.isCameraReady ? vm.startSession : null,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Inizia',
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () => _showBackendDialog(context, vm),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        vm.isWsConnected ? 'WS ON' : 'WS OFF',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _MetricItem(
                            label: 'Ripetizioni',
                            value: '${vm.liveReps}',
                          ),
                          _MetricItem(
                            label: 'Errori',
                            value: '${vm.liveErrors}',
                          ),
                          if (vm.isWsConnected)
                            _MetricItem(
                              label: 'RTT ms',
                              value: vm.lastRttMs != null
                                  ? vm.lastRttMs!.toStringAsFixed(0)
                                  : '-',
                            )
                          else
                            _MetricItem(
                              label: 'FPS locali',
                              value: vm.isLocalStreamActive
                                  ? vm.localFps.toStringAsFixed(1)
                                  : '-',
                            ),
                          _MetricItem(
                            label: 'Rete',
                            value: vm.isWsConnected
                                ? (vm.activeModeUsed ?? 'LIVE')
                                : 'Offline',
                            valueColor: vm.isWsConnected
                                ? Colors.green
                                : colorScheme.primary,
                          ),
                        ],
                      ),
                      if (vm.lastInferenceMs != null ||
                          vm.lastFrameResolution != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _buildDetailLine(vm),
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildDetailLine(WorkoutViewModel vm) {
    final parts = <String>[];
    if (vm.lastFrameResolution != null) {
      parts.add('Frame ${vm.lastFrameResolution}');
    }
    if (vm.lastInferenceMs != null) {
      parts.add('Inf ${vm.lastInferenceMs!.toStringAsFixed(1)} ms');
    }
    if (vm.lastNetworkOverheadMs != null) {
      parts.add('Net ${vm.lastNetworkOverheadMs!.toStringAsFixed(0)} ms');
    }
    if (vm.lastPayloadBytes != null) {
      final kb = vm.lastPayloadBytes! / 1024;
      parts.add('${kb.toStringAsFixed(1)} KB');
    }
    if (vm.droppedFrames > 0) {
      parts.add('Drop ${vm.droppedFrames}');
    }
    return parts.join(' • ');
  }

  Widget _buildCameraBody(WorkoutViewModel vm, TextTheme textTheme) {
    final poseResult = vm.lastPoseResult;

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildCameraPreviewOrPlaceholder(vm, textTheme),
        if (poseResult != null)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: PoseOverlayPainter(
                  result: poseResult,
                  exerciseType: vm.selectedExerciseType,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCameraPreviewOrPlaceholder(
    WorkoutViewModel vm,
    TextTheme textTheme,
  ) {
    if (vm.isCameraLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text(
              'Inizializzazione fotocamera...',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    final error = vm.cameraError;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_outlined,
                size: 56,
                color: Colors.white70,
              ),
              const SizedBox(height: 12),
              Text(
                error,
                style: textTheme.bodyMedium?.copyWith(color: Colors.white),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: vm.initializeCamera,
                icon: const Icon(Icons.refresh),
                label: const Text('Riprova'),
              ),
            ],
          ),
        ),
      );
    }

    final controller = vm.cameraController;
    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: Text(
          'Fotocamera non attiva',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }

    return Center(child: CameraPreview(controller));
  }
}

class _BackendConfigDialog extends StatefulWidget {
  const _BackendConfigDialog({required this.initialUrl});

  final String initialUrl;

  @override
  State<_BackendConfigDialog> createState() => _BackendConfigDialogState();
}

class _BackendConfigDialogState extends State<_BackendConfigDialog> {
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final liveVm = context.watch<WorkoutViewModel>();
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Backend WebSocket'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(
                labelText: 'URL WebSocket (/ws/analyze)',
                hintText: 'ws://10.0.2.2:8080/ws/analyze',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Emulatore Android: ws://10.0.2.2:8080/ws/analyze\n'
              'LAN Edge: ws://<IP_PC>:8080/ws/analyze\n'
              'Cloud Run: wss://<URL>/ws/analyze',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    liveVm.setWsUrl(_urlController.text);
                    liveVm.checkBackendHealth();
                  },
                  icon: const Icon(Icons.health_and_safety_outlined),
                  label: const Text('Health'),
                ),
                if (liveVm.isWsConnected) ...[
                  OutlinedButton.icon(
                    onPressed: liveVm.sendPing,
                    icon: const Icon(Icons.network_ping),
                    label: const Text('Ping'),
                  ),
                  OutlinedButton.icon(
                    onPressed: liveVm.sendSessionReset,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset'),
                  ),
                ],
              ],
            ),
            if (liveVm.healthStatus != null) ...[
              const SizedBox(height: 8),
              Text(
                'Health: ${liveVm.healthStatus}',
                style: textTheme.bodySmall,
              ),
            ],
            if (liveVm.lastPingRttMs != null) ...[
              const SizedBox(height: 4),
              Text(
                'Ping RTT: ${liveVm.lastPingRttMs!.toStringAsFixed(0)} ms',
                style: textTheme.bodySmall,
              ),
            ],
            if (liveVm.wsError != null) ...[
              const SizedBox(height: 8),
              Text(
                liveVm.wsError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Chiudi'),
        ),
        if (liveVm.isWsConnected)
          FilledButton.tonal(
            onPressed: liveVm.disconnectWebSocket,
            child: const Text('Disconnetti'),
          )
        else
          FilledButton(
            onPressed: liveVm.isWsConnecting
                ? null
                : () {
                    liveVm.setWsUrl(_urlController.text);
                    liveVm.connectWebSocket();
                  },
            child: Text(liveVm.isWsConnecting ? 'Connessione...' : 'Connetti'),
          ),
      ],
    );
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.icon,
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String text;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: foregroundColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricItem extends StatelessWidget {
  const _MetricItem({
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: textTheme.bodySmall),
      ],
    );
  }
}
