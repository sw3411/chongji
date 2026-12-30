import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/utils/system_settings.dart';
import '../../domain/models/enums.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';

/// 设置主页：宠物管理 / AI / 提醒 / 外观 / 云服务 / 数据 / 关于。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final settings = ref.watch(appSettingsProvider);
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final aiReady = ref.watch(aiConfigProvider).isReady;

    return PageScaffold(
      title: '设置',
      showBack: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          const AppSectionHeader(
            title: '宠物',
            icon: PhosphorIconsDuotone.pawPrint,
            padding: EdgeInsets.fromLTRB(4, 12, 4, 10),
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              for (final pet in pets)
                ListTile(
                  leading: PetAvatar(
                    path: pet.avatarPath,
                    speciesIcon: pet.species == PetSpecies.cat
                        ? PhosphorIconsDuotone.cat
                        : PhosphorIconsDuotone.dog,
                    size: 36,
                  ),
                  title: Text(pet.name, style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '${pet.species.label} · ${pet.breedLabel}',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  trailing: Icon(
                    PhosphorIconsBold.caretRight,
                    size: 16,
                    color: p.textTertiary,
                  ),
                  onTap: () => context.push('/pet/${pet.id}'),
                ),
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.plus,
                  color: p.accentText,
                  bgColor: p.accentSoft,
                ),
                title: Text('添加宠物', style: AppTheme.cardTitle(p.accentText)),
                onTap: () => context.push('/pet/new'),
              ),
            ],
          ),
          AppSectionHeader(
            title: 'AI',
            icon: PhosphorIconsDuotone.sparkle,
            iconColor: p.goldText,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.sparkle,
                  color: p.goldText,
                  bgColor: p.goldSoft,
                ),
                title: Text('AI 助手设置', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  aiReady ? '已配置' : '未配置',
                  style: AppTheme.footnote(
                    aiReady ? p.success : p.textSecondary,
                  ),
                ),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/settings/ai'),
              ),
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.chatCircle,
                  color: p.accentText,
                  bgColor: p.accentSoft,
                ),
                title: Text('AI 对话', style: AppTheme.cardTitle(p.textPrimary)),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/ai/chat'),
              ),
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.fileText,
                  color: p.info,
                  bgColor: p.infoSoft,
                ),
                title: Text('健康周报', style: AppTheme.cardTitle(p.textPrimary)),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/ai/weekly'),
              ),
            ],
          ),
          AppSectionHeader(
            title: '提醒',
            icon: PhosphorIconsDuotone.bell,
            iconColor: p.warning,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              SwitchListTile(
                secondary: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.bell,
                  color: p.warning,
                  bgColor: p.warningSoft,
                ),
                title: Text('到期提醒', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '疫苗 / 驱虫 / 称重 / 体型 / 生日',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                value: settings.reminderEnabled,
                onChanged: (v) async {
                  if (v) {
                    final granted = await NotificationService.requestPermission();
                    if (!granted) {
                      if (context.mounted) {
                        showNotificationPermissionDialog(context);
                      }
                      return;
                    }
                  } else {
                    await NotificationService.cancelAll();
                  }
                  await ref
                      .read(appSettingsProvider.notifier)
                      .update(settings.copy()..reminderEnabled = v);
                  if (v && context.mounted) _rescheduleAll(ref);
                },
              ),
              if (settings.reminderEnabled) ...[
                SwitchListTile(
                  secondary: _SettingIconBadge(
                    icon: PhosphorIconsDuotone.bowlFood,
                    color: p.accentText,
                    bgColor: p.accentSoft,
                  ),
                  title: Text('喂食提醒', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '按饮食计划的时间，通知上可直接记录',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  value: settings.mealReminderEnabled,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .update(settings.copy()..mealReminderEnabled = v),
                ),
                SwitchListTile(
                  secondary: _SettingIconBadge(
                    icon: PhosphorIconsDuotone.drop,
                    color: p.info,
                    bgColor: p.infoSoft,
                  ),
                  title: Text('喝水提醒', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '每天 10、15、20 点，喝够了就不提醒',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  value: settings.waterReminderEnabled,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .update(settings.copy()..waterReminderEnabled = v),
                ),
                SwitchListTile(
                  secondary: _SettingIconBadge(
                    icon: PhosphorIconsDuotone.warningCircle,
                    color: p.danger,
                    bgColor: p.dangerSoft,
                  ),
                  title: Text('异常预警', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '体重连续下降、食量变少时提醒',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  value: settings.careAlertEnabled,
                  onChanged: (v) => ref
                      .read(appSettingsProvider.notifier)
                      .update(settings.copy()..careAlertEnabled = v),
                ),
                SwitchListTile(
                  secondary: _SettingIconBadge(
                    icon: PhosphorIconsDuotone.sun,
                    color: p.goldText,
                    bgColor: p.goldSoft,
                  ),
                  title: Text('每日提醒摘要', style: AppTheme.cardTitle(p.textPrimary)),
                  subtitle: Text(
                    '每天 ${settings.dailyDigestHour}:00 推送当日到期事项',
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  value: settings.dailyDigestEnabled,
                  onChanged: (v) async {
                    if (v &&
                        !await NotificationService.isPermissionGranted()) {
                      final granted =
                          await NotificationService.requestPermission();
                      if (!granted) {
                        if (context.mounted) {
                          showNotificationPermissionDialog(context);
                        }
                        return;
                      }
                    }
                    await ref.read(appSettingsProvider.notifier).update(
                          settings.copy()..dailyDigestEnabled = v,
                        );
                    await rescheduleDailyDigest(ref.read);
                  },
                ),
                if (settings.dailyDigestEnabled)
                  ListTile(
                    leading: _SettingIconBadge(
                      icon: PhosphorIconsDuotone.clock,
                      color: p.accentText,
                      bgColor: p.accentSoft,
                    ),
                    title:
                        Text('推送时间', style: AppTheme.cardTitle(p.textPrimary)),
                    trailing: Text(
                      '${settings.dailyDigestHour.toString().padLeft(2, '0')}:00',
                      style: AppTheme.cardTitle(p.accentText),
                    ),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(
                          hour: settings.dailyDigestHour,
                          minute: 0,
                        ),
                      );
                      if (picked == null) return;
                      await ref.read(appSettingsProvider.notifier).update(
                            settings.copy()..dailyDigestHour = picked.hour,
                          );
                      await rescheduleDailyDigest(ref.read);
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          _SettingIconBadge(
                            icon: PhosphorIconsDuotone.calendarCheck,
                            color: p.success,
                            bgColor: p.successSoft,
                          ),
                          const SizedBox(width: 14),
                          Text(
                            '提前提醒窗口',
                            style: AppTheme.cardTitle(p.textPrimary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      AppSegmentedControl<int>(
                        expand: true,
                        compact: true,
                        value: settings.reminderDaysBefore,
                        items: const [
                          (value: 1, label: '提前1天', icon: null),
                          (value: 3, label: '提前3天', icon: null),
                          (value: 7, label: '提前7天', icon: null),
                        ],
                        onChanged: (v) async {
                          await ref.read(appSettingsProvider.notifier).update(
                                settings.copy()..reminderDaysBefore = v,
                              );
                          if (context.mounted) _rescheduleAll(ref);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          AppSectionHeader(
            title: '外观',
            icon: PhosphorIconsDuotone.moon,
            iconColor: p.info,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _SettingIconBadge(
                          icon: PhosphorIconsDuotone.moon,
                          color: p.info,
                          bgColor: p.infoSoft,
                        ),
                        const SizedBox(width: 14),
                        Text(
                          '外观主题',
                          style: AppTheme.cardTitle(p.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AppSegmentedControl<ThemeMode>(
                      expand: true,
                      compact: true,
                      value: settings.themeMode,
                      items: const [
                        (value: ThemeMode.system, label: '跟随系统', icon: null),
                        (value: ThemeMode.light, label: '浅色', icon: null),
                        (value: ThemeMode.dark, label: '深色', icon: null),
                      ],
                      onChanged: (m) => ref
                          .read(appSettingsProvider.notifier)
                          .update(settings.copy()..themeMode = m),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const AppSectionHeader(
            title: '云服务',
            icon: PhosphorIconsDuotone.identificationCard,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.identificationCard,
                  color: p.accentText,
                  bgColor: p.accentSoft,
                ),
                title: Text('云服务账号', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  CloudBaseConfig.configured ? '腾讯云 · 数据同步与社交用' : '未配置',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/settings/account'),
              ),
            ],
          ),
          AppSectionHeader(
            title: '数据',
            icon: PhosphorIconsDuotone.database,
            iconColor: p.success,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.wallet,
                  color: p.goldText,
                  bgColor: p.goldSoft,
                ),
                title: Text('消费账本', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '主粮零食医疗…笔笔清楚',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/expenses'),
              ),
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.cloud,
                  color: p.info,
                  bgColor: p.infoSoft,
                ),
                title: Text('家庭与同步', style: AppTheme.cardTitle(p.textPrimary)),
                subtitle: Text(
                  '按宠物共享给家人，查看/编辑/管理',
                  style: AppTheme.footnote(p.textSecondary),
                ),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/settings/cloud'),
              ),
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.cloudArrowUp,
                  color: p.success,
                  bgColor: p.successSoft,
                ),
                title: Text('备份与恢复', style: AppTheme.cardTitle(p.textPrimary)),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/settings/backup'),
              ),
            ],
          ),
          AppSectionHeader(
            title: '关于',
            icon: PhosphorIconsDuotone.info,
            iconColor: p.textSecondary,
          ),
          GroupedCard(
            dividerIndent: 62,
            children: [
              ListTile(
                leading: _SettingIconBadge(
                  icon: PhosphorIconsDuotone.info,
                  color: p.textSecondary,
                  bgColor: p.surfaceAlt,
                ),
                title: Text('关于宠迹', style: AppTheme.cardTitle(p.textPrimary)),
                trailing: Icon(
                  PhosphorIconsBold.caretRight,
                  size: 16,
                  color: p.textTertiary,
                ),
                onTap: () => context.push('/settings/about'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 按当前设置重排全部宠物提醒。
  static Future<void> _rescheduleAll(WidgetRef ref) =>
      rescheduleAllReminders(ref.read);
}

class _SettingIconBadge extends StatelessWidget {
  const _SettingIconBadge({
    required this.icon,
    required this.color,
    required this.bgColor,
  });

  final IconData icon;
  final Color color;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}
