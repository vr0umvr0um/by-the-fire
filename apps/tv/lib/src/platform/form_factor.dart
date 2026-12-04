import 'dart:io';

import 'package:flutter/services.dart';

/// How the app is used: it changes the layout and the navigation.
enum FormFactor {
  /// Android TV: remote control, D-pad focus, large text.
  tv,

  /// Phone or tablet: touch.
  mobile,

  /// Windows: mouse and keyboard.
  desktop;

  bool get isTv => this == tv;
  bool get isMobile => this == mobile;
}

Future<FormFactor> detectFormFactor() async {
  if (Platform.isAndroid) {
    try {
      final tv = await const MethodChannel('app.bythefire.tv/device')
          .invokeMethod<bool>('isTelevision');
      return tv == true ? FormFactor.tv : FormFactor.mobile;
    } on Object {
      return FormFactor.mobile;
    }
  }
  if (Platform.isIOS) return FormFactor.mobile;
  return FormFactor.desktop;
}
