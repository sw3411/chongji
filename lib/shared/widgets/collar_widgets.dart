import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/collar.dart';
import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../domain/models/pet.dart';
import 'common.dart';

/// 名牌：宠物圆头像；没有照片时是它的项圈色加名字首字。
class PetTag extends ConsumerWidget {
  const PetTag(this.pet, {super.key, this.size = 44, this.border});

  final Pet pet;
  final double size;

  /// 头像外圈（压在色带上时用页面底色勾边）。
  final BorderSide? border;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collar = ref.watch(petCollarProvider(pet.id));
    final path = pet.avatarPath;
    final name = pet.name.trim();
    final initial = Container(
      width: size,
      height: size,
      color: collar.fill,
      alignment: Alignment.center,
      child: Text(
        name.isEmpty ? '?' : name.characters.first,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: size * 0.44,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: AppTheme.onFill,
        ),
      ),
    );
    final cacheWidth = (size * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(64, 640);
    final face = ClipOval(
      child: path != null && ImageStore.exists(path)
          ? Image(
              image: ResizeImage(FileImage(File(path)), width: cacheWidth),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => initial,
            )
          : initial,
    );
    final side = border;
    if (side == null) return face;
    return Container(
      padding: EdgeInsets.all(side.width),
      decoration: BoxDecoration(color: side.color, shape: BoxShape.circle),
      child: face,
    );
  }
}

/// 色带上的换宠物胶囊：两只时一按就换，三只以上弹出列表。
class PetSwitchPill extends ConsumerWidget {
  const PetSwitchPill({super.key, required this.pet});

  final Pet pet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final others = pets.where((x) => x.id != pet.id).toList();
    if (others.isEmpty) return const SizedBox.shrink();
    void select(String id) =>
        ref.read(currentPetIdProvider.notifier).select(id);
    final single = others.length == 1 ? others.first : null;
    void tap() {
      HapticFeedback.selectionClick();
      if (single != null) {
        select(single.id);
      } else {
        showPetPickerSheet(
          context,
          currentId: pet.id,
          pets: pets,
          onSelect: select,
        );
      }
    }

    return Semantics(
      button: true,
      label: single == null ? '换宠物' : '换到 ${single.name}',
      onTap: tap,
      excludeSemantics: true,
      child: Material(
        color: Colors.white.withValues(alpha: 0.5),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PetTag(
                  single ?? pet,
                  size: 28,
                  border: const BorderSide(color: Colors.white, width: 2),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 96),
                  child: Text(
                    single?.name ?? '换宠物',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.onFill,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 白色圆角卡片：相关的几行放在一起，不画线。
class SoftCard extends StatelessWidget {
  const SoftCard({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: context.palette.surface,
    borderRadius: BorderRadius.circular(AppTheme.cardRadius),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// 圆形图标底：项圈色淡底加实心图标。
class SoftIcon extends StatelessWidget {
  const SoftIcon(this.icon, {super.key, this.size = 40, this.bg, this.fg});

  final IconData icon;
  final double size;
  final Color? bg;
  final Color? fg;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg ?? p.accentSoft,
      ),
      child: Icon(icon, size: size * 0.54, color: fg ?? p.accentIcon),
    );
  }
}

/// 项圈色页头：底边是一道圆弧，角落印着几只浅浅的爪印。
class PawBand extends StatelessWidget {
  const PawBand({super.key, required this.child, this.curve = 28});

  final Widget child;

  /// 圆弧的高度；0 表示直边。
  final double curve;

  @override
  Widget build(BuildContext context) => ClipPath(
    clipper: _BandClipper(curve),
    child: CustomPaint(
      painter: _PawPainter(context.palette.buttonBg),
      child: child,
    ),
  );
}

class _BandClipper extends CustomClipper<Path> {
  const _BandClipper(this.curve);

  final double curve;

  @override
  Path getClip(Size size) => Path()
    ..lineTo(0, size.height - curve)
    ..quadraticBezierTo(
      size.width / 2,
      size.height + curve,
      size.width,
      size.height - curve,
    )
    ..lineTo(size.width, 0)
    ..close();

  @override
  bool shouldReclip(_BandClipper old) => old.curve != curve;
}

class _PawPainter extends CustomPainter {
  const _PawPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
    final paint = Paint()..color = Colors.white.withValues(alpha: 0.14);
    // 一串斜着走上去的脚印，位置按宽度算，高度只看顶部。
    for (final (fx, y, s, a) in const [
      (0.44, 118.0, 15.0, 0.5),
      (0.55, 84.0, 15.0, 0.9),
      (0.66, 112.0, 15.0, 0.6),
      (0.78, 78.0, 15.0, 1.0),
      (0.90, 104.0, 15.0, 0.7),
    ]) {
      canvas
        ..save()
        ..translate(size.width * fx, y)
        ..rotate(a);
      _paw(canvas, s, paint);
      canvas.restore();
    }
  }

  static void _paw(Canvas canvas, double s, Paint paint) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, s * 0.35), width: s * 1.2, height: s),
      paint,
    );
    for (final (dx, dy) in const [
      (-0.78, -0.15),
      (-0.3, -0.62),
      (0.3, -0.62),
      (0.78, -0.15),
    ]) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(dx * s, dy * s),
          width: s * 0.42,
          height: s * 0.56,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PawPainter old) => old.color != color;
}

/// 一行入口：左侧事项、右侧一句现状，整行可点；放在 [SoftCard] 里用。
class LineRow extends StatelessWidget {
  const LineRow(
    this.label, {
    super.key,
    required this.onTap,
    this.detail,
    this.icon,
  });

  final String label;
  final String? detail;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            if (icon != null) ...[SoftIcon(icon!), const SizedBox(width: 12)],
            Text(label, style: AppTheme.cardTitle(p.textPrimary)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                detail ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppTheme.subhead(p.textSecondary),
              ),
            ),
            const SizedBox(width: 6),
            Icon(PhosphorIconsBold.caretRight, size: 14, color: p.textTertiary),
          ],
        ),
      ),
    );
  }
}
