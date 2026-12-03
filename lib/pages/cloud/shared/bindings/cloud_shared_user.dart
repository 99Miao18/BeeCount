import 'package:flutter_cloud_sync/flutter_cloud_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers.dart';

final cloudSharedUserProvider =
    FutureProvider.autoDispose<CloudUser?>((ref) async {
  var disposed = false;
  ref.onDispose(() => disposed = true);
  final auth = await ref.watch(authServiceProvider.future);
  final user = await auth.currentUser;
  if (user == null && auth is BeeCountCloudAuthService) {
    // 有本地会话却拿不到用户：几乎都是刷新 token 时网络不可达（凭证没坏、
    // 会话也没被清）。抛网络异常让页面提示「检查网络」，而不是把已登录的
    // 用户当成「未登录」展示登录入口。
    final failure = auth.lastSessionFailure;
    if (auth.currentUserId != null && failure != null) {
      throw failure;
    }
  }
  if (!disposed) {
    var previous = user;
    final subscription = auth.authStateChanges.listen((next) {
      if (!disposed && next != previous) {
        previous = next;
        ref.invalidateSelf();
      }
    }, onError: (Object error, StackTrace stack) {
      if (!disposed) ref.invalidateSelf();
    });
    ref.onDispose(subscription.cancel);
  }
  return user;
});
