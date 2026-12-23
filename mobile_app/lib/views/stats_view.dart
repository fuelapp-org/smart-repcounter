import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/workout_session.dart';
import '../viewmodels/stats_viewmodel.dart';
import 'widgets/exercise_icon.dart';

/// Schermata Stats / Storico in stile moderno con calendario settimanale,
/// KPI riassuntivi, grafico `fl_chart` e dettaglio sessioni del giorno.
class StatsView extends StatelessWidget {
  const StatsView({super.key, this.footer});

  /// Sezione opzionale mostrata in fondo alla lista (es. Profilo utente).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<StatsViewModel>(
      create: (_) => StatsViewModel()..loadCurrentWeek(),
      child: _StatsViewBody(footer: footer),
    );
  }
}

class _StatsViewBody extends StatelessWidget {
  const _StatsViewBody({this.footer});

  final Widget? footer;

  static Color _accuracyColor(double accuracy) {
    if (accuracy >= 80) return const Color(0xFF22C55E);
    if (accuracy >= 60) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<StatsViewModel>();
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final daySessions = vm.selectedDaySessions;

    return RefreshIndicator(
      onRefresh: vm.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          // A. Barra settimanale (Weekly Calendar Strip)
          _WeeklyCalendarStrip(
            vm: vm,
            accuracyColorBuilder: _accuracyColor,
          ),
          if (vm.isLoading) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 3),
          ],
          if (vm.errorMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                vm.errorMessage!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),

