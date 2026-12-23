import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../core/downloads.dart';

/// Tells the queue about lost connections and mobile data.
Future<void> watchNetwork(Downloads downloads) async {
  final c = Connectivity();
  // Some computers can't say whether they are online. "No connection" only
  // counts there once a connection has been seen.
  var trusted = Platform.isAndroid || Platform.isIOS;
  void take(List<ConnectivityResult> r) {
    final none = r.isEmpty || r.every((x) => x == ConnectivityResult.none);
    if (none && !trusted) return;
    trusted = true;
    downloads.setNetwork(online: !none, metered: isMetered(r));
  }

  try {
    c.onConnectivityChanged.listen(take, onError: (_) {});
    take(await c.checkConnectivity());
  } catch (_) {
    // Lost connections still show up as failed tries, which are repeated.
  }
}

bool isMetered(List<ConnectivityResult> r) =>
    r.contains(ConnectivityResult.mobile) &&
    !r.contains(ConnectivityResult.wifi) &&
    !r.contains(ConnectivityResult.ethernet);
