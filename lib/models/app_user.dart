class AppUser {
  AppUser({
    required this.id,
    required this.name,
    required this.role,
    required this.permissions,
    this.groupId,
    this.groupName,
    this.title,
    this.branchId,
    this.branchName,
    this.phone,
  });

  final String id;
  final String name;
  final String role;
  final List<String> permissions;
  final String? groupId;
  final String? groupName;
  final String? title;
  final String? branchId;
  final String? branchName;
  final String? phone;

  static const _hqBranchId = '6d13d1d1-50a8-47da-b127-40298b0f8aaf';
  static const _daeguBranchId = 'a34901c1-99c6-4142-a92c-128d82d06181';

  bool get isHqBranch {
    if ((branchId ?? '').trim() == _hqBranchId) return true;
    final n = (branchName ?? '').trim();
    return n == '본사' || n.toLowerCase() == 'hq';
  }

  bool get isDaeguBranch {
    if ((branchId ?? '').trim() == _daeguBranchId) return true;
    final n = (branchName ?? '').trim();
    // 대구지사는 영남지사로 이름이 바뀌었다 (예전 이름도 그대로 알아본다).
    return n.contains('영남') || n.contains('대구');
  }

  /// 부서 영업 + 지사 본사 (박정훈·김인엽·이상호·이상수)
  bool get isHqSales {
    final group = groupName?.trim();
    if (group == '본사영업') return true;
    return group == '영업' && isHqBranch;
  }

  /// 지사 책임자 직책 — 센터장은 지사장과 같은 권한 (인트라넷 `isBranchHeadTitle`).
  bool get isBranchHead {
    final t = title?.trim();
    return t == '지사장' || t == '센터장';
  }

  /// 부서 영업 + 지사 영남(대구) + 직책 지사장·센터장
  bool get isSalesDaeguBranchManager {
    return (groupName?.trim() == '영업') &&
        isBranchHead &&
        isDaeguBranch;
  }

  /// 헤더·서랍: `본사, 팀원`
  String get branchTitleLabel {
    final branch = branchName?.trim();
    final job = title?.trim();
    final b = (branch != null && branch.isNotEmpty) ? branch : '지사 미지정';
    final t = (job != null && job.isNotEmpty) ? job : '팀원';
    return '$b, $t';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role,
        'permissions': permissions,
        if (groupId != null) 'group_id': groupId,
        if (groupName != null) 'group_name': groupName,
        if (title != null) 'title': title,
        if (branchId != null) 'branch_id': branchId,
        if (branchName != null) 'branch_name': branchName,
        if (phone != null && phone!.trim().isNotEmpty) 'phone': phone,
      };

  factory AppUser.fromJson(Map<String, dynamic> json) {
    List<String> perms = [];
    final raw = json['permissions'];
    if (raw is List) {
      perms = raw.map((e) => e.toString()).toList();
    }
    String? branchName = _str(json, const ['branch_name', 'branchName']);
    final nested = json['coad_branch'];
    if ((branchName == null || branchName.isEmpty) && nested is Map) {
      branchName = nested['name']?.toString();
    }
    return AppUser(
      id: _str(json, const ['id']) ?? '',
      name: _str(json, const ['name']) ?? '',
      role: _str(json, const ['role']) ?? '',
      permissions: perms,
      groupId: _str(json, const ['group_id', 'groupId']),
      groupName: _str(json, const ['group_name', 'groupName']),
      title: _str(json, const ['title']),
      branchId: _str(json, const ['branch_id', 'branchId']),
      branchName: branchName,
      phone: _str(json, const [
        'phone',
        'mobile_phone',
        'cell_phone',
        'tel',
        'telephone',
        'contact_phone',
      ]),
    );
  }
}

String? _str(Map<String, dynamic> json, List<String> keys) {
  for (final k in keys) {
    final v = json[k];
    if (v != null) return v.toString();
  }
  return null;
}
