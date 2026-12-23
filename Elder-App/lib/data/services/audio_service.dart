import 'package:audioplayers/audioplayers.dart';

class AudioService {
  static final AudioService _instance = AudioService._internal();
  factory AudioService() => _instance;
  AudioService._internal();

  final AudioPlayer _player = AudioPlayer();

  Future<void> playAlertSound(String assetPath) async {
    await _player.play(AssetSource(assetPath));
  }

  Future<void> stopSound() async {
    await _player.stop();
  }
}
