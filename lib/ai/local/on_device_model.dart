// 本机模型裁剪版占位（4.65 起不再内置任何本机 AI 模型）：
// 不加载原生库、不下载模型文件，始终返回「不可用」，所有识别请求统一走云端服务商。
// 仅保留最小 API 表面积，兼容任务队列/记账流程中尚未删除的兜底引用；
// 界面入口（模型下载页、AI 设置本机服务商）与原生 C++ 库均未引入。
import 'dart:io';

import 'package:flutter/foundation.dart';

enum OnDeviceModelPhase {
  unavailable,
  missing,
  downloading,
  paused,
  verifying,
  ready,
  networkError,
  integrityError,
  storageError,
}

enum LocalInferenceError {
  cancelled,
  modelUnavailable,
  contextTooLong,
  generationFailed,
  timedOut,
  invalidImage,
  invalidAudio,
}

class OnDeviceModel extends ChangeNotifier {
  OnDeviceModel._();

  static final shared = OnDeviceModel._();
  static final visionProjector = OnDeviceModel._();
  static final speechModel = OnDeviceModel._();

  static String get displayName => 'Qwen3.5 2B';
  static String get displaySize => '1.28 GB';
  static int get fileSize => 0;
  static String get visionDisplaySize => '668 MB';
  static String get speechDisplayName => 'SenseVoice Small';
  static String get speechDisplaySize => '240 MB';
  static const storageDirectoryName = 'local-ai';

  bool get supported => false;
  OnDeviceModelPhase get phase => OnDeviceModelPhase.unavailable;
  double get progress => 0;

  static bool isManagedModelFile(String path) => false;
  static Future<void> prepareForStorageCleanup() async {}
  static Future<void> finishStorageCleanup() async {}

  Future<bool> ready() async => false;
  Future<void> refresh() async {}
  Future<void> download() async {}
  void pause() {}
  Future<void> remove() async {}

  static Future<bool> visionReady() async => false;
  static Future<String> transcribeSpeech(File audio) async =>
      throw LocalInferenceError.modelUnavailable;
  static Future<String> testSpeech() async =>
      throw LocalInferenceError.modelUnavailable;
}

class OnDeviceText {
  OnDeviceText._();
  static final shared = OnDeviceText._();

  Future<String> chat(String prompt, String? systemPrompt) async =>
      throw LocalInferenceError.modelUnavailable;

  Stream<Map<String, dynamic>> stream({
    required List<Map<String, dynamic>> messages,
    required List<Map<String, dynamic>> tools,
  }) =>
      Stream<Map<String, dynamic>>.error(LocalInferenceError.modelUnavailable);

  Future<void> test() async => throw LocalInferenceError.modelUnavailable;
}

class OnDeviceVision {
  OnDeviceVision._();
  static final shared = OnDeviceVision._();

  Future<String> extract(File image, String prompt) async =>
      throw LocalInferenceError.modelUnavailable;

  Future<void> test() async => throw LocalInferenceError.modelUnavailable;
}
