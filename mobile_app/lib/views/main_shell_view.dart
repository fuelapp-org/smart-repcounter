import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/workout_viewmodel.dart';
import 'exercises_view.dart';
import 'stats_profile_view.dart';

/// Shell di navigazione principale con BottomNavigationBar (3 schede).
class MainShellView extends StatelessWidget {
  const MainShellView({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final title = vm.selectedTabIndex == 0 ? 'Esercizi' : 'Stats & Profilo';

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 12),
            child: Chip(
              label: Text('Demo'),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
      body: vm.selectedTabIndex == 0
          ? const ExercisesView()
          : const StatsProfileView(),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: vm.selectedTabIndex,
        onTap: vm.selectTab,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.fitness_center),
            label: 'Esercizi',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Stats & Profilo',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.login),
            label: 'Login / Demo',
          ),
        ],
      ),
    );
  }
}
