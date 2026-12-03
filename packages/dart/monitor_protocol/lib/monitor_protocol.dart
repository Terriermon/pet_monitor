import 'dart:convert';

part 'generated.dart';

class ProtocolError implements Exception {
  final String code;
  const ProtocolError(this.code);
  @override
  String toString() => code;
}

dynamic decodeProtocol(String name, String wire) {
  final envelope = name.endsWith('Message');
  if (envelope && utf8.encode(wire).length > wireLimit) {
    throw const ProtocolError('MESSAGE_TOO_LARGE');
  }
  final dynamic value;
  try {
    value = jsonDecode(wire);
  } on FormatException {
    throw const ProtocolError('INVALID_MESSAGE');
  }
  if (value is Map<String, dynamic>) {
    final version = value['v'];
    if ((envelope || const {'PairingQr', 'Device', 'Health'}.contains(name)) &&
        version is num &&
        version.isFinite &&
        version == version.truncateToDouble() &&
        version != 1) {
      throw const ProtocolError('PROTOCOL_UNSUPPORTED');
    }
    if (envelope &&
        version == 1 &&
        value['type'] is String &&
        !messageSchemas.containsKey(value['type'])) {
      throw const ProtocolError('UNKNOWN_COMMAND');
    }
  }
  if (!valid(name, value)) throw const ProtocolError('INVALID_MESSAGE');
  return value;
}

enum Feature { video, audio, talk, capture, switchCamera, events, recordings }

enum DeviceRole { viewer, operator }

bool canUse(Capabilities capabilities, DeviceRole role, Feature feature) {
  final needsOperator = const {
    Feature.talk,
    Feature.capture,
    Feature.switchCamera,
  }.contains(feature);
  return capabilities.json[feature.name] == true &&
      (!needsOperator || role == DeviceRole.operator);
}
