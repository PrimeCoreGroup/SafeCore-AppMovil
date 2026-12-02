import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/security/roles.dart';
import '../../../core/utils/date_formatter.dart';
import '../../authentication/presentation/providers/auth_controller.dart';
import '../application/alert_monitor.dart';
import '../domain/emergency_alert.dart';

const _alertRed = Color(0xFFE53935);
const _alertRedDark = Color(0xFFB71C1C);

/// Pantalla de emergencia a pantalla completa.
///
/// Diseño basado en la referencia entregada (aviso "Sismo cercano" de
/// Android): ícono rojo redondeado con línea de pulso, título corto y una
/// línea con lo que se espera, más el detalle que pide el proyecto.
///
/// Acciones diferenciadas:
/// * Silenciar: detiene el audio solo en este teléfono.
/// * Reconocer: el backend registra quién y cuándo; la alerta sigue activa
///   para los demás residentes.
/// * Cerrar: retira la notificación de este teléfono.
/// * Resolver: solo Administrador/Operador; cierra la alerta para todos.
class EmergencyAlertPage extends ConsumerStatefulWidget {
  const EmergencyAlertPage({super.key, required this.alertId});
  final String alertId;

  @override
  ConsumerState<EmergencyAlertPage> createState() => _EmergencyAlertPageState();
}

class _EmergencyAlertPageState extends ConsumerState<EmergencyAlertPage> {
  EmergencyAlert? _fetched;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Abierta desde la bandeja tras un reinicio: aún no está en el estado.
    if (ref.read(alertMonitorProvider).byId(widget.alertId) == null) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final alert = await ref.read(alertsApiProvider).fetch(widget.alertId);
      if (mounted) setState(() => _fetched = alert);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo cargar la alerta.');
    }
  }

  void _close() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.home);
    }
  }

  Future<void> _run(Future<String?> Function() action, String done,
      {bool closeAfter = false}) async {
    setState(() => _busy = true);
    final error = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error ?? done)),
    );
    if (error == null && closeAfter) _close();
  }

  @override
  Widget build(BuildContext context) {
    final monitor = ref.watch(alertMonitorProvider);
    final notifier = ref.read(alertMonitorProvider.notifier);
    final alert = monitor.byId(widget.alertId) ?? _fetched;
    final canResolve =
        ref.watch(canProvider(Permission.manageRisks));
    final silenced = monitor.silenced.contains(widget.alertId);

    return Scaffold(
      backgroundColor: _alertRedDark,
      body: SafeArea(
        child: alert == null
            ? _Loading(error: _error, onClose: _close, onRetry: _load)
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      key: const Key('alert-close'),
                      tooltip: 'Cerrar notificación',
                      color: Colors.white,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () async {
                        await notifier.dismiss(widget.alertId);
                        if (!mounted) return;
                        _close();
                      },
                    ),
                  ),
                  _AlertBanner(alert: alert),
                  const SizedBox(height: 16),
                  _DetailCard(alert: alert),
                  const SizedBox(height: 16),
                  if (alert.isActive && !alert.acknowledgedByMe)
                    FilledButton.icon(
                      key: const Key('alert-acknowledge'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: _alertRedDark,
                        minimumSize: const Size.fromHeight(52),
                      ),
                      onPressed: _busy
                          ? null
                          : () => _run(() => notifier.acknowledge(alert.id),
                              'Recepción confirmada. La alerta sigue activa para los demás residentes.'),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: const Text('Reconocer: recibí la alerta'),
                    )
                  else if (alert.acknowledgedByMe)
                    _InfoLine(
                      icon: Icons.verified_rounded,
                      text: alert.acknowledgedAt == null
                          ? 'Ya confirmaste la recepción.'
                          : 'Confirmaste la recepción el ${DateFormatter.dateTime(alert.acknowledgedAt!)}.',
                    ),
                  const SizedBox(height: 10),
                  if (alert.isActive)
                    OutlinedButton.icon(
                      key: const Key('alert-silence'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white70),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: silenced
                          ? null
                          : () => notifier.silence(alert.id),
                      icon: Icon(silenced
                          ? Icons.volume_off_rounded
                          : Icons.volume_off_outlined),
                      label: Text(silenced
                          ? 'Sonido silenciado en este teléfono'
                          : 'Silenciar sonido'),
                    ),
                  if (canResolve && alert.isActive) ...[
                    const SizedBox(height: 10),
                    TextButton.icon(
                      key: const Key('alert-resolve'),
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: _busy ? null : () => _confirmResolve(alert),
                      icon: const Icon(Icons.task_alt_rounded),
                      label: const Text('Resolver alerta (cierra el evento para todos)'),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const _SafetyTips(),
                ],
              ),
      ),
    );
  }

  Future<void> _confirmResolve(EmergencyAlert alert) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('¿Resolver la alerta?'),
        content: const Text(
            'La alerta se marcará como resuelta para todos los usuarios del inmueble. '
            'El historial y los reconocimientos se conservan.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Resolver')),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _run(() => ref.read(alertMonitorProvider.notifier).resolve(alert.id),
          'Alerta resuelta.',
          closeAfter: true);
    }
  }
}

