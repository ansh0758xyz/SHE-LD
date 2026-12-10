import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'login_screen.dart';
import 'emergency_contacts_screen.dart';
import 'route_safety_map_screen.dart';
import 'shake_service.dart'; // 1. Shake Service Import ki gayi hai

class EmergencyDashboardScreen extends StatefulWidget {
  const EmergencyDashboardScreen({super.key});

  @override
  State<EmergencyDashboardScreen> createState() =>
      _EmergencyDashboardScreenState();
}

class _EmergencyDashboardScreenState extends State<EmergencyDashboardScreen> {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  // 2. Shake Service ka instance banaya gaya hai
  final ShakeService _shakeService = ShakeService();

  bool _isLoadingLocation = false;
  String _locationMessage = "Tap the SOS button or Shake phone for instant help!";

  @override
  void initState() {
    super.initState();
    // 3. App khulte hi background mein shake listening start ho jayegi
    _shakeService.listenForShake(() {
      if (!_isLoadingLocation) {
        _triggerSOS(); // Shake hone par automatic SOS trigger hoga
      }
    });
  }

  void _openRouteSafetyMap() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const RouteSafetyMapScreen(),
      ),
    );
  }

  // Logout Function
  Future<void> _handleLogout() async {
    await _auth.signOut();
    if (!mounted) return;

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  // Send WhatsApp Message
  Future<void> _sendWhatsApp(String phone, String mapsUrl) async {
    final cleanPhone = phone.replaceAll(RegExp(r'\D'), '');
    final message = Uri.encodeComponent(
      "🚨 EMERGENCY! I need help immediately. My live location: $mapsUrl",
    );
    final url = Uri.parse("https://wa.me/$cleanPhone?text=$message");

    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } else {
        throw 'Could not launch WhatsApp';
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('WhatsApp Error: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  // Send SMS Message (Works without internet via cellular network)
  Future<void> _sendSMS(String phone, String mapsUrl) async {
    final cleanPhone = phone.replaceAll(RegExp(r'\D'), '');
    final message =
        "🚨 EMERGENCY! I need help immediately. My live location: $mapsUrl";

    // sms: URI scheme
    final url =
        Uri.parse("sms:$cleanPhone?body=${Uri.encodeComponent(message)}");

    try {
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } else {
        throw 'Could not launch SMS app';
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('SMS Error: $e'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  // Live Location Access & Broadcast Options Dialog
  Future<void> _triggerSOS() async {
    setState(() {
      _isLoadingLocation = true;
      _locationMessage = "Fetching current GPS coordinates...";
    });

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        throw Exception('Location services are disabled. Turn on GPS.');
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          throw Exception('Location permissions are denied.');
        }
      }

      if (permission == LocationPermission.deniedForever) {
        throw Exception('Location permissions are permanently denied.');
      }

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );

      final String googleMapsUrl =
          "https://www.google.com/maps/search/?api=1&query=${position.latitude},${position.longitude}";

      // Fetch saved contacts from Firestore
      final String uid = _auth.currentUser!.uid;
      final contactsSnapshot = await _firestore
          .collection('users')
          .doc(uid)
          .collection('emergency_contacts')
          .get();

      setState(() {
        _isLoadingLocation = false;
        _locationMessage = "📍 Location Captured! Choose dispatch method:";
      });

      if (!mounted) return;

      // Show quick choice dialog for WhatsApp vs SMS
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2C),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_rounded, color: Colors.redAccent, size: 28),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'EMERGENCY BROADCAST',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select your trusted contact to send emergency alert via WhatsApp or SMS:',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 12),
                contactsSnapshot.docs.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8.0),
                        child: Text(
                          'No emergency contacts saved yet! Add a contact first.',
                          style: TextStyle(
                            color: Colors.orangeAccent,
                            fontSize: 13,
                          ),
                        ),
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: contactsSnapshot.docs.length,
                          itemBuilder: (context, index) {
                            final data = contactsSnapshot.docs[index].data();
                            final name = data['name'] ?? 'Contact';
                            final phone = data['phone'] ?? '';

                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.black26,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    phone,
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.green,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                          ),
                                          icon: const Icon(Icons.chat, size: 14),
                                          label: const Text(
                                            'WhatsApp',
                                            style: TextStyle(fontSize: 11),
                                          ),
                                          onPressed: () {
                                            Navigator.pop(context);
                                            _sendWhatsApp(phone, googleMapsUrl);
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: ElevatedButton.icon(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.blueAccent,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 4,
                                            ),
                                          ),
                                          icon: const Icon(Icons.sms, size: 14),
                                          label: const Text(
                                            'SMS (Offline)',
                                            style: TextStyle(fontSize: 11),
                                          ),
                                          onPressed: () {
                                            Navigator.pop(context);
                                            _sendSMS(phone, googleMapsUrl);
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
            ),
          ],
        ),
      );
    } catch (e) {
      setState(() {
        _isLoadingLocation = false;
        _locationMessage = "Error: ${e.toString()}";
      });

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString()),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final User? user = _auth.currentUser;

    return Scaffold(
      backgroundColor: const Color(0xFF121218),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: const Color(0xFF1E1E2C),
        title: const Row(
          children: [
            Icon(Icons.shield_outlined, color: Colors.deepPurpleAccent),
            SizedBox(width: 8),
            Text(
              'SHE-LD',
              style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.alt_route, color: Colors.cyanAccent),
            tooltip: 'Route Safety Map',
            onPressed: _openRouteSafetyMap,
          ),
          IconButton(
            icon: const Icon(Icons.contacts, color: Colors.white70),
            tooltip: 'Emergency Contacts',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const EmergencyContactsScreen(),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.redAccent),
            tooltip: 'Logout',
            onPressed: _handleLogout,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // User Profile Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E1E2C),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.deepPurpleAccent.withOpacity(0.3),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.deepPurpleAccent.withOpacity(0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.person,
                        color: Colors.deepPurpleAccent,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'PROTECTED USER',
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.grey,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user?.email ?? 'User',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Route Safety Monitor Quick Card
              InkWell(
                onTap: _openRouteSafetyMap,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E2C),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.cyanAccent.withOpacity(0.35),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.alt_route, color: Colors.cyanAccent, size: 22),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Route Risk Monitor',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              'View color-coded safe & unsafe zones along route',
                              style: TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        color: Colors.white54,
                      ),
                    ],
                  ),
                ),
              ),

              const Spacer(),

              // SOS Panic Button
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onTap: _isLoadingLocation ? null : _triggerSOS,
                      child: Container(
                        width: 200,
                        height: 200,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const RadialGradient(
                            colors: [Color(0xFFFF3366), Color(0xFF990026)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF3366).withOpacity(0.5),
                              blurRadius: 30,
                              spreadRadius: 10,
                            ),
                          ],
                        ),
                        child: Center(
                          child: _isLoadingLocation
                              ? const CircularProgressIndicator(
                                  color: Colors.white,
                                )
                              : const Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.touch_app,
                                      color: Colors.white,
                                      size: 36,
                                    ),
                                    SizedBox(height: 6),
                                    Text(
                                      'SOS',
                                      style: TextStyle(
                                        fontSize: 36,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                        letterSpacing: 2,
                                      ),
                                    ),
                                    Text(
                                      'TAP OR SHAKE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.white70,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E2C),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        _locationMessage,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: _isLoadingLocation
                              ? Colors.orangeAccent
                              : Colors.white70,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}