import 'dart:async';

import 'package:flutter/material.dart';

import '../app/state/app_scope.dart';
import '../design_system/design_system.dart';
import '../security/device_hardening.dart';

/// Envuelve pantallas con notas clínicas para activar `FLAG_SECURE` en Android
/// mientras la vista esté montada (SEC-17 / #138).
class ClinicalScreenSecureGuard extends StatefulWidget {
  const ClinicalScreenSecureGuard({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  State<ClinicalScreenSecureGuard> createState() =>
      _ClinicalScreenSecureGuardState();
}

class _ClinicalScreenSecureGuardState extends State<ClinicalScreenSecureGuard> {
  DeviceHardeningController? _hardening;
  bool _acquired = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = DeviceHardeningScope.maybeOf(context);
    if (_hardening != next) {
      if (_acquired) {
        unawaited(_hardening?.releaseScreenProtection());
        _acquired = false;
      }
      _hardening = next;
      if (_hardening != null) {
        _acquired = true;
        unawaited(_hardening!.acquireScreenProtection());
      }
    }
  }

  @override
  void dispose() {
    if (_acquired) {
      unawaited(_hardening?.releaseScreenProtection());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Escucha actividad del usuario y ciclo de vida de la app para mostrar:
/// - Cortina de privacidad al pasar a segundo plano (evita PHI en recientes).
/// - Pantalla de bloqueo tras superar el tiempo de inactividad configurado.
class DeviceHardeningOverlay extends StatefulWidget {
  const DeviceHardeningOverlay({
    super.key,
    required this.controller,
    required this.child,
  });

  final DeviceHardeningController controller;
  final Widget child;

  @override
  State<DeviceHardeningOverlay> createState() => _DeviceHardeningOverlayState();
}

class _DeviceHardeningOverlayState extends State<DeviceHardeningOverlay>
    with WidgetsBindingObserver {
  Timer? _inactivityTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _inactivityTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => widget.controller.checkInactivity(),
    );
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.controller.handleLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => widget.controller.recordUserActivity(),
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final showLock = widget.controller.isLocked;
          final showCurtain =
              !showLock && widget.controller.isPrivacyCurtainVisible;
          return Stack(
            children: [
              widget.child,
              if (showCurtain)
                const Positioned.fill(
                  child: _PrivacyCurtainView(),
                ),
              if (showLock)
                Positioned.fill(
                  child: _InactivityLockView(
                    onUnlock: widget.controller.unlock,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _PrivacyCurtainView extends StatelessWidget {
  const _PrivacyCurtainView();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      key: const ValueKey('device_privacy_curtain'),
      color: scheme.surface,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 48, color: scheme.primary),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'MedNexo protegido',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _InactivityLockView extends StatelessWidget {
  const _InactivityLockView({required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      key: const ValueKey('device_inactivity_lock_view'),
      color: scheme.surface,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: AppSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(Icons.lock_outline, size: 44, color: scheme.primary),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Sesión bloqueada por inactividad',
                      style: theme.textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Tus notas clínicas locales están protegidas. Desbloquea '
                      'para continuar trabajando.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.icon(
                      key: const ValueKey('device_unlock_button'),
                      onPressed: onUnlock,
                      icon: const Icon(Icons.lock_open_outlined),
                      label: const Text('Desbloquear MedNexo'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
