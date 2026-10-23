import 'enums.dart';

/// 时刻：生日 / 游玩 / 美容 / 纪念日等带照片的时间线节点。
class Moment {
  Moment({
    required this.id,
    required this.petId,
    required this.type,
    required this.date,
    required this.title,
    this.notes,
    this.location,
    this.imagePaths = const [],
    this.visibility = 'family',
    this.socialPostId,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String petId;
  final MomentType type;
  final DateTime date;
  final String title;
  final String? notes;
  final String? location;
  final List<String> imagePaths;

  /// 可见范围：family（家庭，默认）/ friends（好友）/ public（全网）/ private（仅自己）。
  /// 仅 friends/public 会发布到社交明文层；family/private 绝不出家庭加密层。
  final String visibility;

  /// 社交层动态 id（public_moments.id）；null = 未发布到动态圈。
  /// 编辑改可见范围 / 删除时刻时用它撤回云端动态。
  final String? socialPostId;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// 云同步墓碑：非空 = 已删除（保留一段时间供其他设备同步删除语义）。
  final DateTime? deletedAt;

  bool get isDeleted => deletedAt != null;

  /// 是否已发布到社交层（friends/public 且有云端动态 id）。
  bool get isOnSocial => socialPostId != null && socialPostId!.isNotEmpty;

  Moment copyWith({
    MomentType? type,
    DateTime? date,
    String? title,
    String? notes,
    String? location,
    List<String>? imagePaths,
    String? visibility,
    String? socialPostId,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) =>
      Moment(
        id: id,
        petId: petId,
        type: type ?? this.type,
        date: date ?? this.date,
        title: title ?? this.title,
        notes: notes ?? this.notes,
        location: location ?? this.location,
        imagePaths: imagePaths ?? this.imagePaths,
        visibility: visibility ?? this.visibility,
        // 撤回（置空）用下面的 withSocialPostId，copyWith 保持透传语义。
        socialPostId: socialPostId ?? this.socialPostId,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt,
      );

  /// 单纯改社交动态关联（撤回时显式置空——copyWith 无法区分 null 与未传）。
  Moment withSocialPostId(String? socialPostId) => Moment(
        id: id,
        petId: petId,
        type: type,
        date: date,
        title: title,
        notes: notes,
        location: location,
        imagePaths: imagePaths,
        visibility: visibility,
        socialPostId: socialPostId,
        createdAt: createdAt,
        updatedAt: updatedAt,
        deletedAt: deletedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'petId': petId,
        'type': type.name,
        'date': date.toIso8601String(),
        'title': title,
        'notes': notes,
        'location': location,
        'imagePaths': imagePaths,
        'visibility': visibility,
        'socialPostId': socialPostId,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'deletedAt': deletedAt?.toIso8601String(),
      };

  factory Moment.fromJson(Map<String, dynamic> json) => Moment(
        id: json['id'] as String,
        petId: json['petId'] as String,
        type: MomentType.fromName(json['type'] as String?),
        date: DateTime.parse(json['date'] as String),
        title: json['title'] as String? ?? '',
        notes: json['notes'] as String?,
        location: json['location'] as String?,
        imagePaths: (json['imagePaths'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        // 旧备份 / 旧云快照没有这两个字段：兜底为家庭可见、未发布社交层。
        visibility: json['visibility'] as String? ?? 'family',
        socialPostId: json['socialPostId'] as String?,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        deletedAt: json['deletedAt'] == null
            ? null
            : DateTime.parse(json['deletedAt'] as String),
      );
}
