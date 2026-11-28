import 'package:flutter/widgets.dart';

/// Calls [onResume] each time the app comes back to the front.
class OnAppResume extends StatefulWidget {
  final VoidCallback onResume;
  final Widget child;

  const OnAppResume({super.key, required this.onResume, required this.child});

  @override
  State<OnAppResume> createState() => _OnAppResumeState();
}

class _OnAppResumeState extends State<OnAppResume> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: () => widget.onResume());
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
