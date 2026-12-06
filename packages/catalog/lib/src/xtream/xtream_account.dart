import '../util/lenient.dart';

/// What the provider says about the subscription (`user_info`).
class XtreamAccount {
  const XtreamAccount({
    this.status,
    this.expiresAt,
    this.trial = false,
    this.maxConnections,
    this.activeConnections,
  });

  factory XtreamAccount.fromJson(Map<String, Object?> info) {
    final user = info['user_info'];
    if (user is! Map) return const XtreamAccount();
    // Seconds since 1970; « null », 0 or nothing: no end date.
    final exp = asInt(user['exp_date']);
    return XtreamAccount(
      status: asString(user['status']),
      expiresAt: exp == null || exp <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(exp * 1000),
      trial: asInt(user['is_trial']) == 1,
      maxConnections: asInt(user['max_connections']),
      activeConnections: asInt(user['active_cons']),
    );
  }

  /// « Active », « Expired », « Banned », « Disabled »…
  final String? status;

  /// End of the subscription; null when it has none.
  final DateTime? expiresAt;
  final bool trial;
  final int? maxConnections;
  final int? activeConnections;

  bool get active => status == null || status!.toLowerCase() == 'active';

  /// Whole days left at [now]; null without an end date.
  int? daysLeft(DateTime now) =>
      expiresAt == null ? null : expiresAt!.difference(now).inHours ~/ 24;
}
