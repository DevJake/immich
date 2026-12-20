import 'package:immich_mobile/utils/semver.dart';

String? getVersionCompatibilityMessage({required SemVer serverVersion, required SemVer appVersion}) {
  if (appVersion.major < serverVersion.major) {
    return 'Your mobile app version is not compatible with the server! Please update your mobile app to the latest version.';
  }

  if (appVersion.major > serverVersion.major + 1) {
    return 'Your server version is not compatible with the mobile app! Please update your server to the latest version.';
  }

  return null;
}
