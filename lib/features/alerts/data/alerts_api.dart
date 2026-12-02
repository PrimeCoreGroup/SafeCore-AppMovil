import '../../../core/network/api_client.dart';
import '../../../core/network/api_endpoints.dart';
import '../../../core/utils/json_utils.dart';
import '../domain/emergency_alert.dart';

/// Acceso a las alertas del usuario y al registro de tokens push.
abstract interface class AlertsApi {
  Future<List<EmergencyAlert>> fetchActive();
  Future<EmergencyAlert> fetch(String id);

  /// Confirmación individual: los demás destinatarios siguen viendo la alerta.
  Future<EmergencyAlert> acknowledge(String id);

  /// Cierre autorizado (Administrador/Operador): cambia el estado para todos.
  Future<EmergencyAlert> resolve(String id);

  Future<void> registerPushToken(String token, String platform);
  Future<void> unregisterPushToken(String token);
}

class RemoteAlertsApi implements AlertsApi {
  RemoteAlertsApi(this._api);
  final ApiClient _api;

  @override
  Future<List<EmergencyAlert>> fetchActive() async => EmergencyAlert.listFromJson(
        await _api.get(ApiEndpoints.alerts,
            query: {'activeOnly': true, 'page': 1, 'pageSize': 20}),
      );

  @override
  Future<EmergencyAlert> fetch(String id) async =>
      EmergencyAlert.fromJson(asJson(await _api.get(ApiEndpoints.alert(id))));

  @override
  Future<EmergencyAlert> acknowledge(String id) async => EmergencyAlert.fromJson(
      asJson(await _api.post(ApiEndpoints.acknowledgeAlert(id))));

  @override
  Future<EmergencyAlert> resolve(String id) async => EmergencyAlert.fromJson(
      asJson(await _api.post(ApiEndpoints.resolveAlert(id))));

  @override
  Future<void> registerPushToken(String token, String platform) =>
      _api.post(ApiEndpoints.pushTokens,
          body: {'token': token, 'platform': platform});

  @override
  Future<void> unregisterPushToken(String token) =>
      _api.post(ApiEndpoints.unregisterPushToken,
          body: {'token': token, 'platform': 'android'});
}

/// Modo demostración: no hay Edge ni backend reales, por lo que no se
/// generan alertas sísmicas (la app no inventa eventos).
class DemoAlertsApi implements AlertsApi {
  @override
  Future<List<EmergencyAlert>> fetchActive() async => const [];

  @override
  Future<EmergencyAlert> fetch(String id) =>
      Future.error(StateError('Sin alertas en modo demostración'));

  @override
  Future<EmergencyAlert> acknowledge(String id) => fetch(id);

  @override
  Future<EmergencyAlert> resolve(String id) => fetch(id);

  @override
  Future<void> registerPushToken(String token, String platform) async {}

  @override
  Future<void> unregisterPushToken(String token) async {}
}
