class SceneStreamEndpoint {
  const SceneStreamEndpoint({
    required this.url,
    required this.label,
    required this.mimeType,
  });

  final String url;
  final String label;
  final String? mimeType;

  factory SceneStreamEndpoint.fromJson(Map<String, dynamic> json) =>
      SceneStreamEndpoint(
        url: (json['url'] as String? ?? '').trim(),
        label: (json['label'] as String? ?? '').trim(),
        mimeType: json['mime_type'] as String?,
      );

  Uri get sanitizedUri => sanitizeMediaUri(Uri.parse(url));

  String get sanitizedUrl => sanitizedUri.toString();

  bool get supportsServerStart {
    final path = sanitizedUri.path.toLowerCase();
    return path.endsWith('.mp4') ||
        path.endsWith('.webm') ||
        path.endsWith('.mkv');
  }

  Uri uriAtStart(Duration position) {
    final uri = sanitizedUri;
    if (!supportsServerStart || position <= Duration.zero) return uri;

    final seconds = (position.inMilliseconds / 1000).toStringAsFixed(3);
    final start = seconds
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    final queryParameters = Map<String, dynamic>.from(uri.queryParametersAll)
      ..['start'] = start;
    return uri.replace(queryParameters: queryParameters);
  }
}

Uri sanitizeMediaUri(Uri uri) {
  final queryParameters = <String, dynamic>{};
  for (final entry in uri.queryParametersAll.entries) {
    if (entry.key.toLowerCase() != 'apikey') {
      queryParameters[entry.key] = entry.value;
    }
  }

  if (queryParameters.isNotEmpty) {
    return uri.replace(queryParameters: queryParameters);
  }
  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
    fragment: uri.hasFragment ? uri.fragment : null,
  );
}

/// Strips API keys from a media URL before it is used in requests or cache keys.
String sanitizedMediaUrlString(String url, {String? baseUrl}) {
  final parsed = Uri.tryParse(url.trim());
  if (parsed == null) return '';
  final base = baseUrl == null ? null : Uri.tryParse(baseUrl);
  final resolved = parsed.hasScheme || base == null ? parsed : base.resolveUri(parsed);
  if (!resolved.hasScheme) return '';
  return sanitizeMediaUri(resolved).toString();
}

/// Whether [url] targets the same origin as the configured server [baseUrl].
bool mediaUrlBelongsToServer(String url, String baseUrl) {
  final server = Uri.tryParse(baseUrl.trim());
  final parsed = Uri.tryParse(url.trim());
  if (server == null || parsed == null || server.host.isEmpty) return false;
  final resolved = parsed.hasScheme ? parsed : server.resolveUri(parsed);
  if (!resolved.hasScheme || resolved.host.isEmpty) return false;
  int effectivePort(Uri uri) =>
      uri.hasPort ? uri.port : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);
  return resolved.scheme.toLowerCase() == server.scheme.toLowerCase() &&
      resolved.host.toLowerCase() == server.host.toLowerCase() &&
      effectivePort(resolved) == effectivePort(server);
}
