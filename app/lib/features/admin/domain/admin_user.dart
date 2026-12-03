/// Admin panelindeki "Kullanıcılar" listesinin bir satırı.
///
/// KVKK veri minimizasyonu: yalnızca ad, e-posta, kayıt tarihi ve onboarding
/// durumu gelir; tercihler, konum ve bildirim ayarları panele açılmaz
/// (bkz. `admin_list_users` RPC'si).
class AdminUser {
  const AdminUser({
    required this.id,
    required this.fullName,
    required this.email,
    required this.onboardingCompleted,
    required this.createdAt,
  });

  final String id;
  final String fullName;
  final String email;
  final bool onboardingCompleted;
  final DateTime createdAt;

  String get displayName => fullName.trim().isEmpty ? email : fullName.trim();

  /// Arama kutusu: ad ya da e-posta içinde geçiyorsa eşleşir.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return fullName.toLowerCase().contains(q) ||
        email.toLowerCase().contains(q);
  }

  factory AdminUser.fromJson(Map<String, dynamic> json) => AdminUser(
    id: json['id'] as String,
    fullName: json['full_name'] as String? ?? '',
    email: json['email'] as String? ?? '',
    onboardingCompleted: json['onboarding_completed'] as bool? ?? false,
    createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
  );
}

/// Sunucunun döndürdüğü kullanıcılar ve tüm kayıtlı kullanıcı sayısı.
/// [total] listeden büyükse sunucu sınırı uygulanmıştır.
class AdminUsers {
  const AdminUsers({required this.items, required this.total});

  final List<AdminUser> items;
  final int total;

  bool get truncated => total > items.length;
}
