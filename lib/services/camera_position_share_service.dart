import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/camera_position.dart';
import '../services/camera_position_service.dart';

/// 分享文件魔数头 —— 8 字节："TF0047" + 版本号 + 类型码。
/// 扩展名固定 .tff0047；记事本打开只能看到二进制乱码。
const List<int> _magic = [0x54, 0x46, 0x30, 0x30, 0x34, 0x37]; // "TF0047"
const int _version = 0x01;

enum _FileType {
  group(0x01),
  all(0x02),
  position(0x03);

  final int code;
  const _FileType(this.code);
}

class _SharePayload {
  final int version;
  final int typeCode;
  final String exportedAt;
  final String? groupId;
  final String? groupName;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> positions;

  _SharePayload({
    required this.typeCode,
    this.groupId,
    this.groupName,
    required this.groups,
    required this.positions,
  })  : version = _version,
        exportedAt = DateTime.now().toIso8601String();

  Map<String, dynamic> toJson() => {
        'app': '车迷驿',
        'version': version,
        'type': typeCode,
        'exportedAt': exportedAt,
        'groupId': groupId,
        'groupName': groupName,
        'groups': groups,
        'positions': positions,
      };
}

class CameraPositionImportResult {
  final bool success;
  final String? errorMessage;
  final int fileTypeCode;
  final String? groupName;
  final int totalGroups, totalPositions;
  final int newGroups, updatedGroups, newPositions, updatedPositions;

  const CameraPositionImportResult({
    required this.success,
    this.errorMessage,
    this.fileTypeCode = 0,
    this.groupName,
    this.totalGroups = 0,
    this.totalPositions = 0,
    this.newGroups = 0,
    this.updatedGroups = 0,
    this.newPositions = 0,
    this.updatedPositions = 0,
  });

  bool get isGroupFile => fileTypeCode == _FileType.group.code;
  bool get isAllFile => fileTypeCode == _FileType.all.code;
  bool get isPositionFile => fileTypeCode == _FileType.position.code;
}

class CameraPositionShareService {
  CameraPositionShareService._();
  static final CameraPositionShareService instance = CameraPositionShareService._();

  // ==========================================================================
  // 编解码
  // ==========================================================================

  Uint8List _encode(_SharePayload payload) {
    final json = jsonEncode(payload.toJson());
    final compressed = gzip.encode(utf8.encode(json));
    final bytes = BytesBuilder();
    bytes.add(_magic);
    bytes.add([_version, payload.typeCode]);
    bytes.add(compressed);
    return bytes.toBytes();
  }

  _SharePayload? _decode(Uint8List bytes) {
    if (bytes.length < 10) return null;
    for (int i = 0; i < 6; i++) {
      if (bytes[i] != _magic[i]) return null;
    }
    if (bytes[6] != _version) return null;
    final type = bytes[7];
    final body = bytes.sublist(8);
    try {
      final decompressed = gzip.decode(body);
      final map = jsonDecode(utf8.decode(decompressed)) as Map<String, dynamic>;
      return _SharePayload(
        typeCode: type,
        groupId: map['groupId'] as String?,
        groupName: map['groupName'] as String?,
        groups: (map['groups'] as List).cast<Map<String, dynamic>>(),
        positions: (map['positions'] as List).cast<Map<String, dynamic>>(),
      );
    } catch (_) {
      return null;
    }
  }

  // ==========================================================================
  // 构建分享数据（返回 bytes + 建议文件名）
  // ==========================================================================

  ({Uint8List bytes, String suggestedName}) _build({
    required _FileType fileType,
    String? groupId,
    String? positionId,
  }) {
    final svc = CameraPositionService.instance;
    String? groupName;
    List<CameraPositionGroup> groups;
    List<CameraPosition> positions;
    String name;

    if (fileType == _FileType.position &&
        positionId != null &&
        positionId.isNotEmpty) {
      final target = svc.positions.firstWhere(
        (p) => p.id == positionId,
        orElse: () => CameraPosition(
          id: positionId,
          name: '未知机位',
          groupId: '',
          latitude: 0,
          longitude: 0,
        ),
      );
      // 连同所属分组链一起导出，导入后才能还原层级位置
      final ids = <String>{};
      var parent = target.groupId;
      while (parent.isNotEmpty && !ids.contains(parent)) {
        ids.add(parent);
        final g = svc.groupById(parent);
        parent = g?.parentGroupId ?? '';
      }
      groups = svc.groups.where((g) => ids.contains(g.id)).toList();
      positions = [target];
      name = '机位_${target.name}.tff0047';
    } else if (fileType == _FileType.group && groupId != null && groupId.isNotEmpty) {
      final target = svc.groups.firstWhere(
        (g) => g.id == groupId,
        orElse: () => CameraPositionGroup(id: groupId, name: '未知分组'),
      );
      groupName = target.name;
      final ids = <String>{groupId};
      bool changed = true;
      while (changed) {
        changed = false;
        for (final g in svc.groups) {
          if (g.parentGroupId.isNotEmpty &&
              ids.contains(g.parentGroupId) &&
              !ids.contains(g.id)) {
            ids.add(g.id);
            changed = true;
          }
        }
      }
      groups = svc.groups.where((g) => ids.contains(g.id)).toList();
      positions = svc.positions.where((p) => ids.contains(p.groupId)).toList();
      name = '机位_$groupName.tff0047';
    } else {
      groups = svc.groups.toList();
      positions = svc.positions.toList();
      name = '全部机位.tff0047';
    }

    final payload = _SharePayload(
      typeCode: fileType.code,
      groupId: groupId,
      groupName: groupName,
      groups: groups.map((g) => g.toJson()).toList(),
      positions: positions.map((p) => p.toJson()).toList(),
    );
    return (bytes: _encode(payload), suggestedName: name);
  }

