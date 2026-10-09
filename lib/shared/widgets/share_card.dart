import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// 卡片导出与分享：把 [RepaintBoundary] 渲染成 PNG（2x），
/// 存临时文件后调系统分享面板。
class ShareCard {
  ShareCard._();

  static Future<void> shareBoundary(GlobalKey boundaryKey,
      {String fileName = 'chongji_card.png'}) async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return;
    final file = await _write(fileName, data.buffer.asUint8List());
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'image/png')],
      subject: '宠迹',
    );
  }

  static Future<File> _write(String name, Uint8List bytes) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes);
    return file;
  }
}