/// Tarjeta tipo notificación: ícono rojo con pulso, origen y hora, título y resumen.
class _AlertBanner extends StatelessWidget {
  const _AlertBanner({required this.alert});
  final EmergencyAlert alert;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: _alertRed,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              alert.isSeismic
                  ? Icons.monitor_heart_outlined
                  : alert.riskType == 'Fire'
                      ? Icons.local_fire_department_rounded
                      : Icons.air_rounded,
              color: Colors.white,
              size: 34,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SafeCore · ${DateFormatter.time(alert.detectedAt)}',
                  style: const TextStyle(color: Colors.black54, fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(
                  alert.headline,
                  key: const Key('alert-headline'),
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.black87),
                ),
                const SizedBox(height: 4),
                Text(alert.summary,
                    style: const TextStyle(fontSize: 15, color: Colors.black87)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.alert});
  final EmergencyAlert alert;

  @override
  Widget build(BuildContext context) {
    String? measure(double? v) => v == null ? null : '${v.toStringAsFixed(2)} m/s²';
    final rows = <(String, String)>[
      ('Inmueble', alert.propertyName ?? 'Sin inmueble asignado'),
      if (alert.zoneName != null) ('Zona', alert.zoneName!),
      ('Dispositivo', [alert.deviceName, alert.deviceSerialNumber].whereType<String>().join(' · ').isEmpty
          ? 'Sin dispositivo'
          : [alert.deviceName, alert.deviceSerialNumber].whereType<String>().join(' · ')),
      ('Tipo de evento', alert.eventTypeLabel),
      ('Severidad', '${alert.severityLabel}${alert.level == null ? '' : alert.level == 'Strong' ? ' (fuerte)' : ' (leve)'}'),
      ('Fecha y hora', DateFormatter.dateTime(alert.detectedAt)),
      ('Estado', alert.statusLabel),
      if (measure(alert.peakAcceleration) != null)
        ('Aceleración pico', measure(alert.peakAcceleration)!),
      if (measure(alert.rmsAcceleration) != null)
        ('Aceleración RMS', measure(alert.rmsAcceleration)!),
      ('Confirmaciones', '${alert.acknowledgementCount} usuario(s)'),
    ];
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Detalle del evento',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (alert.description != null) ...[
              const SizedBox(height: 8),
              Text(alert.description!),
            ],
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: Text(label,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ),
                    Expanded(
                      child: Text(value,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text, style: const TextStyle(color: Colors.white))),
        ],
      );
}

class _SafetyTips extends StatelessWidget {
  const _SafetyTips();

  @override
  Widget build(BuildContext context) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Qué hacer',
              style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 16)),
          SizedBox(height: 6),
          _InfoLine(
              icon: Icons.directions_walk_rounded,
              text: 'Mantén la calma y dirígete a la zona segura más cercana.'),
          SizedBox(height: 4),
          _InfoLine(
              icon: Icons.elevator_outlined,
              text: 'No uses ascensores; sigue las rutas de evacuación.'),
          SizedBox(height: 4),
          _InfoLine(
              icon: Icons.call_rounded,
              text: 'Emergencias: Bomberos 116 · Policía 105 · SAMU 106.'),
        ],
      );
}

class _Loading extends StatelessWidget {
  const _Loading({required this.error, required this.onClose, required this.onRetry});
  final String? error;
  final VoidCallback onClose;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error == null)
              const CircularProgressIndicator(color: Colors.white)
            else ...[
              Text(error!, style: const TextStyle(color: Colors.white)),
              TextButton(
                onPressed: onRetry,
                child: const Text('Reintentar',
                    style: TextStyle(color: Colors.white)),
              ),
            ],
            TextButton(
              onPressed: onClose,
              child: const Text('Cerrar', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
}