  // ==========================================================================
  // 移动端：调系统分享
  // ==========================================================================

  Future<void> shareGroup({
    required String groupId,
    Rect? sharePositionOrigin,
  }) async {
    final data = _build(fileType: _FileType.group, groupId: groupId);
    final temp = await _writeTemp(data.bytes, data.suggestedName);
    if (temp == null) return;
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(temp)],
        text: '来自「车迷驿」的机位数据，可在车迷驿中恢复',
        subject: '车迷驿机位数据',
        sharePositionOrigin: sharePositionOrigin,
      ));
    } catch (_) {
      // 桌面端调系统分享可能不支持，让上层自己 fallback 到 save
    }
  }

  Future<void> shareAll({Rect? sharePositionOrigin}) async {
    final data = _build(fileType: _FileType.all);
    final temp = await _writeTemp(data.bytes, data.suggestedName);
    if (temp == null) return;
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(temp)],
        text: '来自「车迷驿」的全部机位数据',
        subject: '车迷驿机位数据',
        sharePositionOrigin: sharePositionOrigin,
      ));
    } catch (_) {}
  }

  Future<void> sharePosition({
    required String positionId,
    Rect? sharePositionOrigin,
  }) async {
    final data = _build(fileType: _FileType.position, positionId: positionId);
    final temp = await _writeTemp(data.bytes, data.suggestedName);
    if (temp == null) return;
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(temp)],
        text: '来自「车迷驿」的机位数据，可在车迷驿中恢复',
        subject: '车迷驿机位数据',
        sharePositionOrigin: sharePositionOrigin,
      ));
    } catch (_) {}
  }

  // ==========================================================================
  // 桌面端：另存为
  // ==========================================================================

  Future<String?> saveGroup({required String groupId}) async {
    final data = _build(fileType: _FileType.group, groupId: groupId);
    return _saveAs(data.suggestedName, data.bytes);
  }

  Future<String?> saveAll() async {
    final data = _build(fileType: _FileType.all);
    return _saveAs(data.suggestedName, data.bytes);
  }

  Future<String?> savePosition({required String positionId}) async {
    final data = _build(fileType: _FileType.position, positionId: positionId);
    return _saveAs(data.suggestedName, data.bytes);
  }

  Future<String?> _saveAs(String suggestedName, Uint8List bytes) async {
    final uri = await FilePicker.saveFile(
      fileName: suggestedName,
      bytes: bytes,
      mimeType: 'application/octet-stream',
      dialogTitle: '保存机位数据',
    );
    return uri?.toFilePath();
  }

  // ==========================================================================
  // 导入
  // ==========================================================================

  Future<CameraPositionImportResult?> importFromDisk() async {
    final paths = await FilePicker.pickFiles(
      allowedExtensions: ['tff0047'],
      type: FileType.custom,
    );
    if (paths.isEmpty) return null;
    final path = paths.single.path;
    if (path == null || path.isEmpty) return null;
    return await _importFrom(path);
  }

  /// 从系统剪贴板读取复制/剪切的文件并导入（仅桌面端）。
  Future<CameraPositionImportResult?> importFromClipboard() async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return const CameraPositionImportResult(
        success: false,
        errorMessage: '当前平台不支持从剪贴板导入',
      );
    }
    final files = await Pasteboard.files();
    if (files.isEmpty) {
      return const CameraPositionImportResult(
        success: false,
        errorMessage: '剪贴板中没有文件，请先在文件管理器中复制 .tff0047 文件',
      );
    }
    final target = files.firstWhere(
      (path) => path.toLowerCase().endsWith('.tff0047'),
      orElse: () => '',
    );
    if (target.isEmpty) {
      return const CameraPositionImportResult(
        success: false,
        errorMessage: '剪贴板中的文件不是车迷驿分享文件（.tff0047）',
      );
    }
    return _importFrom(target);
  }

  /// 从指定路径导入（供系统「用其他应用打开 / 分享到」等场景使用）。
  Future<CameraPositionImportResult?> importFromPath(String path) =>
      _importFrom(path);

  Future<CameraPositionImportResult?> _importFrom(String path) async {
    final payload = _decode(await File(path).readAsBytes());
    if (payload == null) {
      return const CameraPositionImportResult(
        success: false,
        errorMessage: '文件损坏或不是车迷驿分享文件',
      );
    }

    final svc = CameraPositionService.instance;
    final groups = payload.groups.map(CameraPositionGroup.fromJson).toList();
    final positions = payload.positions.map(CameraPosition.fromJson).toList();
    final existingGroupIds = svc.groups.map((g) => g.id).toSet();
    final existingPositionIds = svc.positions.map((p) => p.id).toSet();

    int newGroups = 0, updatedGroups = 0;
    for (final g in groups) {
      await svc.saveGroup(g);
      existingGroupIds.contains(g.id) ? updatedGroups++ : newGroups++;
    }
    int newPositions = 0, updatedPositions = 0;
    for (final p in positions) {
      await svc.savePosition(p);
      existingPositionIds.contains(p.id) ? updatedPositions++ : newPositions++;
    }

    return CameraPositionImportResult(
      success: true,
      fileTypeCode: payload.typeCode,
      groupName: payload.groupName,
      totalGroups: groups.length,
      totalPositions: positions.length,
      newGroups: newGroups,
      updatedGroups: updatedGroups,
      newPositions: newPositions,
      updatedPositions: updatedPositions,
    );
  }

  Future<String?> _writeTemp(Uint8List bytes, String name) async {
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(bytes);
      return f.path;
    } catch (_) {
      return null;
    }
  }
}
