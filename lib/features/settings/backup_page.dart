import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/utils/formatters.dart';
import '../../shared/widgets/common.dart';

/// 备份与恢复：单文件 JSON（含图片），恢复前自动回滚备份。
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  bool _working = false;
  String? _message;
  bool _isError = false;

  Future<void> _export() async {
    setState(() {
      _working = true;
      _message = null;
      _isError = false;
    });
    try {
      await ref.read(backupServiceProvider).export();
      setState(() => _message = '备份已导出（通过系统分享保存）');
    } catch (e) {
      setState(() {
        _message = '导出失败：$e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _restore({required bool overwrite}) async {
    setState(() {
      _working = true;
      _message = null;
      _isError = false;
    });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (picked == null) {
        setState(() => _message = '未选择文件');
        return;
      }
      final file = picked.files.single;
      final bytes = file.bytes;
      if (file.path == null && bytes == null) {
        setState(() => _message = '未选择文件');
        return;
      }
      final content = bytes != null
          ? utf8.decode(bytes)
          : await File(file.path!).readAsString();
      final data = jsonDecode(content) as Map<String, dynamic>;
      final error = ref.read(backupServiceProvider).validate(data);
      if (error != null) {
        setState(() {
          _message = error;
          _isError = true;
        });
        return;
      }

      if (!mounted) return;
      final confirmed = await showConfirmDialog(
        context,
        title: overwrite ? '覆盖恢复？' : '合并恢复？',
        content: overwrite
            ? '当前全部数据将被备份文件替换（恢复前会自动生成回滚备份）。'
            : '备份中的记录将按 ID 合并进当前数据，重复的保留较新的。',
        confirmLabel: '开始恢复',
        destructive: overwrite,
      );
      if (confirmed != true) return;

      final rollback = await ref
          .read(backupServiceProvider)
          .restore(data, overwrite: overwrite);
      setState(
        () => _message = rollback == null
            ? '恢复完成'
            : '恢复完成。若需回滚，可从临时文件恢复：$rollback',
      );
    } catch (e) {
      setState(() {
        _message = '恢复失败：$e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _cleanImages() async {
    setState(() {
      _working = true;
      _message = null;
      _isError = false;
    });
    try {
      if (await ImageStore.hasNativeAppData()) {
        setState(() {
          _message = '本机还留有 2.0 版的记录，清理会误删它用到的照片，暂不清理';
          _isError = true;
        });
        return;
      }
      final referenced =
          await ref.read(backupServiceProvider).referencedImages();
      final removed = await ImageStore.cleanUnreferenced(referenced);
      setState(
        () => _message = removed == 0 ? '没有可清理的图片' : '已清理 $removed 张无引用图片',
      );
    } catch (e) {
      setState(() {
        _message = '清理失败：$e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final lastBackup = ref.watch(lastBackupAtProvider).valueOrNull;

    return PageScaffold(
      title: '备份与恢复',
      showBack: true,
      body: _working
          ? loadingView
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (_message != null) ...[
                  StatusBanner(
                    message: _message!,
                    tone: _isError
                        ? StatusBannerTone.danger
                        : StatusBannerTone.success,
                  ),
                  const SizedBox(height: 12),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('导出备份', style: AppTheme.cardTitle(p.textPrimary)),
                        const SizedBox(height: 6),
                        Text(
                          lastBackup == null
                              ? '还没备份过。备份包含宠物、健康记录、时刻、账本、饮食、'
                                  '用药计划与打卡、AI 会话、设置与全部照片，建议每月一次。'
                              : '上次备份：${Fmt.dateTime(lastBackup)}',
                          style: AppTheme.footnote(p.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _export,
                          icon: const Icon(
                            PhosphorIconsDuotone.shareFat,
                            size: 20,
                          ),
                          label: const Text('导出备份文件'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('恢复', style: AppTheme.cardTitle(p.textPrimary)),
                        const SizedBox(height: 6),
                        Text(
                          '从备份文件恢复数据。覆盖模式会先自动生成当前数据的回滚备份。',
                          style: AppTheme.footnote(p.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => _restore(overwrite: false),
                                child: const Text('合并恢复'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: p.danger,
                                  side: BorderSide(color: p.danger),
                                ),
                                onPressed: () => _restore(overwrite: true),
                                child: const Text('覆盖恢复'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('图片空间', style: AppTheme.cardTitle(p.textPrimary)),
                        const SizedBox(height: 6),
                        FutureBuilder<int>(
                          future: ImageStore.storageUsage(),
                          builder: (context, snap) {
                            final usage = snap.data ?? 0;
                            return Text(
                              '照片与小票占用约 ${(usage / 1024 / 1024).toStringAsFixed(1)} MB，'
                              '可安全清理删除记录后残留的图片文件',
                              style: AppTheme.footnote(p.textSecondary),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _working ? null : _cleanImages,
                          icon: const Icon(
                            PhosphorIconsDuotone.sparkle,
                            size: 20,
                          ),
                          label: const Text('清理无引用图片'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                StatusBanner(
                  message:
                      '说明：备份不包含 AI API Key、家庭密码、家庭云绑定与密钥（安全考虑）。'
                      '恢复后请重新填写 AI 配置；家庭同步请在新设备上用配对码重新加入。',
                  tone: StatusBannerTone.info,
                ),
              ],
            ),
    );
  }
}
