import 'package:json_annotation/json_annotation.dart';

part 'session_access_model.g.dart';

@JsonSerializable()
class SessionAccessModel {
  @JsonKey(name: 'purchase_id')
  final String purchaseId;

  @JsonKey(name: 'session_id')
  final String sessionId;

  @JsonKey(name: 'session_title')
  final String sessionTitle;

  @JsonKey(name: 'session_thumbnail')
  final String? sessionThumbnail;

  @JsonKey(name: 'session_status')
  final String sessionStatus;

  @JsonKey(name: 'scheduled_start_time')
  final String scheduledStartTime;

  @JsonKey(name: 'faculty_name')
  final String? facultyName;

  @JsonKey(name: 'faculty_photo')
  final String? facultyPhoto;

  @JsonKey(name: 'amount_paid')
  final num amountPaid;

  final String currency;

  @JsonKey(name: 'payment_status')
  final String paymentStatus;

  @JsonKey(name: 'purchased_at')
  final String? purchasedAt;

  @JsonKey(name: 'is_active', defaultValue: true)
  final bool isActive;

  SessionAccessModel({
    required this.purchaseId,
    required this.sessionId,
    required this.sessionTitle,
    this.sessionThumbnail,
    required this.sessionStatus,
    required this.scheduledStartTime,
    this.facultyName,
    this.facultyPhoto,
    required this.amountPaid,
    required this.currency,
    required this.paymentStatus,
    this.purchasedAt,
    required this.isActive,
  });

  factory SessionAccessModel.fromJson(Map<String, dynamic> json) =>
      _$SessionAccessModelFromJson(json);

  Map<String, dynamic> toJson() => _$SessionAccessModelToJson(this);

  SessionAccessModel copyWith({
    String? purchaseId,
    String? sessionId,
    String? sessionTitle,
    String? sessionThumbnail,
    String? sessionStatus,
    String? scheduledStartTime,
    String? facultyName,
    String? facultyPhoto,
    num? amountPaid,
    String? currency,
    String? paymentStatus,
    String? purchasedAt,
    bool? isActive,
  }) {
    return SessionAccessModel(
      purchaseId: purchaseId ?? this.purchaseId,
      sessionId: sessionId ?? this.sessionId,
      sessionTitle: sessionTitle ?? this.sessionTitle,
      sessionThumbnail: sessionThumbnail ?? this.sessionThumbnail,
      sessionStatus: sessionStatus ?? this.sessionStatus,
      scheduledStartTime: scheduledStartTime ?? this.scheduledStartTime,
      facultyName: facultyName ?? this.facultyName,
      facultyPhoto: facultyPhoto ?? this.facultyPhoto,
      amountPaid: amountPaid ?? this.amountPaid,
      currency: currency ?? this.currency,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      purchasedAt: purchasedAt ?? this.purchasedAt,
      isActive: isActive ?? this.isActive,
    );
  }
}

/// Model for session access status response
@JsonSerializable()
class SessionAccessStatus {
  @JsonKey(name: 'has_access')
  final bool hasAccess;

  @JsonKey(name: 'is_free')
  final bool isFree;

  final num price;

  @JsonKey(name: 'compare_at_price')
  final num? compareAtPrice;

  @JsonKey(name: 'purchase_id')
  final String? purchaseId;

  @JsonKey(name: 'purchased_at')
  final String? purchasedAt;

  /// Who can join: 'everyone' (default), 'subscribers_free', 'subscribers_only'.
  @JsonKey(name: 'access_mode', defaultValue: 'everyone')
  final String accessMode;

  /// Included with one of the student's package subscriptions.
  @JsonKey(name: 'included', defaultValue: false)
  final bool included;

  /// FREE, PURCHASED, INCLUDED, PAYMENT_REQUIRED or SUBSCRIPTION_REQUIRED.
  @JsonKey(name: 'reason_code')
  final String? reasonCode;

  SessionAccessStatus({
    required this.hasAccess,
    required this.isFree,
    required this.price,
    this.compareAtPrice,
    this.purchaseId,
    this.purchasedAt,
    this.accessMode = 'everyone',
    this.included = false,
    this.reasonCode,
  });

  factory SessionAccessStatus.fromJson(Map<String, dynamic> json) =>
      _$SessionAccessStatusFromJson(json);

  Map<String, dynamic> toJson() => _$SessionAccessStatusToJson(this);
}

/// Model for session access response
@JsonSerializable()
class SessionAccessResponse {
  @JsonKey(name: 'order_id')
  final String orderId;

  final num amount;

  final String currency;

  final SessionAccessDetails session;

  SessionAccessResponse({
    required this.orderId,
    required this.amount,
    required this.currency,
    required this.session,
  });

  factory SessionAccessResponse.fromJson(Map<String, dynamic> json) =>
      _$SessionAccessResponseFromJson(json);

  Map<String, dynamic> toJson() => _$SessionAccessResponseToJson(this);
}

@JsonSerializable()
class SessionAccessDetails {
  @JsonKey(name: 'session_id')
  final String sessionId;

  final String title;

  @JsonKey(name: 'scheduled_start_time')
  final String scheduledStartTime;

  SessionAccessDetails({
    required this.sessionId,
    required this.title,
    required this.scheduledStartTime,
  });

  factory SessionAccessDetails.fromJson(Map<String, dynamic> json) =>
      _$SessionAccessDetailsFromJson(json);

  Map<String, dynamic> toJson() => _$SessionAccessDetailsToJson(this);
}
