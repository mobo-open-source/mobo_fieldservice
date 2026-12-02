import 'package:flutter/material.dart';

import 'timesheet/pages/timesheet_list_screen.dart';

/// Root home screen of the app; currently just hosts the timesheet list screen.
class Homescreen extends StatelessWidget {
  const Homescreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const TimesheetListScreen();
  }
}
