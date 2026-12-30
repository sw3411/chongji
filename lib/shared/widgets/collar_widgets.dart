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
          fontWeight: FontWeight.w800,
          color: AppTheme.onFill,
        ),
      ),
    );
    final cacheWidth =
        (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 640);
    final face = ClipOval(
      child: path != null && ImageStore.exists(path)
          ? Image(
              image: ResizeImage(
                FileImage(File(path)),
                width: cacheWidth,
              ),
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
    return Semantics(
      button: true,
      label: single == null ? '换宠物' : '换到 ${single.name}',
      excludeSemantics: true,
      child: Material(
        color: Colors.white.withValues(alpha: 0.5),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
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
          },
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

/// 细线行：左侧事项、右侧一句现状，整行可点。
class LineRow extends StatelessWidget {
  const LineRow(
    this.label, {
    super.key,
    required this.onTap,
    this.detail,
    this.icon,
    this.showTopLine = true,
  });

  final String label;
  final String? detail;
  final IconData? icon;
  final VoidCallback onTap;
  final bool showTopLine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: showTopLine
            ? BoxDecoration(border: Border(top: BorderSide(color: p.divider)))
            : null,
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 24, color: p.accentText),
              const SizedBox(width: 14),
            ],
            Text(
              label,
              style: AppTheme.cardTitle(p.textPrimary).copyWith(fontSize: 17),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                detail ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: AppTheme.subhead(p.textSecondary).copyWith(fontSize: 14),
              ),
            ),
            const SizedBox(width: 8),
            Icon(PhosphorIconsBold.caretRight, size: 15, color: p.textSecondary),
          ],
        ),
      ),
    );
  }
}
