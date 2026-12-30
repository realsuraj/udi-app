import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/presentation/tracker_screen.dart';

GoRoute tnvTrackerRoute(VoidCallback? onCheckForUpdates) => GoRoute(
  path: '/trackers',
  builder:
      (context, state) => TrackerScreen(onCheckForUpdates: onCheckForUpdates),
);
