import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/models/server_info/server_features.model.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';

class FeatureCheck extends ConsumerWidget {
  final bool Function(ServerFeatures) feature;

  final Widget child;

  final Widget? fallback;

  const FeatureCheck({super.key, required this.feature, required this.child, this.fallback});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverFeatures = ref.watch(serverInfoProvider.select((s) => s.serverFeatures));
    final isFeatureEnabled = feature(serverFeatures);
    if (isFeatureEnabled) {
      return child;
    }

    return fallback ?? const SizedBox.shrink();
  }
}
