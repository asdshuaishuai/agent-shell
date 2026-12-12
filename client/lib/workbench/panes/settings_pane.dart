import 'package:flutter/material.dart';

import '../task_controller.dart';
import '../views/task_settings_view.dart';

/// How the task in front is connected, which model it runs on and where that
/// model is served, and what else its agent lets the user choose.
class SettingsPane extends StatelessWidget {
  const SettingsPane({super.key, required this.controller});

  final TaskController controller;

  @override
  Widget build(BuildContext context) =>
      TaskSettingsView(controller: controller);
}
