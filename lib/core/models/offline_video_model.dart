class OfflineVideoModel {
  final String videoId;
  final String title;
  final String? thumbnailUrl;
  final String facultyName;
  final int durationSeconds;
  final double fileSizeMb;
  final DateTime downloadedAt;
  final String filePath;
  final String? moduleName;
  final String? seriesName;

  /// The account that downloaded the video. Null for downloads made before
  /// this field existed; the first account that loads them adopts them.
  final String? userId;

  /// When the server last confirmed this account may watch the video (the
  /// download itself counts). Null for older downloads: [downloadedAt] is
  /// used instead.
  final DateTime? verifiedAt;
  final String? fileRevision;

  OfflineVideoModel({
    required this.videoId,
    required this.title,
    this.thumbnailUrl,
    this.facultyName = '',
    this.durationSeconds = 0,
    this.fileSizeMb = 0,
    required this.downloadedAt,
    required this.filePath,
    this.moduleName,
    this.seriesName,
    this.userId,
    this.verifiedAt,
    this.fileRevision,
  });

  String get fileName => filePath.endsWith('/video_${videoId}_update.mp4')
      ? 'video_${videoId}_update.mp4' : 'video_$videoId.mp4';

  bool isOlderThan(String? currentRevision) =>
      currentRevision != null && currentRevision != fileRevision;

  /// The last time access was confirmed (the download, or a later check).
  DateTime get lastConfirmedAt => verifiedAt ?? downloadedAt;

  String get formattedDuration {
    final hours = durationSeconds ~/ 3600;
    final minutes = (durationSeconds % 3600) ~/ 60;
    final seconds = durationSeconds % 60;
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    if (minutes > 0) {
      return '${minutes}m ${seconds}s';
    }
    return '${seconds}s';
  }

  String get formattedFileSize {
    if (fileSizeMb >= 1024) {
      return '${(fileSizeMb / 1024).toStringAsFixed(1)} GB';
    }
    return '${fileSizeMb.toStringAsFixed(1)} MB';
  }

  OfflineVideoModel copyWith({String? userId, DateTime? verifiedAt}) =>
      OfflineVideoModel(
        videoId: videoId,
        title: title,
        thumbnailUrl: thumbnailUrl,
        facultyName: facultyName,
        durationSeconds: durationSeconds,
        fileSizeMb: fileSizeMb,
        downloadedAt: downloadedAt,
        filePath: filePath,
        moduleName: moduleName,
        seriesName: seriesName,
        userId: userId ?? this.userId,
        verifiedAt: verifiedAt ?? this.verifiedAt,
        fileRevision: fileRevision,
      );

  Map<String, dynamic> toJson() => {
        'videoId': videoId,
        'title': title,
        'thumbnailUrl': thumbnailUrl,
        'facultyName': facultyName,
        'durationSeconds': durationSeconds,
        'fileSizeMb': fileSizeMb,
        'downloadedAt': downloadedAt.toIso8601String(),
        'filePath': filePath,
        'moduleName': moduleName,
        'seriesName': seriesName,
        if (userId != null) 'userId': userId,
        if (verifiedAt != null) 'verifiedAt': verifiedAt!.toIso8601String(),
        if (fileRevision != null) 'fileRevision': fileRevision,
      };

  factory OfflineVideoModel.fromJson(Map<String, dynamic> json) =>
      OfflineVideoModel(
        videoId: json['videoId'] as String,
        title: json['title'] as String,
        thumbnailUrl: json['thumbnailUrl'] as String?,
        facultyName: json['facultyName'] as String? ?? '',
        durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
        fileSizeMb: (json['fileSizeMb'] as num?)?.toDouble() ?? 0,
        downloadedAt: DateTime.parse(json['downloadedAt'] as String),
        filePath: json['filePath'] as String,
        moduleName: json['moduleName'] as String?,
        seriesName: json['seriesName'] as String?,
        userId: json['userId'] as String?,
        verifiedAt: DateTime.tryParse(json['verifiedAt'] as String? ?? ''),
        fileRevision: json['fileRevision'] as String?,
      );
}

/// Whether a downloaded video may play without asking the server.
enum OfflinePlay {
  /// Same account, access confirmed recently enough: play the file.
  allowed,

  /// Same account, but access was last confirmed too long ago (or the
  /// device clock went back past that time): the server must confirm first.
  needsOnlineCheck,

  /// Signed out, or downloaded by another account: never play the file.
  otherAccount,
}

/// What the server said about a video when a download was about to play.
enum OfflineAccessCheck {
  /// The account may watch it (also refreshes the offline allowance).
  allowed,

  /// The account may not watch it (expired, revoked, removed).
  denied,

  /// No answer (offline, timeout, server error).
  unknown,
}

/// Rules for playing downloaded videos. A download is a copy of paid
/// content, so it must not stay playable for ever once access has ended,
/// nor for another account on the same phone.
class OfflinePlaybackPolicy {
  OfflinePlaybackPolicy._();

  /// How long a download plays with no internet after the server last
  /// confirmed access. Every online play renews it.
  static const Duration grace = Duration(days: 30);

  /// Clock tolerance: a device clock this far behind the last confirmation
  /// is treated as moved back on purpose.
  static const Duration clockSkew = Duration(hours: 1);

  /// The decision without a server answer.
  static OfflinePlay withoutServer(
    OfflineVideoModel video, {
    required String? currentUserId,
    required DateTime now,
  }) {
    if (currentUserId == null || currentUserId.isEmpty) {
      return OfflinePlay.otherAccount;
    }
    if (video.userId != null && video.userId != currentUserId) {
      return OfflinePlay.otherAccount;
    }
    final confirmed = video.lastConfirmedAt;
    if (now.isBefore(confirmed.subtract(clockSkew))) {
      return OfflinePlay.needsOnlineCheck;
    }
    if (now.difference(confirmed) > grace) return OfflinePlay.needsOnlineCheck;
    return OfflinePlay.allowed;
  }

  /// Whether to play the file, given what the server said ([check]) and the
  /// offline rule. A server "no" always wins; with no answer the offline
  /// rule decides.
  static bool mayPlay(OfflinePlay offline, OfflineAccessCheck check) {
    if (offline == OfflinePlay.otherAccount) return false;
    switch (check) {
      case OfflineAccessCheck.allowed:
        return true;
      case OfflineAccessCheck.denied:
        return false;
      case OfflineAccessCheck.unknown:
        return offline == OfflinePlay.allowed;
    }
  }

  /// Days left before the download needs the internet again (0 when due).
  static int daysLeft(OfflineVideoModel video, DateTime now) {
    final left = grace - now.difference(video.lastConfirmedAt);
    return left.isNegative ? 0 : left.inDays;
  }
}
