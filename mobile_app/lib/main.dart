import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'firebase_options.dart';
import 'viewmodels/workout_viewmodel.dart';
import 'views/auth_view.dart';
import 'views/home_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const SmartRepCounterApp());
}

class SmartRepCounterApp extends StatelessWidget {
  const SmartRepCounterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<WorkoutViewModel>(
      create: (_) => WorkoutViewModel(),
      child: MaterialApp(
        title: 'Smart Posture & Rep Counter',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        ),
        home: Consumer<WorkoutViewModel>(
          builder: (_, vm, _) {
            return vm.isAuthenticated ? const HomeView() : const AuthView();
          },
        ),
      ),
    );
  }
}
