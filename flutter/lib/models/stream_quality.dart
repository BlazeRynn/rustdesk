import 'package:flutter_hbb/consts.dart';

const customQualityKey = 'custom_image_quality';
const targetFpsKey = 'custom-fps';

class StreamQuality {
  final String mode;
  final String label;
  final int? percent;

  const StreamQuality._(this.mode, this.label, [this.percent]);

  static const smooth = StreamQuality._(kRemoteImageQualityLow, 'Smooth');
  static const balanced =
      StreamQuality._(kRemoteImageQualityBalanced, 'Balanced quality');
  static const hd = StreamQuality._(kRemoteImageQualityBest, 'High definition');
  static const ultra =
      StreamQuality._(kRemoteImageQualityCustom, 'Ultra clear', 200);
  static const maximum =
      StreamQuality._(kRemoteImageQualityCustom, 'Maximum quality', 500);

  static const presets = [smooth, balanced, hd, ultra, maximum];

  static StreamQuality fromSaved(String mode, int? percent) {
    if (mode == kRemoteImageQualityCustom) {
      final value = percent ?? kDefaultQuality.toInt();
      return presets.firstWhere((q) => q.percent == value,
          orElse: () => StreamQuality._(mode, 'Custom', value));
    }
    return presets.firstWhere((q) => q.mode == mode, orElse: () => balanced);
  }

  String displayName(String Function(String) localize) =>
      presets.contains(this) ? localize(label) : '${localize(label)} $percent%';

  Iterable<StreamQuality> choices({bool extended = true}) sync* {
    for (final preset in presets) {
      if (extended || preset.percent == null) yield preset;
    }
    if (!presets.contains(this) || (!extended && percent != null)) yield this;
  }
}

class StreamFrameRate {
  static const presets = [15, 30, 45, 60, 90, 120];

  static int fromSaved(String? saved) {
    final fps = double.tryParse(saved ?? '');
    if (fps == null || fps < kMinFps || fps > kMaxFps || !fps.isFinite) {
      return kDefaultFps.toInt();
    }
    return fps.toInt();
  }

  static List<int> choices(int current) =>
      presets.contains(current) ? presets : ([...presets, current]..sort());
}
