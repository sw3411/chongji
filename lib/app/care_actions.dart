import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/notifications/notification_service.dart';
import '../data/db/app_database.dart';
import '../domain/services/care_reminders.dart';
import 'providers.dart';

/// 通知按钮（吃完了 / 喝了 50 毫升 / 已服药）的处理。
///
/// 安卓在独立的后台环境里回调，拿不到界面的数据。APP 还在运行时转交给它处理，
/// 界面会立刻更新；没在运行就由后台直接写库。

const _portName = 'chongji.careActions';
const _handOverTimeout = Duration(seconds: 3);

/// 记录一次通知上的操作；对应的宠物或计划已不存在、或只读时返回 false。
Future<bool> performCareAction(
    ProviderReader read, CareTask task, String actionId) async {
  final pet = await read(petRepoProvider).getById(task.petId);
  final space = await read(cloudSpaceRepoProvider).getByPet(task.petId);
  if (pet == null || pet.isDeleted || !(space?.canWrite ?? true)) return false;
  switch (task.kind) {
    case CareKind.meal:
      await read(dailyCareProvider.notifier).checkMeal(
        task.petId,
        task.index,
        date: task.day,
        leftover: actionId == careActionLeftover,
      );
    case CareKind.water:
      final ml = actionId.startsWith(careActionWaterPrefix)
          ? int.tryParse(actionId.substring(careActionWaterPrefix.length))
          : null;
      if (ml == null) return false;
      await read(dailyCareProvider.notifier)
          .addWater(task.petId, ml, task.day);
    case CareKind.medication:
      final repo = read(medicationRepoProvider);
      if (await repo.getById(task.refId) == null) return false;
      await repo.take(task.refId, task.index, date: task.day);
  }
  return true;
}

/// 记录成功后才撤掉通知：万一写库失败，通知还在，可以再点一次。
Future<void> _performAndDismiss(
    ProviderReader read, CareTask task, String actionId) async {
  await performCareAction(read, task, actionId);
  try {
    await NotificationService.cancelById(task.notifyId);
    await NotificationService.cancelById(task.missedNotifyId);
  } catch (_) {} // 已经记好了，不能因此当成失败再记一次
}

/// APP 启动时调用：接手后台转来的通知操作。
void listenForCareActions(ProviderContainer container) {
  final port = ReceivePort();
  IsolateNameServer.removePortNameMapping(_portName);
  IsolateNameServer.registerPortWithName(port.sendPort, _portName);
  port.listen((message) async {
    final [String payload, String actionId, int deadline, SendPort reply] =
        message as List;
    // 过期说明后台已等不及自己写了，再处理会把喝水记两次。
    if (DateTime.now().millisecondsSinceEpoch > deadline) return;
    reply.send(true);
    final task = CareTask.parse(payload)!;
    try {
      await _performAndDismiss(container.read, task, actionId);
      reply.send(true);
      container.invalidate(medLogsProvider(task.petId));
      await scheduleAutoSync(container.read, task.petId,
          delay: const Duration(seconds: 1));
    } catch (_) {
      reply.send(false); // 通知仍在，用户可以再点
    }
  });
}

/// 交给正在运行的 APP。null = 没在运行；否则为它是否记录成功。
Future<bool?> _handOverToApp(String payload, String actionId) async {
  final app = IsolateNameServer.lookupPortByName(_portName);
  if (app == null) return null;
  final port = ReceivePort();
  final replies = StreamIterator(port);
  try {
    app.send([
      payload,
      actionId,
      // 比等待时间略短，两边不会同时处理。
      DateTime.now().add(_handOverTimeout * 0.8).millisecondsSinceEpoch,
      port.sendPort,
    ]);
    // 第一条回复表示已接手，第二条是结果。
    try {
      await replies.moveNext().timeout(_handOverTimeout);
    } on TimeoutException {
      return null;
    }
    await replies.moveNext().timeout(const Duration(seconds: 15));
    return replies.current == true;
  } finally {
    port.close();
  }
}

/// 已处理或处理中的通知：连点两下只记一次。
final _handled = <String>{};
Future<void> _tail = Future<void>.value();

/// 后台入口，由通知插件在独立环境中调用。
@pragma('vm:entry-point')
void onCareNotificationAction(NotificationResponse response) {
  final payload = response.payload ?? '';
  final actionId = response.actionId ?? '';
  final task = CareTask.parse(payload);
  if (task == null || actionId.isEmpty || !_handled.add(payload)) return;
  DartPluginRegistrant.ensureInitialized();
  _tail = _tail.then((_) async {
    try {
      final done = await _handOverToApp(payload, actionId);
      if (done == null) await _runWithoutApp(task, actionId);
      if (done == false) _handled.remove(payload);
    } catch (_) {
      _handled.remove(payload);
    }
  });
}

Future<void> _runWithoutApp(CareTask task, String actionId) async {
  final db = AppDatabase();
  final container =
      ProviderContainer(overrides: [dbProvider.overrideWithValue(db)]);
  try {
    await _performAndDismiss(container.read, task, actionId);
    try {
      await rescheduleCareReminders(container.read);
    } catch (_) {} // 已记录成功；提醒下次打开时会重排
  } finally {
    container.dispose();
    await db.close();
  }
}
