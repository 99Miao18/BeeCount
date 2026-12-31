import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'project_tags.dart';

/// 项目头像的本地准备与缓存。
///
/// 设计要点：
/// - **引用存在标签名里**（`◆key|项目|a=<fileId>`，见 [ProjectTags]），所以头像
///   天然跟着标签同步走到另一台设备，不需要新增实体或改动服务端。
/// - **文件本身走云端已有的 user-global 附件通道**
///   （`/attachments/category-icons/upload`：ledger_id=NULL、按 (user, sha256)
///   去重、同账号任意设备可下载）。上传/下载由调用方用
///   `BeeCountCloudProvider.uploadCategoryIcon / downloadAttachment` 完成，
///   这里只负责"选图 → 压缩 → 落地 → 找缓存"。
/// - 缓存文件名就是 fileId，跨设备拉下来只会落一份；换头像后旧文件由
///   [remove] 清掉（云端留孤儿文件，服务端没有删除接口）。
class ProjectAvatarService {
  ProjectAvatarService._();

  /// 目录内尺寸：列表 38、详情 72，按 3x 屏取 256 足够。
  static const int targetSize = 256;
  static const int quality = 85;
  static const int maxUploadBytes = 2 * 1024 * 1024;

  static final ImagePicker _picker = ImagePicker();

  /// 目录路径缓存：列表要同步判断"有没有图"，不能每个 item 都 await 一次。
  static String? _dirPath;

  static Future<Directory> directory() async {
    final cached = _dirPath;
    if (cached != null) return Directory(cached);
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory(path.join(appDir.path, 'project_avatars'));
    if (!await dir.exists()) await dir.create(recursive: true);
    _dirPath = dir.path;
    return dir;
  }

  /// 预热目录（App 启动/进入项目页时调一次，之后 [cacheFileSync] 才有值）。
  static Future<void> warmUp() async {
    await directory();
  }

  /// 同步取本地缓存文件（可能不存在，调用方自己 existsSync 判断）。
  /// 目录尚未预热时返回 null —— 这是唯一需要调用方先 [warmUp] 的原因。
  static File? cacheFileSync(String fileId) {
    final dir = _dirPath;
    if (dir == null || fileId.isEmpty) return null;
    return File(path.join(dir, '$fileId.jpg'));
  }

  static Future<File> cacheFile(String fileId) async {
    final dir = await directory();
    return File(path.join(dir.path, '$fileId.jpg'));
  }

  static Future<bool> hasCache(String fileId) async {
    if (fileId.isEmpty) return false;
    final file = await cacheFile(fileId);
    return file.existsSync();
  }

  static Future<void> writeCache(String fileId, Uint8List bytes) async {
    if (fileId.isEmpty || bytes.isEmpty) return;
    final file = await cacheFile(fileId);
    await file.writeAsBytes(bytes, flush: true);
  }

  static Future<void> remove(String fileId) async {
    if (fileId.isEmpty) return;
    final file = await cacheFile(fileId);
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (_) {
        // 删缓存失败不影响主流程。
      }
    }
  }

  /// 选图并从相册/相机拿一张原始文件（未压缩）。
  static Future<File?> pick(ImageSource source) async {
    final picked = await _picker.pickImage(
        source: source, maxWidth: 2048, maxHeight: 2048);
    if (picked == null) return null;
    return File(picked.path);
  }

  /// 压缩到 [targetSize] 方图，落到临时文件（上传前用）。
  /// 返回值可能为 null（压缩失败时调用方回退用原图）。
  static Future<File?> compress(File source) async {
    try {
      final dir = await getTemporaryDirectory();
      final dest = path.join(dir.path,
          'project_avatar_${DateTime.now().millisecondsSinceEpoch}.jpg');
      final result = await FlutterImageCompress.compressAndGetFile(
        source.path,
        dest,
        minWidth: targetSize,
        minHeight: targetSize,
        quality: quality,
        format: CompressFormat.jpeg,
      );
      if (result == null) return null;
      return File(result.path);
    } catch (_) {
      return null;
    }
  }

  /// 把裁剪后的字节压成 256 方图（jpg，质量 85）。失败返回 null，调用方回退原图。
  static Future<Uint8List?> compressBytes(Uint8List input) async {
    if (input.isEmpty) return null;
    try {
      final out = await FlutterImageCompress.compressWithList(input,
          minWidth: targetSize,
          minHeight: targetSize,
          quality: quality,
          format: CompressFormat.jpeg);
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  static String mimeOf(File file) =>
      path.extension(file.path).toLowerCase() == '.png'
          ? 'image/png'
          : 'image/jpeg';

  static Future<Uint8List> bytesOf(File file) => file.readAsBytes();

  /// 从存储名里取头像 id（语义糖，避免各处重复 [ProjectTags.avatarIdOf]）。
  static String? avatarIdOf(String storageName) =>
      ProjectTags.avatarIdOf(storageName);
}
