import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/failures.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/routes.dart';
import '../../../shared/providers/core_providers.dart';
import '../../authentication/presentation/providers/auth_controller.dart';
import '../data/alerts_api.dart';
import '../domain/emergency_alert.dart';
import 'alert_sound_service.dart';
import 'local_alert_notifications.dart';

/// Estado visible de las alertas del usuario.
class AlertMonitorState {
  const AlertMonitorState({
    this.active = const [],
    this.silenced = const {},
    this.dismissed = const {},
    this.lastCheck,
    this.lastError,
    this.running = false,
  });

  /// Alertas activas de los inmuebles asignados al usuario.
  final List<EmergencyAlert> active;

  /// Alertas cuyo sonido el usuario silenció en este teléfono.
  final Set<String> silenced;

  /// Alertas cuya notificación el usuario cerró (siguen activas en el backend).
  final Set<String> dismissed;
  final DateTime? lastCheck;
  final String? lastError;
  final bool running;

  EmergencyAlert? byId(String id) => active.where((a) => a.id == id).firstOrNull;

  /// Activas que aún requieren la atención de este usuario.
  List<EmergencyAlert> get pending =>
      active.where((a) => a.isActive && !a.acknowledgedByMe).toList();

  AlertMonitorState copyWith({
    List<EmergencyAlert>? active,
    Set<String>? silenced,
    Set<String>? dismissed,
    DateTime? lastCheck,
    String? lastError,
    bool clearError = false,
    bool? running,
  }) =>
      AlertMonitorState(
        active: active ?? this.active,
        silenced: silenced ?? this.silenced,
        dismissed: dismissed ?? this.dismissed,
        lastCheck: lastCheck ?? this.lastCheck,
        lastError: clearError ? null : (lastError ?? this.lastError),
        running: running ?? this.running,
      );
}

final alertsApiProvider = Provider<AlertsApi>((ref) => ref.watch(isDemoProvider)
    ? DemoAlertsApi()
    : RemoteAlertsApi(ref.watch(apiClientProvider)));

final alertSoundServiceProvider = Provider<AlertSoundService>((ref) {
  final service = AlertSoundService();
  ref.onDispose(service.dispose);
  return service;
});

final localAlertNotificationsProvider = Provider<LocalAlertNotifications>((ref) {
  final service = LocalAlertNotifications();
  ref.onDispose(service.dispose);
  return service;
});

/// Vigila las alertas del usuario y coordina pantalla, notificación y audio.
///
/// Comportamiento garantizado:
/// * App abierta (primer plano): sondeo cada `ALERT_POLL_SECONDS` (5 s); una
///   alerta nueva abre la pantalla de emergencia y reproduce su audio en bucle.
/// * App en segundo plano con el proceso vivo: el sondeo continúa mientras
///   Android lo permita y la alerta se muestra como notificación del sistema
///   con el sonido del canal (una vez).
/// * App cerrada: solo mediante FCM (requiere Firebase configurado en la app y
///   `Push__Fcm__*` en el backend). Sin FCM no hay entrega con la app cerrada.
class AlertMonitor extends Notifier<AlertMonitorState> {
  static const _notifiedKey = 'alerts.notified';

  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<String>? _tapSub;
  bool _foreground = true;
  bool _checking = false;
  bool _permissionAsked = false;
  String? _pushToken;
  String? _presentingId;

  /// Severidad con la que ya se avisó cada alerta (para detectar escaladas).
  final Map<String, String> _notified = {};

  @override
  AlertMonitorState build() {
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.listen<AuthState>(authControllerProvider, (prev, next) {
      final wasIn = prev?.isAuthenticated ?? false;
      if (next.isAuthenticated && !wasIn) {
        unawaited(Future.microtask(_start));
      } else if (!next.isAuthenticated && wasIn) {
        unawaited(Future.microtask(_stop));
      }
    }, fireImmediately: true);
    ref.onDispose(() {
      _timer?.cancel();
      _lifecycle?.dispose();
      unawaited(_tapSub?.cancel());
    });
    return const AlertMonitorState();
  }

  bool get _enabled =>
      ref.read(authControllerProvider).isAuthenticated &&
      !ref.read(isDemoProvider);

