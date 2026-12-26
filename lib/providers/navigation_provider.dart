import 'package:flutter_riverpod/flutter_riverpod.dart';

class NavTab {
  static const int browse = 0;
  static const int best = 1;
  static const int downloads = 2;
  static const int library = 3;
  static const int settings = 4;
}

final navigationTabProvider = StateProvider<int>((ref) => NavTab.browse);
