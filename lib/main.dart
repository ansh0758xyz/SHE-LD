import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'login_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: "AIzaSyAxJrteC_jMtwAPp5hbCnA6a8YqjBJAq3s",
      appId: "1:269330699582:web:413a72265f2da8f343c86f", // Yeh aapke screenshot mein hai
      messagingSenderId: "269330699582",
      projectId: "she-ld-85930", // Yeh bhi aapke project ki ID hai
      authDomain: "she-ld-85930.firebaseapp.com",
    ),
  );

  runApp(const SheLdApp());
}

class SheLdApp extends StatelessWidget {
  const SheLdApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SHE-LD',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const LoginScreen(),
    );
  }
}