          // B. Tre mini-card KPI
          Row(
            children: [
              Expanded(
                child: _KpiMiniCard(
                  icon: Icons.repeat,
                  label: 'Reps totali',
                  value: '${vm.totalReps}',
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiMiniCard(
                  icon: Icons.verified_outlined,
                  label: 'Form Accuracy',
                  value: vm.totalReps > 0
                      ? '${vm.weeklyFormAccuracy.round()}%'
                      : '-',
                  color: vm.totalReps > 0
                      ? _accuracyColor(vm.weeklyFormAccuracy)
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiMiniCard(
                  icon: Icons.calendar_today_outlined,
                  label: 'Giorni attivi',
                  value: '${vm.activeDaysCount} / 7',
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // C. Grafico andamento (fl_chart)
          _TrendChartCard(vm: vm),
          const SizedBox(height: 18),

          // D. Lista sessioni del giorno selezionato
          Text(
            'Allenamenti del giorno',
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (daySessions.isEmpty)
            _EmptyDayCard()
          else
            ...daySessions.map(
              (session) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _SessionExpansionCard(
                  session: session,
                  accuracyColor: _accuracyColor(session.formAccuracy),
                ),
              ),
            ),
          if (footer != null) ...[
            const SizedBox(height: 20),
            footer!,
          ],
        ],
      ),
    );
  }
}

class _WeeklyCalendarStrip extends StatelessWidget {
  const _WeeklyCalendarStrip({
    required this.vm,
    required this.accuracyColorBuilder,
  });

  final StatsViewModel vm;
  final Color Function(double accuracy) accuracyColorBuilder;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final days = vm.weekDays;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: vm.previousWeek,
                  tooltip: 'Settimana precedente',
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  vm.weekRangeLabel,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  onPressed: vm.canGoNextWeek ? vm.nextWeek : null,
                  tooltip: 'Settimana successiva',
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: List<Widget>.generate(7, (i) {
                final day = days[i];
                final weekday = day.weekday;
                final isSelected = day.year == vm.selectedDay.year &&
                    day.month == vm.selectedDay.month &&
                    day.day == vm.selectedDay.day;
                final accuracy = vm.dailyFormAccuracy(weekday);
                final hasSessions = accuracy != null;

                return Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => vm.selectDay(day),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? colorScheme.primary
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            StatsViewModel.weekdayLabels[i],
                            style: textTheme.labelSmall?.copyWith(
                              color: isSelected
                                  ? colorScheme.onPrimary
                                  : colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${day.day}',
                            style: textTheme.titleSmall?.copyWith(
                              color: isSelected
                                  ? colorScheme.onPrimary
                                  : colorScheme.onSurface,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: hasSessions
                                  ? accuracyColorBuilder(accuracy)
                                  : Colors.transparent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }
}

class _KpiMiniCard extends StatelessWidget {
  const _KpiMiniCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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

class _TrendChartCard extends StatelessWidget {
  const _TrendChartCard({required this.vm});

  final StatsViewModel vm;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  'Andamento Settimanale',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SegmentedButton<ChartMode>(
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  segments: const [
                    ButtonSegment<ChartMode>(
                      value: ChartMode.volume,
                      label: Text('Volume'),
                    ),
                    ButtonSegment<ChartMode>(
                      value: ChartMode.accuracy,
                      label: Text('Qualità %'),
                    ),
                  ],
                  selected: {vm.chartMode},
                  onSelectionChanged: (sel) => vm.setChartMode(sel.first),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 200,
              child: vm.chartMode == ChartMode.volume
                  ? _VolumeBarChart(vm: vm)
                  : _AccuracyLineChart(vm: vm, accentColor: colorScheme.primary),
            ),
            if (vm.chartMode == ChartMode.volume) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  _LegendDot(color: Color(0xFF22C55E), label: 'Corrette'),
                  SizedBox(width: 16),
                  _LegendDot(color: Color(0xFFEF4444), label: 'Errori'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VolumeBarChart extends StatelessWidget {
  const _VolumeBarChart({required this.vm});

  final StatsViewModel vm;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    var maxTotal = 0;
    for (var wd = 1; wd <= 7; wd++) {
      maxTotal = math.max(maxTotal, vm.dailyTotalReps(wd));
    }
    final maxY = math.max(10.0, (maxTotal * 1.2).ceilToDouble());

    return BarChart(
      BarChartData(
        maxY: maxY,
        gridData: FlGridData(
          drawVerticalLine: false,
          getDrawingHorizontalLine: (_) => FlLine(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              final wd = group.x + 1;
              final clean = vm.dailyCleanReps(wd);
              final err = vm.dailyErrors(wd);
              final label = StatsViewModel.weekdayLabels[group.x];
              return BarTooltipItem(
                '$label\n$clean OK • $err err',
                const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              );
            },
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              getTitlesWidget: (value, meta) => Text(
                value.toInt().toString(),
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final idx = value.toInt();
                if (idx < 0 || idx > 6) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    StatsViewModel.weekdayLabels[idx],
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: List<BarChartGroupData>.generate(7, (idx) {
          final wd = idx + 1;
          final clean = vm.dailyCleanReps(wd).toDouble();
          final errors = vm.dailyErrors(wd).toDouble();
          final total = clean + errors;
          return BarChartGroupData(
            x: idx,
            barRods: [
              BarChartRodData(
                toY: total,
                width: 18,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(6),
                ),
                rodStackItems: [
                  if (clean > 0)
                    BarChartRodStackItem(0, clean, const Color(0xFF22C55E)),
                  if (errors > 0)
                    BarChartRodStackItem(clean, total, const Color(0xFFEF4444)),
                ],
                color: Colors.transparent,
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _AccuracyLineChart extends StatelessWidget {
  const _AccuracyLineChart({
    required this.vm,
    required this.accentColor,
  });

  final StatsViewModel vm;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    final spots = <FlSpot>[];
    for (var i = 0; i < 7; i++) {
      final acc = vm.dailyFormAccuracy(i + 1);
      if (acc != null) {
        spots.add(FlSpot(i.toDouble(), acc.clamp(0.0, 100.0)));
      }
    }

    if (spots.isEmpty) {
      return Center(
        child: Text(
          'Nessun dato di qualità in questa settimana',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: 6,
        minY: 0,
        maxY: 100,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: 25,
          getDrawingHorizontalLine: (_) => FlLine(
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
            strokeWidth: 1,
          ),
        ),
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) => touchedSpots
                .map(
                  (spot) => LineTooltipItem(
                    '${StatsViewModel.weekdayLabels[spot.x.toInt()]}: '
                    '${spot.y.round()}%',
                    const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 36,
              interval: 25,
              getTitlesWidget: (value, meta) => Text(
                '${value.toInt()}%',
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final idx = value.toInt();
                if (idx < 0 || idx > 6) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    StatsViewModel.weekdayLabels[idx],
                    style: textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            preventCurveOverShooting: true,
            color: accentColor,
            barWidth: 3,
            dotData: const FlDotData(show: true),
            belowBarData: BarAreaData(
              show: true,
              color: accentColor.withValues(alpha: 0.14),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

class _EmptyDayCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
        child: Column(
          children: [
            Icon(
              Icons.event_busy_outlined,
              size: 36,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text(
              'Nessun allenamento registrato in questo giorno',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionExpansionCard extends StatelessWidget {
  const _SessionExpansionCard({
    required this.session,
    required this.accuracyColor,
  });

  final WorkoutSession session;
  final Color accuracyColor;

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isCloud = session.isCloud;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        leading: CircleAvatar(
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
          child: ExerciseIcon(
            exerciseId: session.normalizedExerciseId,
            size: 24,
            color: colorScheme.onPrimaryContainer,
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                session.displayName,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isCloud
                    ? Colors.blue.withValues(alpha: 0.14)
                    : Colors.teal.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                isCloud ? 'CLOUD' : 'EDGE',
                style: textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: isCloud ? Colors.blue.shade800 : Colors.teal.shade800,
                ),
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${session.reps} reps • ${session.formattedDuration}',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: accuracyColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${session.formAccuracy.round()}%',
            style: textTheme.labelMedium?.copyWith(
              color: accuracyColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        children: [
          const Divider(height: 16),
          if (session.errorBreakdown.isEmpty)
            Row(
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  size: 18,
                  color: Color(0xFF22C55E),
                ),
                const SizedBox(width: 8),
                Text(
                  'Postura perfetta, nessun errore!',
                  style: textTheme.bodySmall?.copyWith(
                    color: const Color(0xFF15803D),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Dettaglio errori',
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                ...session.errorBreakdown.entries.map(
                  (entry) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(entry.key, style: textTheme.bodySmall),
                        Text(
                          '×${entry.value}',
                          style: textTheme.bodySmall?.copyWith(
                            color: const Color(0xFFEF4444),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                'Orario: ${_formatTime(session.timestamp)}',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (session.avgRttMs != null)
                Text(
                  'RTT medio: ${session.avgRttMs!.toStringAsFixed(1)} ms',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              if (session.avgInferenceMs != null)
                Text(
                  'Inferenza: ${session.avgInferenceMs!.toStringAsFixed(1)} ms',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
