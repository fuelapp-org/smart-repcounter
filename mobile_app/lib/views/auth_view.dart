import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../viewmodels/workout_viewmodel.dart';

/// Schermata di Login / Registrazione reale con Firebase Auth (Email/Password + Google).
class AuthView extends StatefulWidget {
  const AuthView({super.key});

  @override
  State<AuthView> createState() => _AuthViewState();
}

class _AuthViewState extends State<AuthView> {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitEmail(WorkoutViewModel vm) async {
    if (vm.isLoginMode) {
      await vm.signInWithEmail(
        email: _emailController.text,
        password: _passwordController.text,
      );
    } else {
      await vm.signUpWithEmail(
        name: _nameController.text,
        email: _emailController.text,
        password: _passwordController.text,
      );
    }
  }

  Future<void> _submitResetPassword(WorkoutViewModel vm) async {
    await vm.sendPasswordReset(_emailController.text);
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<WorkoutViewModel>();
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.fitness_center,
                    size: 48,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Smart Posture & Rep Counter',
                    textAlign: TextAlign.center,
                    style: textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 28),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(
                        value: true,
                        label: Text('Accedi'),
                        icon: Icon(Icons.login),
                      ),
                      ButtonSegment<bool>(
                        value: false,
                        label: Text('Registrati'),
                        icon: Icon(Icons.person_add_outlined),
                      ),
                    ],
                    selected: {vm.isLoginMode},
                    onSelectionChanged: vm.isAuthLoading
                        ? null
                        : (selection) => vm.setLoginMode(selection.first),
                  ),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (vm.authError != null) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: colorScheme.errorContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                vm.authError!,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (vm.authMessage != null) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.green.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                vm.authMessage!,
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.green.shade800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (!vm.isLoginMode) ...[
                            TextField(
                              controller: _nameController,
                              enabled: !vm.isAuthLoading,
                              textCapitalization: TextCapitalization.words,
                              onChanged: (_) => vm.clearAuthMessages(),
                              decoration: const InputDecoration(
                                labelText: 'Nome',
                                prefixIcon: Icon(Icons.person_outline),
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                          TextField(
                            controller: _emailController,
                            enabled: !vm.isAuthLoading,
                            keyboardType: TextInputType.emailAddress,
                            onChanged: (_) => vm.clearAuthMessages(),
                            decoration: const InputDecoration(
                              labelText: 'Email',
                              prefixIcon: Icon(Icons.email_outlined),
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _passwordController,
                            enabled: !vm.isAuthLoading,
                            obscureText: _obscurePassword,
                            onChanged: (_) => vm.clearAuthMessages(),
                            onSubmitted: (_) => _submitEmail(vm),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.lock_outline),
                              suffixIcon: IconButton(
                                onPressed: () => setState(
                                  () => _obscurePassword = !_obscurePassword,
                                ),
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          if (vm.isLoginMode) ...[
                            const SizedBox(height: 4),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: vm.isAuthLoading
                                    ? null
                                    : () => _submitResetPassword(vm),
                                child: const Text('Password dimenticata?'),
                              ),
                            ),
                          ] else
                            const SizedBox(height: 20),
                          FilledButton(
                            onPressed: vm.isAuthLoading
                                ? null
                                : () => _submitEmail(vm),
                            child: vm.isAuthLoading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    vm.isLoginMode ? 'Accedi' : 'Registrati',
                                  ),
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                child: Text(
                                  'oppure',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),
                          const SizedBox(height: 16),
                          OutlinedButton.icon(
                            onPressed: vm.isAuthLoading
                                ? null
                                : vm.signInWithGoogle,
                            icon: const Icon(Icons.g_mobiledata, size: 28),
                            label: const Text('Accedi con Google'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
