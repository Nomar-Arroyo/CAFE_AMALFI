import 'package:flutter/foundation.dart';

class UiPreviewConfig {
  const UiPreviewConfig._();

  static const requested = bool.fromEnvironment('UI_PREVIEW');

  static bool get isEnabled => requested && !kReleaseMode;
  static bool get isRejectedInRelease => requested && kReleaseMode;
}
