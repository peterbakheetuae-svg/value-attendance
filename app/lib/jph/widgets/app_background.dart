import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_controller.dart';
import 'web_frame.dart';
import 'glass_ui.dart';

class AppBackground extends StatelessWidget {
  final Widget child;
  final bool showOverlay;
  final bool safeArea;

  const AppBackground({
    super.key,
    required this.child,
    this.showOverlay = true,
    this.safeArea = true,
  });

  @override
  Widget build(BuildContext context) {
    return Consumer<AppController>(
      builder: (context, appController, _) {
        final isDark = appController.isDark;

        // the «Ardena» backdrop: a soft out-of-focus room under a dark / light veil (one look for every page)
        return RepaintBoundary(
          child: Stack(
            children: [
              Positioned.fill(child: AppBackdrop(isDark: isDark)),
              // the website: the background fills the screen, the content keeps its width in the middle
              Positioned.fill(
                child: WebFrame(child: safeArea ? SafeArea(child: child) : child),
              ),
            ],
          ),
        );
      },
    );
  }

}
