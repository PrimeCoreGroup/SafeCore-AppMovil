import 'package:flutter_test/flutter_test.dart';
import 'package:safecore_mobile/core/utils/date_formatter.dart';
import 'package:safecore_mobile/features/alerts/domain/emergency_alert.dart';

void main() {
  group('Contrato GET /api/alerts', () {
    final json = {
      'id': 'b1f0e8a4-0000-4000-8000-000000000001',
      'riskType': 'Earthquake',
      'eventLabel': 'Sismo fuerte',
      'severity': 'Critical',
      'level': 'Strong',
      'status': 'Open',
      'isActive': true,
      'origin': 'Edge',
      'detectedAt': '2026-12-02T17:34:10.0000000Z',
      'resolvedAt': null,
      'description': 'Movimiento fuerte detectado por Nodo A: RMS 6.20 m/s², pico 9.00 m/s², duración 250 ms.',
      'peakAcceleration': 9.0,
      'rmsAcceleration': 6.2,
      'deviceId': 'd0000000-0000-4000-8000-000000000001',
      'deviceName': 'Nodo A',
      'deviceSerialNumber': 'ESP32-001',
      'zoneId': 'z0000000-0000-4000-8000-000000000001',
      'zoneName': 'Piso 1',
      'propertyId': 'p0000000-0000-4000-8000-000000000001',
      'propertyName': 'Inmueble A',
      'acknowledgedByMe': false,
      'acknowledgedAt': null,
      'acknowledgementCount': 1,
    };

    test('mapea todos los campos de la alerta', () {
      final alert = EmergencyAlert.fromJson(json);
      expect(alert.isSeismic, isTrue);
      expect(alert.isCritical, isTrue);
      expect(alert.detectedAt.isUtc, isTrue);
      expect(alert.detectedAt, DateTime.utc(2026, 12, 2, 17, 34, 10));
      expect(alert.location, 'Inmueble A · Piso 1');
      expect(alert.headline, 'Sismo fuerte detectado');
      expect(alert.sound, AlertSound.seismic);
      expect(alert.acknowledgementCount, 1);
      expect(alert.peakAcceleration, 9.0);
    });

    test('cada tipo de alerta usa su audio', () {
      expect(AlertSound.forRiskType('Earthquake'), AlertSound.seismic);
      expect(AlertSound.forRiskType('Fire'), AlertSound.fireGas);
      expect(AlertSound.forRiskType('GasOrSmoke'), AlertSound.fireGas);
      expect(AlertSound.forRiskType('SensorFault'), isNull);
      expect(AlertSound.seismic.rawResource, 'alarma_sismo');
      expect(AlertSound.fireGas.asset, 'sounds/alarma_fuego_gas.wav');
    });
  });

  group('Fechas UTC del backend', () {
    test('sin zona horaria se interpreta como UTC', () {
      expect(DateFormatter.tryParse('2026-12-02T17:00:00'),
          DateTime.utc(2026, 12, 2, 17));
      expect(DateFormatter.tryParse('2026-12-02T17:00:00Z'),
          DateTime.utc(2026, 12, 2, 17));
      expect(DateFormatter.tryParse('2026-12-02T12:00:00-05:00'),
          DateTime.utc(2026, 12, 2, 17));
    });
  });
}
