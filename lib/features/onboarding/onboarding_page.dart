import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/constants/app_info.dart';
import '../../shared/widgets/common.dart';

/// 首次启动引导：品牌欢迎 + 核心能力介绍 + 添加第一只宠物 / 家庭入口。
class OnboardingHost extends ConsumerWidget {
  const OnboardingHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Scaffold(
      backgroundColor: p.canvas,
      body: SizedBox.expand(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const Spacer(flex: 2),
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    color: p.buttonBg,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    PhosphorIconsDuotone.pawPrint,
                    color: AppTheme.onFill,
                    size: 46,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  AppInfo.appName,
                  style: AppTheme.largeTitle(p.textPrimary, size: 38),
                ),
                const SizedBox(height: 8),
                Text(
                  AppInfo.appTagline,
                  style: AppTheme.subhead(p.textSecondary),
                ),
                const Spacer(),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 18,
                    ),
                    child: Column(
                      children: [
                        _FeatureRow(
                          icon: PhosphorIconsDuotone.heartbeat,
                          color: p.success,
                          bgColor: p.successSoft,
                          title: '健康管理',
                          subtitle: '体重曲线、疫苗驱虫到期提醒、就诊记录',
                        ),
                        Divider(height: 22, color: p.divider),
                        _FeatureRow(
                          icon: PhosphorIconsDuotone.bowlFood,
                          color: p.goldText,
                          bgColor: p.goldSoft,
                          title: 'AI 饮食计划',
                          subtitle: '按体重体型与口味偏好，生成每天每餐怎么喂',
                        ),
                        Divider(height: 22, color: p.divider),
                        _FeatureRow(
                          icon: PhosphorIconsDuotone.camera,
                          color: p.accentText,
                          bgColor: p.accentSoft,
                          title: '时刻与账本',
                          subtitle: '照片时间线记录成长，消费笔笔清楚',
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(flex: 2),
                PressScale(
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        await ref
                            .read(settingsRepoProvider)
                            .setBool('onboarded', true);
                        if (context.mounted) context.go('/pet/new');
                      },
                      child: const Text('开始使用'),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () async {
                    await ref
                        .read(settingsRepoProvider)
                        .setBool('onboarded', true);
                    if (context.mounted) context.go('/home');
                  },
                  child: const Text('先逛逛，稍后再添加宠物'),
                ),
                // 家人视角：宠物档案已在主人手机上，凭配对码/邀请码直接加入。
                TextButton(
                  onPressed: () async {
                    await ref
                        .read(settingsRepoProvider)
                        .setBool('onboarded', true);
                    if (context.mounted) context.go('/settings/cloud');
                  },
                  child: const Text('家人已创建？输码加入'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color color;
  final Color bgColor;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppTheme.cardTitle(p.textPrimary)),
              const SizedBox(height: 2),
              Text(subtitle, style: AppTheme.footnote(p.textSecondary)),
            ],
          ),
        ),
      ],
    );
  }
}
