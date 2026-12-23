import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../services/video_analysis_service.dart';
import '../viewmodels/video_analysis_viewmodel.dart';
import '../viewmodels/workout_viewmodel.dart';
import 'widgets/exercise_icon.dart';

/// Schermata per caricare/registrare un video e analizzarlo su Edge o Cloud Run.
class VideoAnalysisView extends StatelessWidget {
  const VideoAnalysisView({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<VideoAnalysisViewModel>(
      create: (_) => VideoAnalysisViewModel(),
      child: const _VideoAnalysisBody(),
    );
  }
}

class _VideoAnalysisBody extends StatelessWidget {
  const _VideoAnalysisBody();

  static const List<(String, String)> _exerciseOptions = <(String, String)>[
    ('squats', 'Squat'),
    ('push_ups', 'Piegamenti'),
    ('pull_ups', 'Trazioni'),
    ('curls', 'Curl'),
  ];

  String _activeTarget(WorkoutViewModel workoutVm) {
    return workoutVm.wsUrl.trim().toLowerCase().startsWith('wss://')
        ? 'cloud'
        : 'edge';
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<VideoAnalysisViewModel>();
    final workoutVm = context.watch<WorkoutViewModel>();
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final target = _activeTarget(workoutVm);
    final isCloud = target == 'cloud';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 1. Selettore esercizio + target attivo (EDGE / CLOUD)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Esercizio da analizzare',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Chip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                isCloud ? Icons.cloud_outlined : Icons.memory,
                size: 16,
                color: isCloud ? Colors.blue.shade800 : Colors.teal.shade800,
              ),
              label: Text(
                isCloud ? 'CLOUD' : 'EDGE',
                style: textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isCloud ? Colors.blue.shade800 : Colors.teal.shade800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _exerciseOptions.map((option) {
            final (id, label) = option;
            final selected = vm.selectedExercise == id;
            return ChoiceChip(
              selected: selected,
              onSelected: vm.isAnalyzing ? null : (_) => vm.selectExercise(id),
              avatar: ExerciseIcon(
                exerciseId: id,
                size: 18,
                color: selected
                    ? colorScheme.onSecondaryContainer
                    : colorScheme.onSurfaceVariant,
              ),
              label: Text(label),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),

        // 2. Area video (vuota oppure anteprima con controlli)
        if (vm.selectedVideo == null)
          _EmptyVideoPickerCard(
            onPickGallery: vm.pickVideoFromGallery,
            onRecord: vm.recordVideo,
          )
        else
          _VideoPreviewCard(
            vm: vm,
            formatDuration: _formatDuration,
          ),

        if (vm.errorMessage != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline,
                  size: 18,
                  color: colorScheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    vm.errorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 16),

        // 3. Pulsante principale Analizza Video
        FilledButton.icon(
          onPressed: (vm.selectedVideo != null && !vm.isAnalyzing)
              ? () => vm.analyzeSelectedVideo(
                    wsUrl: workoutVm.wsUrl,
                    targetOverride: target,
                  )
              : null,
          icon: vm.isAnalyzing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.analytics_outlined),
          label: Text(
            vm.isAnalyzing
                ? 'Analisi in corso su ${target.toUpperCase()}...'
                : 'Analizza Video',
          ),
        ),

        // 4. Card Risultati
        if (vm.result != null) ...[
          const SizedBox(height: 20),
          _AnalysisResultCard(
            result: vm.result!,
            onSeekError: vm.seekToSecond,
          ),
        ],
      ],
    );
  }
}

class _EmptyVideoPickerCard extends StatelessWidget {
  const _EmptyVideoPickerCard({
    required this.onPickGallery,
    required this.onRecord,
  });

  final VoidCallback onPickGallery;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: colorScheme.outlineVariant,
          width: 1.5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
        child: Column(
          children: [
            Icon(
              Icons.video_library_outlined,
              size: 48,
              color: colorScheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              'Carica o registra un video',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Il video verrà inviato al nodo attivo per il conteggio ripetizioni e l\'analisi posturale.',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onPickGallery,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Scegli dalla galleria'),
                ),
                OutlinedButton.icon(
                  onPressed: onRecord,
                  icon: const Icon(Icons.videocam_outlined),
                  label: const Text('Registra video'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoPreviewCard extends StatelessWidget {
  const _VideoPreviewCard({
    required this.vm,
    required this.formatDuration,
  });

  final VideoAnalysisViewModel vm;
  final String Function(Duration) formatDuration;

  @override
  Widget build(BuildContext context) {
    final controller = vm.videoController;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (controller != null && vm.isVideoInitialized)
            AspectRatio(
              aspectRatio: controller.value.aspectRatio > 0
                  ? controller.value.aspectRatio
                  : 16 / 9,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VideoPlayer(controller),
                  Positioned.fill(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: vm.togglePlayPause,
                        child: Center(
                          child: AnimatedOpacity(
                            opacity: vm.isPlaying ? 0.0 : 1.0,
                            duration: const Duration(milliseconds: 180),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.play_arrow,
                                size: 36,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: vm.togglePlayPause,
                  icon: Icon(vm.isPlaying ? Icons.pause : Icons.play_arrow),
                ),
                Expanded(
                  child: Text(
                    controller != null && vm.isVideoInitialized
                        ? '${formatDuration(controller.value.position)} / '
                            '${formatDuration(controller.value.duration)}'
                        : 'Caricamento video...',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: vm.isAnalyzing ? null : vm.reset,
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('Cambia video'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AnalysisResultCard extends StatelessWidget {
  const _AnalysisResultCard({
    required this.result,
    required this.onSeekError,
  });

  final VideoAnalysisResult result;
  final Future<void> Function(double sec) onSeekError;

  static Color _accuracyColor(double accuracy) {
    if (accuracy >= 80) return const Color(0xFF22C55E);
    if (accuracy >= 60) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final accColor = _accuracyColor(result.formAccuracy);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Risultati analisi',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (result.saved)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF22C55E).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_done_outlined,
                          size: 14,
                          color: Color(0xFF15803D),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Salvato su Firestore',
                          style: textTheme.labelSmall?.copyWith(
                            color: const Color(0xFF15803D),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (result.detail != null && result.detail!.isNotEmpty)
                  Flexible(
                    child: Text(
                      result.detail!,
                      style: textTheme.labelSmall?.copyWith(
                        color: Colors.orange.shade800,
                      ),
                      textAlign: TextAlign.end,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _ResultMetric(label: 'Reps', value: '${result.reps}'),
                _ResultMetric(label: 'Errori', value: '${result.errors}'),
                _ResultMetric(
                  label: 'Form Accuracy',
                  value: '${result.formAccuracy.round()}%',
                  valueColor: accColor,
                ),
              ],
            ),
            const Divider(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                Text(
                  'Roundtrip: ${result.totalRoundtripSec.toStringAsFixed(2)}s',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  'Inferenza: ${result.avgInferenceMs.toStringAsFixed(1)} ms',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  'Frame: ${result.framesAnalyzed}',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (result.errorEvents.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Momenti degli errori (tocca per saltare al punto)',
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: result.errorEvents.map((event) {
                  return ActionChip(
                    onPressed: () => onSeekError(event.timeSec),
                    avatar: const Icon(
                      Icons.play_circle_outline,
                      size: 16,
                      color: Color(0xFFEF4444),
                    ),
                    label: Text(
                      '${event.formattedTimestamp} • ${event.displayLabel}',
                    ),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResultMetric extends StatelessWidget {
  const _ResultMetric({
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
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
