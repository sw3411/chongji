import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/image_store.dart';
import '../../app/theme.dart';
import '../../core/constants/bcs.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/health_record.dart';
import '../../shared/widgets/photo_viewer.dart';
import 'due_section.dart';
import 'weight_curve.dart';

/// 记录的标题：体重与体型直接说结果。
String recordTitle(HealthRecord r) {
  final v = r.value;
  return switch (r.type) {
    HealthRecordType.weight when v != null => '体重 ${weightText(v)} 公斤',
    HealthRecordType.bcs when v != null =>
      '体型 ${v.toInt()}/9，${bcsBand(v.toInt())}',
    _ => r.type.label,
  };
}

/// 一条记录的完整内容：先看，要改再进表单。
Future<void> showRecordDetail(BuildContext context, HealthRecord r) {
  final router = GoRouter.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) {
      final p = sheetCtx.palette;
      final cycle = r.cycleDays;
      final next = cycle == null ? null : r.date.add(Duration(days: cycle));
      final nameLabel = switch (r.type) {
        HealthRecordType.vaccine => '疫苗',
        HealthRecordType.dewormIn ||
        HealthRecordType.dewormOut ||
        HealthRecordType.medication =>
          '药名',
        HealthRecordType.vetVisit || HealthRecordType.surgery => '医院',
        HealthRecordType.symptom => '程度',
        _ => '内容',
      };
      final fields = <(String, String)>[
        if (r.textValue?.trim().isNotEmpty ?? false)
          (nameLabel, r.textValue!.trim()),
        if (r.diagnosis?.trim().isNotEmpty ?? false)
          (
            r.type == HealthRecordType.symptom ? '症状' : '诊断',
            r.diagnosis!.trim()
          ),
        if (cycle != null) ('周期', cycleText(cycle)),
        if (next != null) ('下次', '${next.year}年${next.month}月${next.day}日'),
        if (r.notes?.trim().isNotEmpty ?? false) ('备注', r.notes!.trim()),
      ];
      final photos = r.imagePaths.where(ImageStore.exists).toList();
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recordTitle(r),
                        style: AppTheme.largeTitle(p.textPrimary),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${r.date.year}年${r.date.month}月${r.date.day}日',
                        style: AppTheme.body(p.textSecondary),
                      ),
                      const SizedBox(height: 14),
                      for (final (label, text) in fields)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(minWidth: 64),
                                child: Text(
                                  label,
                                  style: AppTheme.body(p.textSecondary),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  text,
                                  style: AppTheme.body(p.textPrimary),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (photos.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (i, path) in photos.indexed)
                                Semantics(
                                  button: true,
                                  label: '看第 ${i + 1} 张照片',
                                  child: GestureDetector(
                                    onTap: () => Navigator.of(
                                      sheetCtx,
                                      rootNavigator: true,
                                    ).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => PhotoViewer(
                                          paths: photos,
                                          initialIndex: i,
                                        ),
                                      ),
                                    ),
                                    child: SizedBox(
                                      width: 96,
                                      height: 96,
                                      child: LocalImage(path, borderRadius: 6),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: FilledButton(
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    router.push('/health/record/${r.id}/edit');
                  },
                  child: const Text('修改'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
