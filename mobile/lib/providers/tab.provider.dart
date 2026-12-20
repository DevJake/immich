import 'package:hooks_riverpod/hooks_riverpod.dart';

enum TabEnum { home, search, albums, library }

final tabProvider = StateProvider<TabEnum>((ref) => TabEnum.home);
