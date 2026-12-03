import "host/host_runtime.dart";
import "calls/call_home.dart";

import 'package:flutter/material.dart';

void main() => runApp(const PetMonitorApp());

class PetMonitorApp extends StatelessWidget {
  const PetMonitorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pet Monitor',
      theme: ThemeData(colorSchemeSeed: const Color(0xff376755)),
      home: const CallHome(),
    );
  }
}

@pragma('vm:entry-point')
Future<void> hostMain() => runHost();
