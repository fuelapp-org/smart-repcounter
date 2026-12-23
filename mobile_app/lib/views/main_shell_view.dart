import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/workout_viewmodel.dart';
import 'exercises_view.dart';
import 'stats_profile_view.dart';
import 'video_analysis_view.dart';

/// Shell di navigazione principale con BottomNavigationBar (4 schede).
class MainShellView extends StatelessWidget {
  const MainShellView({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final title = switch (vm.selectedTabIndex) {
      0 => 'Esercizi',
      1 => 'Analisi Video',
      _ => 'Stats & Profilo',
    };
    final body = switch (vm.selectedTabIndex) {
      0 => const ExercisesView(),
      1 => const VideoAnalysisView(),
      _ => const StatsProfileView(),
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
      ),
      body: body,
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: vm.selectedTabIndex,
        onTap: vm.selectTab,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.fitness_center),
            label: 'Esercizi',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.video_library_rounded),
            label: 'Video',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Stats',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.logout),
            label: 'Esci',
          ),
        ],
      ),
    );
  }
}
