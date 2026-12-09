import 'package:flutter_cloud_sync/flutter_cloud_sync.dart';

/// 云接口异常转成一句人能看懂的话，`shared/bindings` 下的页面共用。
///
/// 网络类异常（[CloudNetworkException]）不能显示成 `CloudSyncException: ...`
/// 那种原始串 —— 用户看不出发生了什么；认证失效也不该把
/// `User not authenticated` 直接怼到脸上。其它异常保留 message 便于排查。
String cloudErrorText(Object error) {
  if (error is CloudNetworkException) {
    return error.isTimeout
        ? '连接服务器超时，请检查网络后重试（Wi-Fi 可能已切换到移动数据）'
        : '无法连接服务器，请检查网络后重试';
  }
  if (error is CloudNotAuthenticatedException) {
    return '登录状态已失效，请到「云同步」重新登录';
  }
  if (error is CloudSyncException) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  return '$error';
}
