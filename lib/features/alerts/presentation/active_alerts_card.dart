import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/utils/date_formatter.dart';
import '../application/alert_monitor.dart';

/// Lista compacta de alertas activas del usuario (inicio de residentes y
/// personal). No se muestra si no hay alertas activas.
class ActiveAlertsCard extends ConsumerWidget {
  const ActiveAlertsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active =
        ref.watch(alertMonitorProvider.select((s) => s.active)).where((a) => a.isActive).toList();
    if (active.isEmpty) return const SizedBox.shrink();
    return Card(
      key: const Key('active-alerts-card'),
      color: const Color(0xFFFFEBEE),
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text('Alertas activas en tus inmuebles',
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: Color(0xFFB71C1C))),
            ),
            for (final alert in active.take(3))
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE53935),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    alert.isSeismic
                        ? Icons.monitor_heart_outlined
                        : Icons.warning_amber_rounded,
                    color: Colors.white,
                  ),
                ),
                title: Text(alert.headline,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                    '${alert.location} · ${DateFormatter.shortDateTime(alert.detectedAt)}'
                    '${alert.acknowledgedByMe ? ' · confirmada' : ''}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push(Routes.alert(alert.id)),
              ),
          ],
        ),
      ),
    );
  }
}