  AlertsApi get _api => ref.read(alertsApiProvider);
  AlertSoundService get _sound => ref.read(alertSoundServiceProvider);
  LocalAlertNotifications get _notifications =>
      ref.read(localAlertNotificationsProvider);

  Future<void> _start() async {
    if (!_enabled || _timer != null) return;
    state = state.copyWith(running: true, clearError: true);
    await _restoreNotified();
    await _notifications.initialize();
    _tapSub ??= _notifications.taps.listen(_present);
    if (!_permissionAsked) {
      _permissionAsked = true;
      unawaited(_notifications.requestPermission());
    }
    final interval = ref.read(appConfigProvider).alertPollInterval;
    _timer = Timer.periodic(interval, (_) => unawaited(checkNow()));
    await checkNow();
    final token = _pushToken;
    if (token != null) unawaited(registerPushToken(token));
  }

  Future<void> _stop() async {
    _timer?.cancel();
    _timer = null;
    await _sound.stop();
    _presentingId = null;
    _notified.clear();
    state = const AlertMonitorState();
  }

  /// Antes de cerrar sesión: el teléfono deja de recibir alertas de esta cuenta.
  Future<void> beforeLogout() async {
    final token = _pushToken;
    if (token != null && _enabled) {
      try {
        await _api.unregisterPushToken(token).timeout(const Duration(seconds: 4));
      } catch (_) {
        // El backend reasigna el token en el próximo inicio de sesión.
      }
    }
    await _stop();
  }

  /// Token FCM obtenido por PushNotificationService.
  Future<void> registerPushToken(String token) async {
    _pushToken = token;
    if (!_enabled) return;
    try {
      await _api.registerPushToken(token, Platform.isIOS ? 'ios' : 'android');
    } catch (e) {
      debugPrint('[Alertas] Token push no registrado: ${asFailure(e).message}');
    }
  }

  /// Consulta inmediata (sondeo, push recibido o pantalla actualizada).
  Future<void> checkNow() async {
    if (!_enabled || _checking) return;
    _checking = true;
    try {
      final alerts = await _api.fetchActive();
      await _apply(alerts);
      state = state.copyWith(lastCheck: DateTime.now(), clearError: true);
    } catch (e) {
      state = state.copyWith(lastError: asFailure(e).message);
    } finally {
      _checking = false;
    }
  }

  Future<void> _apply(List<EmergencyAlert> alerts) async {
    final emergencies = alerts.where((a) => a.sound != null).toList()
      ..sort((a, b) => b.detectedAt.compareTo(a.detectedAt));
    final previous = {for (final a in state.active) a.id: a};
    state = state.copyWith(active: emergencies);

    // Alertas que se resolvieron o que el usuario ya reconoció: silencio y
    // retiro de la bandeja de este teléfono.
    final stillPending = state.pending.map((a) => a.id).toSet();
    for (final id in previous.keys) {
      if (!stillPending.contains(id)) {
        await _notifications.cancel(id);
        if (_presentingId == id) await _sound.stop();
      }
    }

    final fresh = <EmergencyAlert>[];
    for (final alert in state.pending) {
      final known = _notified[alert.id];
      if (known == null || _rank(alert.severity) > _rank(known)) {
        fresh.add(alert);
        _notified[alert.id] = alert.severity;
      }
    }
    if (fresh.isEmpty) {
      if (_foreground) await _resumeSoundIfNeeded();
      return;
    }
    await _persistNotified();

    // La más grave primero (sismo fuerte > leve > fuego/gas por fecha).
    fresh.sort((a, b) => _rank(b.severity).compareTo(_rank(a.severity)));
    final top = fresh.first;
    final silenced = {...state.silenced}..removeAll(fresh.map((a) => a.id));
    final dismissed = {...state.dismissed}..removeAll(fresh.map((a) => a.id));
    state = state.copyWith(silenced: silenced, dismissed: dismissed);
    if (_foreground) {
      _present(top.id);
    } else {
      for (final alert in fresh) {
        await _notifications.show(alert);
      }
    }
  }

  void _present(String alertId) {
    final alert = state.byId(alertId);
    _presentingId = alertId;
    if (alert != null &&
        alert.isActive &&
        !alert.acknowledgedByMe &&
        !state.silenced.contains(alertId) &&
        _foreground) {
      final sound = alert.sound;
      if (sound != null) unawaited(_sound.play(sound));
    }
    try {
      final router = ref.read(routerProvider);
      final target = Routes.alert(alertId);
      final current = router.routerDelegate.currentConfiguration.uri.path;
      if (current != target) unawaited(router.push(target));
    } catch (e) {
      debugPrint('[Alertas] No se pudo abrir la pantalla de alerta: $e');
    }
  }

