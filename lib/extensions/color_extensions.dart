// lib/extensions/color_extensions.dart
import 'package:material_ui/material_ui.dart';

extension ColorExtension on Color {
  Color withOpacityValue(double opacity) {
    return withAlpha((opacity * 255).round());
  }
}