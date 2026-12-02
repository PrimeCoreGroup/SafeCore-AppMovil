import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../domain/emergency_alert.dart';

/// Notificaciones del sistema para alertas de emergencia.
///
/// En Android 8+ el sonido pertenece al CANAL: se crean dos canales con los
/// audios entregados (`res/raw/alarma_sismo.wav` y `res/raw/alarma_fuego_gas.wav`).
/// Los mismos canales los usa FCM (`android.notification.channel_id`) cuando la
/// app está cerrada, por eso deben existir desde el primer arranque.
///
/// Limitaciones del sistema operativo (documentadas en el informe):
/// * Un canal solo puede cambiar de sonido reinstalando la app o con otro id.
/// * El usuario puede silenciar el canal o activar "No molestar"; la app no
///   puede saltarse esa decisión.
/// * El sonido del canal se reproduce una vez (no en bucle).
class LocalAlertNotifications {
  LocalAlertNotifications({FlutterLocalNotificationsPlugin? plugin})
      : _injected = plugin;

  final FlutterLocalNotificationsPlugin? _injected;
  FlutterLocalNotificationsPlugin? _instance;

  // Se crea al inicializar, nunca en el arranque (las pruebas no tienen plugin).
  FlutterLocalNotificationsPlugin get _plugin =>
      _instance ??= _injected ?? FlutterLocalNotificationsPlugin();
  final _taps = StreamController<String>.broadcast();
  bool _ready = false;
  Future<void>? _initializing;

  /// Ids de alerta tocados por el usuario en la bandeja del sistema.
  Stream<String> get taps => _taps.stream;

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null && payload.isNotEmpty) _taps.add(payload);
        },
      );
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      for (final sound in AlertSound.values) {
        await android?.createNotificationChannel(AndroidNotificationChannel(
          sound.channelId,
          sound.channelName,
          description: sound.channelDescription,
          importance: Importance.max,
          playSound: true,
          sound: RawResourceAndroidNotificationSound(sound.rawResource),
          enableVibration: true,
          enableLights: true,
          ledColor: const Color(0xFFE53935),
        ));
      }
      // Canal genérico declarado en el AndroidManifest para FCM.
      await android?.createNotificationChannel(const AndroidNotificationChannel(
        'safecore_alerts',
        'Avisos de SafeCore',
        description: 'Avisos generales y fallas de sensores',
        importance: Importance.high,
      ));
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) &&
          payload != null &&
          payload.isNotEmpty) {
        _taps.add(payload);
      }
      _ready = true;
    } catch (e) {
      // Sin plugin (pruebas de widgets) o plataforma no compatible.
      debugPrint('[Alertas] Notificaciones locales no disponibles: ${e.runtimeType}');
    }
  }

  /// Android 13+ exige el permiso POST_NOTIFICATIONS en tiempo de ejecución.
  Future<bool> requestPermission() async {
    await initialize();
    if (!_ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestNotificationsPermission();
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final iosGranted =
          await ios?.requestPermissions(alert: true, sound: true, badge: true);
      return granted ?? iosGranted ?? true;
    } catch (_) {
      return false;
    }
  }

  /// Muestra (o actualiza) la notificación de una alerta. Usa un id estable
  /// por alerta para que repetirla no cree duplicados en la bandeja.
  Future<void> show(EmergencyAlert alert) async {
    await initialize();
    final sound = alert.sound;
    if (!_ready || sound == null) return;
    try {
      await _plugin.show(
        notificationIdFor(alert.id),
        alert.headline,
        alert.summary,
        NotificationDetails(
          android: AndroidNotificationDetails(
            sound.channelId,
            sound.channelName,
            channelDescription: sound.channelDescription,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.alarm,
            playSound: true,
            sound: RawResourceAndroidNotificationSound(sound.rawResource),
            color: const Color(0xFFE53935),
            ticker: alert.headline,
            onlyAlertOnce: true,
            autoCancel: false,
            visibility: NotificationVisibility.public,
            styleInformation: BigTextStyleInformation(alert.summary),
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
            sound: '${sound.rawResource}.wav',
            interruptionLevel: InterruptionLevel.timeSensitive,
          ),
        ),
        payload: alert.id,
      );
    } catch (e) {
      debugPrint('[Alertas] No se pudo mostrar la notificación: ${e.runtimeType}');
    }
  }

  /// "Cerrar notificación": la quita de la bandeja de este teléfono.
  Future<void> cancel(String alertId) async {
    if (!_ready) return;
    try {
      await _plugin.cancel(notificationIdFor(alertId));
    } catch (_) {}
  }

  static int notificationIdFor(String alertId) =>
      alertId.hashCode & 0x7fffffff;

  Future<void> dispose() => _taps.close();
}
