import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

final cancellationProvider = Provider<Completer<void>>(
  (ref) => throw UnimplementedError(
    "cancellationProvider must be overridden in the isolate's ProviderContainer and not to be used in the root isolate",
  ),
  name: 'cancellationProvider',
);
