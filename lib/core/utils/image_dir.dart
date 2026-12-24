import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 应用私有图片存储目录（纯 I/O 工具，供核心同步层与数据备份层无 UI 依赖调用）。
Future<Directory> resolveAppImageDir() async {
  final appDir = await getApplicationDocumentsDirectory();
  final dir = Directory(p.join(appDir.path, 'images'));
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}
