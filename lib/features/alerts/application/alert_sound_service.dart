import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../domain/emergency_alert.dart';

/// Reproduce en bucle el audio de la alerta mientras la app está abierta.
///
/// * Un único reproductor: nunca suenan dos alarmas a la vez.
/// * Pedir el mismo sonido que ya suena no lo reinicia (sin duplicados).
/// * Usa el flujo de audio de alarma de Android para que se oiga aunque el
///   volumen multimedia esté bajo (respeta el volumen de alarma del teléfono).
class AlertSoundService {
  AudioPlayer? _player;
  AlertSound? _playing;

  AlertSound? get playing => _playing;
  bool get isPlaying => _playing != null;

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = AudioPlayer(playerId: 'safecore-alert');
    _player = player;
    return player;
  }

  Future<void> play(AlertSound sound) async {
    if (_playing == sound) return;
    try {
      final player = _ensurePlayer();
      await player.stop();
      await player.setAudioContext(AudioContext(
        android: AudioContextAndroid(
          usageType: AndroidUsageType.alarm,
          contentType: AndroidContentType.sonification,
          audioFocus: AndroidAudioFocus.gainTransient,
          stayAwake: true,
        ),
      ));
      await player.setReleaseMode(ReleaseMode.loop);
      await player.play(AssetSource(sound.asset), volume: 1);
      _playing = sound;
    } catch (e) {
      // Sin plugin (pruebas) o sin salida de audio: la alerta visual continúa.
      debugPrint('[Alertas] No se pudo reproducir el audio: ${e.runtimeType}');
      _playing = null;
    }
  }

  Future<void> stop() async {
    if (_playing == null) return;
    _playing = null;
    try {
      await _player?.stop();
    } catch (_) {
      // Ignorado: el reproductor ya estaba detenido o liberado.
    }
  }

  Future<void> dispose() async {
    _playing = null;
    final player = _player;
    _player = null;
    try {
      await player?.dispose();
    } catch (_) {}
  }
}
