import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/utils/image_dir.dart';
import '../core/utils/photo_exif.dart';

/// 图片存取：统一压缩并复制到 App 私有目录。
class ImageStore {
  ImageStore._();

  static const _uuid = Uuid();

  /// 图片目录（备份恢复落盘用）。
  static Future<Directory> imageDir() => resolveAppImageDir();

  static Future<Directory> _imageDir() => imageDir();

  /// 从相册选图（可多选），返回保存后的本地路径列表。
  static Future<List<String>> pickFromGallery({int maxCount = 9}) async {
    final picker = ImagePicker();
    final files = await picker.pickMultiImage(
      imageQuality: 82,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    final result = <String>[];
    for (final f in files.take(maxCount)) {
      final saved = await _save(f);
      if (saved != null) result.add(saved);
    }
    return result;
  }

  /// 从相册选原图（保留 EXIF）：先读出拍摄时间/GPS 供表单自动填充，
  /// 再把存档副本重编码压缩（EXIF 信息已提走，存档不再需要）。
  static Future<List<(String, PhotoExif)>> pickFromGalleryWithExif(
      {int maxCount = 9}) async {
    final picker = ImagePicker();
    // 不传 imageQuality/maxWidth：一旦走插件重编码，EXIF（含 GPS）会被剥掉。
    final files = await picker.pickMultiImage();
    final result = <(String, PhotoExif)>[];
    for (final f in files.take(maxCount)) {
      final exif = await PhotoExifReader.read(f.path);
      final saved = await _saveCompressed(f);
      if (saved != null) result.add((saved, exif));
    }
    return result;
  }

  /// 拍照。
  static Future<String?> pickFromCamera() async {
    final picker = ImagePicker();
    final file = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 82,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (file == null) return null;
    return _save(file);
  }

  static Future<String?> _save(XFile file) async {
    try {
      final dir = await _imageDir();
      final ext =
          p.extension(file.path).isEmpty ? '.jpg' : p.extension(file.path);
      final name = '${_uuid.v4()}$ext';
      final target = p.join(dir.path, name);
      await File(file.path).copy(target);
      return target;
    } catch (_) {
      return null;
    }
  }

  /// 本地重编码压缩存档（最长边 [maxDim]、质量 [quality]）：
  /// 与相册通道的 imageQuality 同规格，供"必须拿原图"的流程用。
  /// 解码失败时回退原样保存，保证不丢图。
  static Future<String?> _saveCompressed(XFile file,
      {int maxDim = 1600, int quality = 82}) async {
    try {
      final path = file.path;
      // 放到后台 isolate：纯 Dart 解码一张原图要一两秒，会卡死界面。
      final bytes = await Isolate.run(() => _reencode(path, maxDim, quality));
      if (bytes == null) return await _save(file);
      final dir = await _imageDir();
      final target = p.join(dir.path, '${_uuid.v4()}.jpg');
      await File(target).writeAsBytes(bytes, flush: true);
      return target;
    } catch (_) {
      return _save(file);
    }
  }

  /// 解码 → 摆正方向 → 缩放 → 去掉 EXIF（含 GPS）→ 编码；无法解码返回 null。
  static Uint8List? _reencode(String path, int maxDim, int quality) {
    final decoded = img.decodeImage(File(path).readAsBytesSync());
    if (decoded == null) return null;
    var out = img.bakeOrientation(decoded);
    if (out.width > maxDim || out.height > maxDim) {
      out = img.copyResize(
        out,
        width: out.width >= out.height ? maxDim : null,
        height: out.height > out.width ? maxDim : null,
      );
    }
    out.exif = img.ExifData();
    return img.encodeJpg(out, quality: quality);
  }

  static bool exists(String? path) {
    if (path == null || path.isEmpty) return false;
    return File(path).existsSync();
  }

  static Future<void> delete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static Future<int> storageUsage() async {
    try {
      final dir = await _imageDir();
      int total = 0;
      await for (final e in dir.list()) {
        if (e is File) total += await e.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// 本机是否留有原生安卓版（2.0.x）的数据库。它和本 App 共用图片目录，
  /// 但记录不在我们的库里：这时清理会把只在那边用到的照片永久删掉。
  static Future<bool> hasNativeAppData() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      return File(p.join(docs.parent.path, 'databases', 'chongji.db'))
          .existsSync();
    } catch (_) {
      return false;
    }
  }

  /// 清理无引用图片，返回清理数量。
  static Future<int> cleanUnreferenced(Set<String> referenced) async {
    // 按文件名比对：同一目录可能有两种写法（/data/data 与 /data/user/0），
    // 比完整路径会把还在用的照片误删。
    final names = referenced.map(p.basename).toSet();
    int count = 0;
    try {
      final dir = await _imageDir();
      await for (final e in dir.list()) {
        if (e is File && !names.contains(p.basename(e.path))) {
          await e.delete();
          count++;
        }
      }
    } catch (_) {}
    return count;
  }
}

/// 宠物头像/照片展示：文件缺失回退到图标占位。
class PetAvatar extends StatelessWidget {
  const PetAvatar({
    super.key,
    this.path,
    this.speciesIcon = PhosphorIconsDuotone.pawPrint,
    this.size = 56,
    this.padding = 0,
  });

  final String? path;

  /// 宠物缺失头像时按物种显示猫/狗图标。
  final IconData speciesIcon;
  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (ImageStore.exists(path)) {
      final cacheWidth =
          (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 640);
      return ClipOval(
        child: Image.file(
          File(path!),
          width: size,
          height: size,
          cacheWidth: cacheWidth,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _fallback(cs),
        ),
      );
    }
    return _fallback(cs);
  }

  Widget _fallback(ColorScheme cs) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
          shape: BoxShape.circle,
        ),
        child: Icon(speciesIcon,
            size: size * 0.45, color: cs.outline),
      );
}

/// 方角照片（时间线九宫格用）。
class LocalImage extends StatelessWidget {
  const LocalImage(
    this.path, {
    super.key,
    this.size,
    this.borderRadius = 8,
    this.fit = BoxFit.cover,
  });

  final String? path;
  final double? size;
  final double borderRadius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(borderRadius);
    if (ImageStore.exists(path)) {
      final cacheWidth = size == null
          ? null
          : (size! * MediaQuery.devicePixelRatioOf(context))
              .round()
              .clamp(64, 1440);
      return ClipRRect(
        borderRadius: radius,
        child: Image.file(
          File(path!),
          width: size,
          height: size,
          cacheWidth: cacheWidth,
          fit: fit,
          errorBuilder: (_, __, ___) => _fallback(cs),
        ),
      );
    }
    return _fallback(cs);
  }

  Widget _fallback(ColorScheme cs) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        child: Icon(PhosphorIconsDuotone.image,
            size: size == null ? 24 : size! * 0.3, color: cs.outline),
      );
}
