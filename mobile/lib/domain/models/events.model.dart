import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';

class TimelineReloadEvent extends Event {
  const TimelineReloadEvent();
}

class ScrollToTopEvent extends Event {
  const ScrollToTopEvent();
}

class ScrollToDateEvent extends Event {
  final DateTime date;

  const ScrollToDateEvent(this.date);
}

class ViewerShowDetailsEvent extends Event {
  const ViewerShowDetailsEvent();
}

class ViewerClosedEvent extends Event {
  final BaseAsset asset;

  const ViewerClosedEvent(this.asset);
}

class MultiSelectToggleEvent extends Event {
  final bool isEnabled;
  const MultiSelectToggleEvent(this.isEnabled);
}

class MapMarkerReloadEvent extends Event {
  const MapMarkerReloadEvent();
}