  Future<void> _resumeSoundIfNeeded() async {
    final id = _presentingId;
    if (id == null || _sound.isPlaying) return;
    final alert = state.byId(id);
    if (alert == null ||
        !alert.isActive ||
        alert.acknowledgedByMe ||
        state.silenced.contains(id) ||
        state.dismissed.contains(id)) {
      return;
    }
    final sound = alert.sound;
    if (sound != null) await _sound.play(sound);
  }

  void _onLifecycle(AppLifecycleState lifecycle) {
    final wasForeground = _foreground;
    _foreground = lifecycle == AppLifecycleState.resumed;
    if (!_enabled) return;
    if (!_foreground && wasForeground) {
      // Sin pantalla visible no se mantiene un bucle de audio "invisible": la
      // alerta pendiente queda en la bandeja del sistema con su sonido.
      final id = _presentingId;
      final alert = id == null ? null : state.byId(id);
      unawaited(_sound.stop());
      if (alert != null &&
          alert.isActive &&
          !alert.acknowledgedByMe &&
          !state.dismissed.contains(alert.id)) {
        unawaited(_notifications.show(alert));
      }
    } else if (_foreground && !wasForeground) {
      unawaited(checkNow().then((_) => _resumeSoundIfNeeded()));
    }
  }

  // ---------------------------------------------------------------------------
  // Acciones del usuario (pantalla de alerta)
  // ---------------------------------------------------------------------------

  /// Silenciar sonido: solo en este teléfono; la alerta sigue activa.
  Future<void> silence(String alertId) async {
    state = state.copyWith(silenced: {...state.silenced, alertId});
    await _sound.stop();
  }

  /// Cerrar notificación: la quita de la bandeja y deja de insistir aquí.
  Future<void> dismiss(String alertId) async {
    state = state.copyWith(
      dismissed: {...state.dismissed, alertId},
      silenced: {...state.silenced, alertId},
    );
    if (_presentingId == alertId) _presentingId = null;
    await _sound.stop();
    await _notifications.cancel(alertId);
  }

  /// Reconocer: el backend registra quién y cuándo; los demás residentes
  /// siguen recibiendo y viendo la alerta.
  Future<String?> acknowledge(String alertId) async {
    try {
      final updated = await _api.acknowledge(alertId);
      _replace(updated);
      await _sound.stop();
      await _notifications.cancel(alertId);
      return null;
    } catch (e) {
      return asFailure(e).message;
    }
  }

  /// Resolver: solo Administrador/Operador (el backend lo valida con 403).
  Future<String?> resolve(String alertId) async {
    try {
      final updated = await _api.resolve(alertId);
      _replace(updated);
      await _sound.stop();
      await _notifications.cancel(alertId);
      unawaited(checkNow());
      return null;
    } catch (e) {
      return asFailure(e).message;
    }
  }

  void _replace(EmergencyAlert updated) {
    final list = [
      for (final a in state.active) a.id == updated.id ? updated : a,
    ];
    state = state.copyWith(active: list);
  }

  static int _rank(String severity) => switch (severity) {
        'Critical' => 3,
        'High' => 2,
        'Medium' => 1,
        _ => 0,
      };

  Future<void> _restoreNotified() async {
    try {
      final entry = await ref.read(localCacheProvider).read(_notifiedKey);
      final value = entry?.value;
      if (value is Map) {
        value.forEach((k, v) => _notified[k.toString()] = v.toString());
      }
    } catch (_) {}
  }

  Future<void> _persistNotified() async {
    try {
      // Se conservan solo las 100 más recientes.
      final entries = _notified.entries.toList();
      final kept = entries.length > 100
          ? entries.sublist(entries.length - 100)
          : entries;
      await ref
          .read(localCacheProvider)
          .write(_notifiedKey, {for (final e in kept) e.key: e.value});
    } catch (_) {}
  }
}

final alertMonitorProvider =
    NotifierProvider<AlertMonitor, AlertMonitorState>(AlertMonitor.new);
