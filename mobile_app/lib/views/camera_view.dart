import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/workout_viewmodel.dart';

/// Schermata fotocamera con preview live CameraX (Android) / AVFoundation (iOS).
/// Nessuna connessione WebSocket aperta in questa fase.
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
    super.dispose();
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
              FilledButton.icon(
                onPressed: vm.isCameraReady ? vm.toggleLocalStream : null,
                icon: Icon(
                  vm.isLocalStreamActive
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline,
                ),
                label: Text(
                  vm.isLocalStreamActive
                      ? 'Ferma acquisizione locale'
                      : 'Avvia acquisizione locale',
                ),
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
                          const _MetricItem(label: 'Ripetizioni', value: '0'),
                          _MetricItem(
                            label: 'FPS locali',
                            value: vm.isLocalStreamActive
                                ? vm.localFps.toStringAsFixed(1)
                                : '-',
                          ),
                          _MetricItem(
                            label: 'Frame',
                            value: '${vm.localFrameCount}',
                          ),
                          _MetricItem(
                            label: 'Rete',
                            value: 'Offline',
                            valueColor: colorScheme.primary,
                          ),
                        ],
                      ),
                      if (vm.lastFrameResolution != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Risoluzione frame: ${vm.lastFrameResolution} • WebSocket disattivato',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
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

  Widget _buildCameraBody(WorkoutViewModel vm, TextTheme textTheme) {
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

    return Center(
      child: CameraPreview(controller),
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
