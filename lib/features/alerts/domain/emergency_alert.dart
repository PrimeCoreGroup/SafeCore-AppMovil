import '../../../core/utils/date_formatter.dart';
import '../../../core/utils/json_utils.dart';

/// Sonido que corresponde a cada tipo de alerta.
///
/// Se inspeccionaron los dos audios entregados:
/// * `alarma_sismo.wav` (29 s): sirena de barrido 500–930 Hz, la alarma
///   sísmica peruana. → sismos.
/// * `alarma_fuego_gas.wav` (18,6 s): pitidos agudos de ~4,6 kHz, propios de un
///   detector de humo/gas. → incendio y gas/humo.
enum AlertSound {
  seismic(
    asset: 'sounds/alarma_sismo.wav',
    rawResource: 'alarma_sismo',
    channelId: 'safecore_seismic',
    channelName: 'Alertas sísmicas',
    channelDescription: 'Sismos detectados por los dispositivos de tu inmueble',
  ),
  fireGas(
    asset: 'sounds/alarma_fuego_gas.wav',
    rawResource: 'alarma_fuego_gas',
    channelId: 'safecore_fire_gas',
    channelName: 'Alertas de incendio y gas',
    channelDescription: 'Incendio, humo o gas detectados en tu inmueble',
  );

  const AlertSound({
    required this.asset,
    required this.rawResource,
    required this.channelId,
    required this.channelName,
    required this.channelDescription,
  });

  /// Ruta relativa a `assets/` (formato de `AssetSource` de audioplayers).
  final String asset;

  /// Nombre en `android/app/src/main/res/raw` (sonido del canal Android).
  final String rawResource;
  final String channelId;
  final String channelName;
  final String channelDescription;

  static AlertSound? forRiskType(String riskType) => switch (riskType) {
        'Earthquake' => AlertSound.seismic,
        'Fire' || 'GasOrSmoke' => AlertSound.fireGas,
        _ => null,
      };
}

/// Alerta vista por el usuario (`GET /api/alerts`). Solo incluye alertas de
/// los inmuebles/zonas que el usuario tiene asignados.
class EmergencyAlert {
  const EmergencyAlert({
    required this.id,
    required this.riskType,
    required this.eventLabel,
    required this.severity,
    required this.status,
    required this.isActive,
    required this.origin,
    required this.detectedAt,
    this.level,
    this.resolvedAt,
    this.description,
    this.peakAcceleration,
    this.rmsAcceleration,
    this.deviceId,
    this.deviceName,
    this.deviceSerialNumber,
    this.zoneName,
    this.propertyName,
    this.acknowledgedByMe = false,
    this.acknowledgedAt,
    this.acknowledgementCount = 0,
  });

  final String id;
  final String riskType;
  final String eventLabel;
  final String severity;
  final String? level;
  final String status;
  final bool isActive;
  final String origin;
  final DateTime detectedAt;
  final DateTime? resolvedAt;
  final String? description;
  final double? peakAcceleration;
  final double? rmsAcceleration;
  final String? deviceId;
  final String? deviceName;
  final String? deviceSerialNumber;
  final String? zoneName;
  final String? propertyName;
  final bool acknowledgedByMe;
  final DateTime? acknowledgedAt;
  final int acknowledgementCount;

  factory EmergencyAlert.fromJson(Json j) => EmergencyAlert(
        id: readString(j, 'id'),
        riskType: readString(j, 'riskType'),
        eventLabel: readString(j, 'eventLabel', 'Alerta'),
        severity: readString(j, 'severity', 'High'),
        level: readStringOrNull(j, 'level'),
        status: readString(j, 'status', 'Open'),
        isActive: readBool(j, 'isActive',
            fallback: readString(j, 'status') != 'Resolved'),
        origin: readString(j, 'origin'),
        detectedAt: DateFormatter.tryParse(j['detectedAt']) ?? DateTime.now(),
        resolvedAt: DateFormatter.tryParse(j['resolvedAt']),
        description: readStringOrNull(j, 'description'),
        peakAcceleration: readDouble(j, 'peakAcceleration'),
        rmsAcceleration: readDouble(j, 'rmsAcceleration'),
        deviceId: readStringOrNull(j, 'deviceId'),
        deviceName: readStringOrNull(j, 'deviceName'),
        deviceSerialNumber: readStringOrNull(j, 'deviceSerialNumber'),
        zoneName: readStringOrNull(j, 'zoneName'),
        propertyName: readStringOrNull(j, 'propertyName'),
        acknowledgedByMe: readBool(j, 'acknowledgedByMe'),
        acknowledgedAt: DateFormatter.tryParse(j['acknowledgedAt']),
        acknowledgementCount: readInt(j, 'acknowledgementCount') ?? 0,
      );

  static List<EmergencyAlert> listFromJson(Object? raw) =>
      asJsonList(raw).map(EmergencyAlert.fromJson).toList();

  AlertSound? get sound => AlertSound.forRiskType(riskType);

  bool get isSeismic => riskType == 'Earthquake';

  bool get isCritical => severity == 'Critical';

  String get severityLabel => switch (severity) {
        'Critical' => 'Crítica',
        'High' => 'Alta',
        'Medium' => 'Media',
        'Low' => 'Baja',
        _ => severity,
      };

  String get statusLabel => switch (status) {
        'Open' => 'Activa',
        'Acknowledged' => 'En atención',
        'Resolved' => 'Resuelta',
        _ => status,
      };

  String get eventTypeLabel => switch (riskType) {
        'Earthquake' => 'Sismo',
        'Fire' => 'Incendio',
        'GasOrSmoke' => 'Gas o humo',
        'SensorFault' => 'Falla de sensor',
        _ => riskType,
      };

  String get location {
    if (propertyName == null) return 'Ubicación sin asignar';
    return zoneName == null ? propertyName! : '$propertyName · $zoneName';
  }

  /// Texto de la notificación del sistema (inspirado en el aviso de sismos de
  /// Android: título corto y una línea con lo que se espera).
  String get headline => switch (riskType) {
        'Earthquake' => isCritical ? 'Sismo fuerte detectado' : 'Sismo detectado',
        'Fire' => 'Alerta de incendio',
        'GasOrSmoke' => 'Gas o humo detectado',
        _ => eventLabel,
      };

  String get summary {
    final what = switch (riskType) {
      'Earthquake' => isCritical
          ? 'Se detectó un movimiento fuerte.'
          : 'Se detectó un movimiento brusco.',
      'Fire' => 'Temperatura elevada: posible incendio.',
      'GasOrSmoke' => 'Concentración de gas o humo.',
      _ => eventLabel,
    };
    return '$what $location${deviceName == null ? '' : ' · $deviceName'}.';
  }
}
