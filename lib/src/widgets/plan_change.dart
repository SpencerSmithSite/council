import 'package:flutter/material.dart';

/// Makes [change] to the reading plans for a page, and returns whether it was
/// kept. If it wasn't, the reader is told, and the page is to show the plans as
/// they are stored, as it does after any change.
Future<bool> keepPlanChange(
    ScaffoldMessengerState? messenger, Future<void> Function() change) async {
  try {
    await change();
    return true;
  } catch (e) {
    debugPrint('A reading plan was not changed: $e');
    if (messenger != null && messenger.mounted) {
      messenger.showSnackBar(const SnackBar(
          content: Text('That couldn’t be saved to your plan. Try again.')));
    }
    return false;
  }
}
