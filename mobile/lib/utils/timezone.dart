import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/exif.model.dart';
import 'package:timezone/timezone.dart';

(DateTime, Duration) applyTimezoneOffset({required DateTime dateTime, required String? timeZone}) {
  DateTime dt = dateTime.toUtc();

  if (timeZone == null) {
    return (dt, dt.timeZoneOffset);
  }

  try {
    final location = getLocation(timeZone);
    dt = TZDateTime.from(dt, location);
    return (dt, dt.timeZoneOffset);
  } on LocationNotFoundException {
    final RegExp re = RegExp(r'^utc(?:([+-]\d{1,2})(?::(\d{2}))?)?$', caseSensitive: false);
    final m = re.firstMatch(timeZone);
    if (m != null) {
      final hours = int.parse(m.group(1) ?? '0');
      final minutes = int.parse(m.group(2) ?? '0');
      final duration = Duration(hours: hours, minutes: hours.isNegative ? -minutes : minutes);
      dt = dt.add(duration);
      return (dt, duration);
    }
  }

  return (dt, dt.timeZoneOffset);
}

(DateTime, Duration) resolveAssetDateTime(BaseAsset asset, ExifInfo? exifInfo) {
  if (exifInfo?.dateTimeOriginal == null) {
    final dateTime = asset.createdAt.toLocal();
    return (dateTime, dateTime.timeZoneOffset);
  }

  return applyTimezoneOffset(dateTime: exifInfo!.dateTimeOriginal!, timeZone: exifInfo.timeZone);
}
