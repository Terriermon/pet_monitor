import 'dart:convert';
import 'package:crypto/crypto.dart';

// Fixed-size credential for the v1 auth envelope, including short or Unicode keys.
String viewingToken(String key) => sha256.convert(utf8.encode(key)).toString();
