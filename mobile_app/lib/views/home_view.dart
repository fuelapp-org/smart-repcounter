import 'package:material_ui/material_ui.dart';

import 'main_shell_view.dart';

/// Wrapper della home che delega alla shell principale di navigazione.
class HomeView extends StatelessWidget {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context) {
    return const MainShellView();
  }
}
