import 'package:auto_route/auto_route.dart';
import 'package:immich_mobile/utils/debug_print.dart';

class DuplicateGuard extends AutoRouteGuard {
  const DuplicateGuard();
  @override
  Future<void> onNavigation(NavigationResolver resolver, StackRouter router) async {
    if (resolver.route.name == router.current.name) {
      dPrint(() => 'DuplicateGuard: Preventing duplicate route navigation for ${resolver.route.name}');
      resolver.next(false);
    } else {
      resolver.next(true);
    }
  }
}
