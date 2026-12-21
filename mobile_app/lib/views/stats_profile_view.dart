import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/user_profile.dart';
import '../viewmodels/workout_viewmodel.dart';

/// Schermata con riepilogo performance (dati mockati) e profilo utente locale.
class StatsProfileView extends StatelessWidget {
  const StatsProfileView({super.key});

  Future<void> _showEditProfileDialog(
    BuildContext context,
    WorkoutViewModel vm,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _EditProfileDialog(profile: vm.userProfile),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final stats = vm.stats;
    final profile = vm.userProfile;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Performance / Attività',
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _StatKpiCard(
                label: 'Giorni attivi',
                value: '${stats.daysUsed}',
                icon: Icons.calendar_today_outlined,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatKpiCard(
                label: 'Sessioni',
                value: '${stats.totalSessions}',
                icon: Icons.timer_outlined,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _StatKpiCard(
                label: 'Ripetizioni',
                value: '${stats.totalReps}',
                icon: Icons.repeat,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ripetizioni settimanali (mock)',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                ...stats.weeklyActivity.map(
                  (day) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 36,
                          child: Text(
                            day.dayLabel,
                            style: textTheme.bodyMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: day.reps / stats.maxDailyReps,
                            minHeight: 10,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 32,
                          child: Text(
                            '${day.reps}',
                            textAlign: TextAlign.end,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Profilo utente',
              style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
            TextButton.icon(
              onPressed: () => _showEditProfileDialog(context, vm),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Modifica'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _ProfileCard(profile: profile),
      ],
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({required this.profile});

  final UserProfile profile;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _heightController;
  late final TextEditingController _weightController;
  late String _selectedGender;

  @override
  void initState() {
    super.initState();
    _heightController = TextEditingController(
      text: widget.profile.heightCm.toString(),
    );
    _weightController = TextEditingController(
      text: widget.profile.weightKg.toString(),
    );
    _selectedGender = widget.profile.gender;
  }

  @override
  void dispose() {
    _heightController.dispose();
    _weightController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.read<WorkoutViewModel>();

    return AlertDialog(
      title: const Text('Modifica profilo'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _selectedGender,
            decoration: const InputDecoration(
              labelText: 'Sesso',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'Maschio', child: Text('Maschio')),
              DropdownMenuItem(value: 'Femmina', child: Text('Femmina')),
              DropdownMenuItem(value: 'Altro', child: Text('Altro')),
            ],
            onChanged: (value) {
              if (value != null) _selectedGender = value;
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _heightController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Altezza (cm)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _weightController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Peso (kg)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annulla'),
        ),
        FilledButton(
          onPressed: () {
            final parsedHeight = int.tryParse(_heightController.text.trim());
            final parsedWeight = int.tryParse(_weightController.text.trim());
            vm.updateProfile(
              gender: _selectedGender,
              heightCm: parsedHeight ?? widget.profile.heightCm,
              weightKg: parsedWeight ?? widget.profile.weightKg,
            );
            Navigator.of(context).pop();
          },
          child: const Text('Salva'),
        ),
      ],
    );
  }
}

class _StatKpiCard extends StatelessWidget {
  const _StatKpiCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(
          children: [
            Icon(icon, size: 20, color: colorScheme.primary),
            const SizedBox(height: 6),
            Text(
              value,
              style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.profile});

  final UserProfile profile;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Column(
        children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: colorScheme.primaryContainer,
              foregroundColor: colorScheme.onPrimaryContainer,
              child: const Icon(Icons.person_outline),
            ),
            title: Text(profile.name),
            subtitle: Text(profile.email),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.wc_outlined),
            title: const Text('Sesso'),
            trailing: Text(profile.gender),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.height),
            title: const Text('Altezza'),
            trailing: Text('${profile.heightCm} cm'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.monitor_weight_outlined),
            title: const Text('Peso'),
            trailing: Text('${profile.weightKg} kg'),
          ),
        ],
      ),
    );
  }
}
