import 'dart:io';

const signalingPort = 10086;

/// A bare IP uses the app's signaling port. A bare hostname uses TLS.
String? signalingAddress(String input) {
  final value = input.trim();
  if (value.isEmpty || RegExp(r'\s').hasMatch(value)) return null;
  try {
    final literal = value.startsWith('[') && value.endsWith(']')
        ? value.substring(1, value.length - 1)
        : value;
    final ip = InternetAddress.tryParse(literal);
    if (ip != null) {
      return Uri(
        scheme: 'ws',
        host: ip.address,
        port: signalingPort,
        path: '/calls/ws',
      ).toString();
    }
    final uri = Uri.parse(value.contains('://') ? value : 'wss://$value');
    final scheme = switch (uri.scheme) {
      'http' || 'ws' => 'ws',
      'https' || 'wss' => 'wss',
      _ => null,
    };
    if (scheme == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return null;
    }
    return uri
        .replace(
          scheme: scheme,
          path: uri.path.isEmpty || uri.path == '/' ? '/calls/ws' : uri.path,
        )
        .toString();
  } on FormatException {
    return null;
  }
}
