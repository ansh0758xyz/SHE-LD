import 'dart:math';
import 'package:sensors_plus/sensors_plus.dart'; // Sahi import

class ShakeService {
  DateTime _lastShakeTime = DateTime.now();

  void listenForShake(Function onShake) {
    accelerometerEvents.listen((AccelerometerEvent event) {
      // G-force calculation
      double gForce = sqrt(event.x * event.x + event.y * event.y + event.z * event.z) / 9.81;

      // Threshold check (2.7g matlab tez shake karna)
      if (gForce > 2.7) {
        DateTime now = DateTime.now();
        // 3 seconds ka cooldown taaki baar-baar trigger na ho
        if (now.difference(_lastShakeTime) > const Duration(seconds: 3)) {
          _lastShakeTime = now;
          onShake(); // SOS function call ho jayega
        }
      }
    });
  }
}