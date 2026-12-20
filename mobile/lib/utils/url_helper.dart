import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:punycode/punycode.dart';

String normalizeServerUrl(String url) {
  final trimmedUrl = url.trim();

  final urlWithSchema = trimmedUrl.contains('://') ? trimmedUrl : "https://$trimmedUrl";

  return urlWithSchema.replaceFirst(RegExp(r"/+$"), "");
}

bool _validateServerUrl(String url) {
  final parsedUrl = Uri.tryParse(url);
  return parsedUrl != null && parsedUrl.scheme.startsWith(RegExp(r'^https?$')) && parsedUrl.host.isNotEmpty;
}

bool normalizeAndValidateServerUrl(String? url) {
  if (url == null || url.isEmpty) {
    return true;
  }

  final normalizedUrl = normalizeServerUrl(url);
  return _validateServerUrl(normalizedUrl);
}

String? getServerUrl() {
  final serverUrl = punycodeDecodeUrl(Store.tryGet(StoreKey.serverEndpoint));
  final serverUri = serverUrl != null ? Uri.tryParse(serverUrl) : null;
  if (serverUri == null) {
    return null;
  }

  return Uri.decodeFull(
    serverUri.hasPort
        ? "${serverUri.scheme}://${serverUri.host}:${serverUri.port}"
        : "${serverUri.scheme}://${serverUri.host}",
  );
}

String? buildSharedLinkUrl({required String? baseUrl, required String key, String? slug}) {
  if (baseUrl == null || baseUrl.isEmpty) {
    return null;
  }

  final normalizedBaseUrl = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
  final path = (slug != null && slug.isNotEmpty) ? 's/$slug' : 'share/$key';

  return '$normalizedBaseUrl$path';
}

String punycodeEncodeUrl(String serverUrl) {
  final serverUri = Uri.tryParse(serverUrl);
  if (serverUri == null || serverUri.host.isEmpty) {
    return '';
  }

  final encodedHost = Uri.decodeComponent(serverUri.host)
      .split('.')
      .map((segment) {
        if (segment.runes.every((c) => c < 0x80)) {
          return segment;
        }
        return 'xn--${punycodeEncode(segment)}';
      })
      .join('.');

  return serverUri.replace(host: encodedHost).toString();
}

String? punycodeDecodeUrl(String? serverUrl) {
  final serverUri = serverUrl != null ? Uri.tryParse(serverUrl) : null;
  if (serverUri == null || serverUri.host.isEmpty) {
    return null;
  }

  final decodedHost = serverUri.host
      .split('.')
      .map((segment) {
        if (segment.toLowerCase().startsWith('xn--')) {
          return punycodeDecode(segment.substring(4));
        }
        return segment;
      })
      .join('.');

  return Uri.decodeFull(serverUri.replace(host: decodedHost).toString());
}
