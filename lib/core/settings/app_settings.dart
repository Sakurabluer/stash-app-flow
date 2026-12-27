import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用级设置（当前仅字体大小），不按服务器隔离，清理缓存不会删除。
const appFontScaleKey = 'app_font_scale_v1';

final appFontScaleOptions = <double, String>{1.0: '标准', 1.15: '大', 1.3: '特大'};

double normalizeAppFontScale(Object? raw) {
  if (raw is num) {
    final value = raw.toDouble();
    if (value.isFinite) {
      for (final option in appFontScaleOptions.keys) {
        if ((value - option).abs() < 0.001) return option;
      }
    }
  }
  return 1.0;
}

final appFontScaleProvider = NotifierProvider<AppFontScaleController, double>(
  AppFontScaleController.new,
);

class AppFontScaleController extends Notifier<double> {
  bool _userModified = false;
  bool _disposed = false;

  @override
  double build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    Future.microtask(_load);
    return 1.0;
  }

  Future<void> _load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = normalizeAppFontScale(preferences.get(appFontScaleKey));
      // 用户在读取完成前已主动修改时以用户选择为准。
      if (!_disposed && !_userModified && stored != state) state = stored;
    } catch (_) {
      // 测试或存储不可用时保持默认标准字号。
    }
  }

  Future<void> setScale(double value) async {
    final normalized = normalizeAppFontScale(value);
    if (normalized == state) return;
    _userModified = true;
    state = normalized;
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setDouble(appFontScaleKey, normalized);
    } catch (_) {
      // 偏好保存失败时保持本次会话生效，下次启动回退默认值。
    }
  }
}
