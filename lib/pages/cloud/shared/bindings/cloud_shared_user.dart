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
    // 拿不到用户时，只有「网络够不着服务器」才当异常抛给页面（提示检查网络）。
    // 两种情况都算：
    //   1. 本地有会话但刷新 token 时连不上（凭证没坏、会话没被清）；
    //   2. 本地会话已被清，靠保存的邮密静默重登，但网络不可达。
    // 凭证被拒（密码错 / token 被 revoke）仍是「未登录」，让页面展示登录入口，
    // 不要拿网络文案掩盖真正的原因。
    final failure = auth.lastSessionFailure;
    if (failure is CloudNetworkException) throw failure;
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
