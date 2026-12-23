import 'package:material_ui/material_ui.dart';

/// Icone vettoriali personalizzate per Trazioni, Piegamenti e Squat
/// (disegnate con `CustomPainter`, zero pacchetti esterni o asset extra).
class ExerciseIcon extends StatelessWidget {
  const ExerciseIcon({
    super.key,
    required this.exerciseId,
    this.size = 26,
    this.color,
  });

  final String exerciseId;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? IconTheme.of(context).color ?? Colors.black87;
    if (exerciseId == 'curls') {
      return Icon(Icons.fitness_center, size: size, color: iconColor);
    }

    final painter = switch (exerciseId) {
      'pull_ups' => _PullUpIconPainter(iconColor),
      'push_ups' => _PushUpIconPainter(iconColor),
      'squats' => _SquatIconPainter(iconColor),
      _ => null,
    };

    if (painter == null) {
      return Icon(Icons.fitness_center, size: size, color: iconColor);
    }

    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: painter),
    );
  }
}

abstract class _BaseExercisePainter extends CustomPainter {
  const _BaseExercisePainter(this.color);
  final Color color;

  Paint stroke(double width) => Paint()
    ..color = color
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  Paint fill() => Paint()
    ..color = color
    ..style = PaintingStyle.fill;

  @override
  bool shouldRepaint(covariant _BaseExercisePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// Trazioni: sbarra orizzontale in alto e corpo in fase di trazione.
class _PullUpIconPainter extends _BaseExercisePainter {
  const _PullUpIconPainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final line = stroke(w * 0.085);
    final barPaint = stroke(w * 0.10);

    // Sbarra
    canvas.drawLine(Offset(w * 0.10, h * 0.14), Offset(w * 0.90, h * 0.14), barPaint);

    // Testa
    canvas.drawCircle(Offset(w * 0.50, h * 0.30), w * 0.10, fill());

    // Braccia piegate (polso -> gomito -> spalla)
    final leftArm = Path()
      ..moveTo(w * 0.27, h * 0.14)
      ..lineTo(w * 0.21, h * 0.35)
      ..lineTo(w * 0.40, h * 0.45);
    final rightArm = Path()
      ..moveTo(w * 0.73, h * 0.14)
      ..lineTo(w * 0.79, h * 0.35)
      ..lineTo(w * 0.60, h * 0.45);
    canvas.drawPath(leftArm, line);
    canvas.drawPath(rightArm, line);

    // Spalle e tronco
    canvas.drawLine(Offset(w * 0.40, h * 0.45), Offset(w * 0.60, h * 0.45), line);
    canvas.drawLine(Offset(w * 0.50, h * 0.45), Offset(w * 0.50, h * 0.72), stroke(w * 0.10));

    // Gambe leggermente incrociate/tese
    canvas.drawLine(Offset(w * 0.50, h * 0.72), Offset(w * 0.39, h * 0.92), line);
    canvas.drawLine(Offset(w * 0.50, h * 0.72), Offset(w * 0.61, h * 0.92), line);
  }
}

/// Piegamenti: vista laterale con linea corpo dritta spalla-anca-caviglia.
class _PushUpIconPainter extends _BaseExercisePainter {
  const _PushUpIconPainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final body = stroke(w * 0.10);
    final limb = stroke(w * 0.085);
    final ground = stroke(w * 0.075);

    // Linea pavimento
    canvas.drawLine(Offset(w * 0.06, h * 0.80), Offset(w * 0.94, h * 0.80), ground);

    // Testa
    canvas.drawCircle(Offset(w * 0.20, h * 0.40), w * 0.095, fill());

    // Linea corpo dritta (spalla -> anca -> caviglia)
    canvas.drawLine(Offset(w * 0.30, h * 0.48), Offset(w * 0.86, h * 0.78), body);

    // Braccio in appoggio (spalla -> gomito -> mano)
    final arm = Path()
      ..moveTo(w * 0.30, h * 0.48)
      ..lineTo(w * 0.24, h * 0.64)
      ..lineTo(w * 0.27, h * 0.79);
    canvas.drawPath(arm, limb);
  }
}

/// Squat: vista laterale con ginocchia piegate, schiena eretta e braccia avanti.
class _SquatIconPainter extends _BaseExercisePainter {
  const _SquatIconPainter(super.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final line = stroke(w * 0.09);
    final ground = stroke(w * 0.075);

    // Linea pavimento
    canvas.drawLine(Offset(w * 0.14, h * 0.90), Offset(w * 0.86, h * 0.90), ground);

    // Testa
    canvas.drawCircle(Offset(w * 0.56, h * 0.22), w * 0.10, fill());

    // Braccio esteso in avanti per equilibrio
    canvas.drawLine(Offset(w * 0.52, h * 0.39), Offset(w * 0.82, h * 0.40), line);

    // Tronco -> anca -> ginocchio -> piede
    final body = Path()
      ..moveTo(w * 0.52, h * 0.35)
      ..lineTo(w * 0.34, h * 0.60)
      ..lineTo(w * 0.64, h * 0.64)
      ..lineTo(w * 0.54, h * 0.89);
    canvas.drawPath(body, line);
  }
}
