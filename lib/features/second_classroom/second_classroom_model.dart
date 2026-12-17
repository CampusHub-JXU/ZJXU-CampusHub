import '../../core/util/json_coerce.dart';

enum SecondClassroomActivityStatus {
  all('', '全部状态'),
  warming('1', '活动预热'),
  recruiting('2', '正在招募'),
  running('3', '正在进行'),
  ended('4', '活动结束'),
  allIncludingUnauthorized('5', '全部活动');

  const SecondClassroomActivityStatus(this.value, this.label);

  final String value;
  final String label;
}

enum SecondClassroomActivitySort {
  upcoming('1', '即将开始'),
  popular('2', '最热排序'),
  latest('3', '最新发布');

  const SecondClassroomActivitySort(this.value, this.label);

  final String value;
  final String label;
}

enum SecondClassroomOrganizationType {
  all('', '全部组织'),
  studentDepartment('2', '学生部门'),
  studentClub('3', '学生社团');

  const SecondClassroomOrganizationType(this.value, this.label);

  final String value;
  final String label;
}

class SecondClassroomFilterOption {
  const SecondClassroomFilterOption({required this.value, required this.text});

  final String value;
  final String text;

  factory SecondClassroomFilterOption.fromJson(Map<String, dynamic> json) {
    return SecondClassroomFilterOption(
      value: asString(json['value'] ?? json['id']),
      text: asString(json['text'] ?? json['mc']),
    );
  }

  Map<String, dynamic> toJson() {
    return {'value': value, 'text': text};
  }
}

class SecondClassroomActivityQuery {
  const SecondClassroomActivityQuery({
    this.categoryId = '',
    this.status = SecondClassroomActivityStatus.recruiting,
    this.departmentId = '',
    this.sort = SecondClassroomActivitySort.upcoming,
    this.organizationType = SecondClassroomOrganizationType.all,
    this.keyword = '',
    this.searchUpdate = false,
    this.page = 1,
    this.limit = 10,
  });

  final String categoryId;
  final SecondClassroomActivityStatus status;
  final String departmentId;
  final SecondClassroomActivitySort sort;
  final SecondClassroomOrganizationType organizationType;
  final String keyword;
  final bool searchUpdate;
  final int page;
  final int limit;

  SecondClassroomActivityQuery copyWith({
    String? categoryId,
    SecondClassroomActivityStatus? status,
    String? departmentId,
    SecondClassroomActivitySort? sort,
    SecondClassroomOrganizationType? organizationType,
    String? keyword,
    bool? searchUpdate,
    int? page,
    int? limit,
  }) {
    return SecondClassroomActivityQuery(
      categoryId: categoryId ?? this.categoryId,
      status: status ?? this.status,
      departmentId: departmentId ?? this.departmentId,
      sort: sort ?? this.sort,
      organizationType: organizationType ?? this.organizationType,
      keyword: keyword ?? this.keyword,
      searchUpdate: searchUpdate ?? this.searchUpdate,
      page: page ?? this.page,
      limit: limit ?? this.limit,
    );
  }

  Map<String, dynamic> toFormData({required String menuToken}) {
    return {
      's0': categoryId,
      's1': status.value,
      's2': departmentId,
      's3': sort.value,
      's4': organizationType.value,
      'keyword': keyword,
      'searchUpdate': searchUpdate.toString(),
      'page': page,
      'limit': limit,
      '.me': menuToken,
    };
  }
}

class SecondClassroomCatalog {
  const SecondClassroomCatalog({
    required this.categories,
    required this.departments,
    required this.organizationTypes,
  });

  final List<SecondClassroomFilterOption> categories;
  final List<SecondClassroomFilterOption> departments;
  final List<SecondClassroomFilterOption> organizationTypes;

  factory SecondClassroomCatalog.fromJson(Map<String, dynamic> json) {
    return SecondClassroomCatalog(
      categories: _filterOptionsFromStoredJson(json['categories']),
      departments: _filterOptionsFromStoredJson(json['departments']),
      organizationTypes: _filterOptionsFromStoredJson(
        json['organizationTypes'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'categories': categories.map((option) => option.toJson()).toList(),
      'departments': departments.map((option) => option.toJson()).toList(),
      'organizationTypes': organizationTypes
          .map((option) => option.toJson())
          .toList(),
    };
  }
}

class SecondClassroomActivityPage {
  const SecondClassroomActivityPage({
    required this.items,
    required this.pageIndex,
    required this.pageSize,
    required this.totalPages,
    required this.count,
  });

  final List<SecondClassroomActivity> items;
  final int pageIndex;
  final int pageSize;
  final int totalPages;
  final int count;

  bool get hasMore => pageIndex < totalPages;
}

class SecondClassroomActivity {
  const SecondClassroomActivity({
    required this.id,
    required this.title,
    required this.coverId,
    required this.iconId,
    required this.registrationStartAt,
    required this.registrationEndAt,
    required this.activityStartAt,
    required this.activityEndAt,
    required this.creditHours,
    required this.location,
    required this.summary,
    required this.contactName,
    required this.contactPhone,
    required this.categoryName,
    required this.organizerName,
    required this.capacity,
    required this.enrolledCount,
    required this.isRegistered,
    required this.hasCheckedIn,
    required this.hasRetaken,
  });

  final int id;
  final String title;
  final String coverId;
  final String iconId;
  final DateTime? registrationStartAt;
  final DateTime? registrationEndAt;
  final DateTime? activityStartAt;
  final DateTime? activityEndAt;
  final double creditHours;
  final String location;
  final String summary;
  final String contactName;
  final String contactPhone;
  final String categoryName;
  final String organizerName;
  final int capacity;
  final int enrolledCount;
  final bool isRegistered;
  final bool hasCheckedIn;
  final bool hasRetaken;

  bool get isFull => capacity > 0 && enrolledCount >= capacity;

  bool isRecruitingAt(DateTime now) {
    final start = registrationStartAt;
    final end = registrationEndAt;
    if (start != null && now.isBefore(start)) return false;
    if (end != null && !now.isBefore(end)) return false;
    return !isFull;
  }

  String get recruitmentLabel {
    final now = DateTime.now();
    final start = registrationStartAt;
    final end = registrationEndAt;
    if (end != null && now.isAfter(end)) return '报名结束';
    if (start != null && now.isBefore(start)) return '活动预热';
    if (isFull) return '已招满';
    return '招募中';
  }

  SecondClassroomActivity copyWith({
    int? id,
    String? title,
    String? coverId,
    String? iconId,
    DateTime? registrationStartAt,
    DateTime? registrationEndAt,
    DateTime? activityStartAt,
    DateTime? activityEndAt,
    double? creditHours,
    String? location,
    String? summary,
    String? contactName,
    String? contactPhone,
    String? categoryName,
    String? organizerName,
    int? capacity,
    int? enrolledCount,
    bool? isRegistered,
    bool? hasCheckedIn,
    bool? hasRetaken,
  }) {
    return SecondClassroomActivity(
      id: id ?? this.id,
      title: title ?? this.title,
      coverId: coverId ?? this.coverId,
      iconId: iconId ?? this.iconId,
      registrationStartAt: registrationStartAt ?? this.registrationStartAt,
      registrationEndAt: registrationEndAt ?? this.registrationEndAt,
      activityStartAt: activityStartAt ?? this.activityStartAt,
      activityEndAt: activityEndAt ?? this.activityEndAt,
      creditHours: creditHours ?? this.creditHours,
      location: location ?? this.location,
      summary: summary ?? this.summary,
      contactName: contactName ?? this.contactName,
      contactPhone: contactPhone ?? this.contactPhone,
      categoryName: categoryName ?? this.categoryName,
      organizerName: organizerName ?? this.organizerName,
      capacity: capacity ?? this.capacity,
      enrolledCount: enrolledCount ?? this.enrolledCount,
      isRegistered: isRegistered ?? this.isRegistered,
      hasCheckedIn: hasCheckedIn ?? this.hasCheckedIn,
      hasRetaken: hasRetaken ?? this.hasRetaken,
    );
  }

  factory SecondClassroomActivity.fromJson(Map<String, dynamic> json) {
    return SecondClassroomActivity(
      id: asInt(json['id']),
      title: asString(json['mc'], trim: true),
      coverId: asString(json['fm'], trim: true),
      iconId: asString(json['tb'], trim: true),
      registrationStartAt: parseSecondClassroomDate(json['bmkssj']),
      registrationEndAt: parseSecondClassroomDate(json['bmjssj']),
      activityStartAt: parseSecondClassroomDate(json['hdkssj']),
      activityEndAt: parseSecondClassroomDate(json['hdjssj']),
      creditHours: asDouble(json['xs']),
      location: asString(json['hddd'], trim: true),
      summary: asString(json['hdjj'], trim: true),
      contactName: asString(json['lxr'], trim: true),
      contactPhone: asString(json['hdlxfs'], trim: true),
      categoryName: asString(json['flmc'], trim: true),
      organizerName: asString(json['zbzz'], trim: true),
      capacity: asInt(json['zmrs']),
      enrolledCount: asInt(json['hdbmrs']),
      isRegistered: json['sfbm'] == true,
      hasCheckedIn: json['sfqd'] == true,
      hasRetaken: json['sfqt'] == true,
    );
  }

  factory SecondClassroomActivity.fromDetailJson(Map<String, dynamic> json) {
    final category = json['hdfl'];
    final organizer = json['zzdw'];
    return SecondClassroomActivity(
      id: asInt(json['id']),
      title: asString(json['mc'], trim: true),
      coverId: asString(json['fm'], trim: true),
      iconId: category is Map<String, dynamic>
          ? asString(category['tb'], trim: true)
          : '',
      registrationStartAt: parseSecondClassroomDate(json['bmkssj']),
      registrationEndAt: parseSecondClassroomDate(json['bmjssj']),
      activityStartAt: parseSecondClassroomDate(json['hdkssj']),
      activityEndAt: parseSecondClassroomDate(json['hdjssj']),
      creditHours: asDouble(json['xs']),
      location: asString(json['hddd'], trim: true),
      summary: asString(json['hdjj'], trim: true),
      contactName: asString(json['lxr'], trim: true),
      contactPhone: asString(json['hdlxfs'], trim: true),
      categoryName: category is Map<String, dynamic>
          ? asString(category['mc'], trim: true)
          : '',
      organizerName: organizer is Map<String, dynamic>
          ? asString(organizer['mc'], trim: true)
          : asString(json['zbf'], trim: true),
      capacity: asInt(json['zmrs']),
      enrolledCount: asInt(json['hdbmrs']),
      isRegistered: json['sfbm'] == true,
      hasCheckedIn: json['sfqd'] == true,
      hasRetaken: json['sfqt'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'coverId': coverId,
      'iconId': iconId,
      'registrationStartAt': registrationStartAt?.toIso8601String(),
      'registrationEndAt': registrationEndAt?.toIso8601String(),
      'activityStartAt': activityStartAt?.toIso8601String(),
      'activityEndAt': activityEndAt?.toIso8601String(),
      'creditHours': creditHours,
      'location': location,
      'summary': summary,
      'contactName': contactName,
      'contactPhone': contactPhone,
      'categoryName': categoryName,
      'organizerName': organizerName,
      'capacity': capacity,
      'enrolledCount': enrolledCount,
      'isRegistered': isRegistered,
      'hasCheckedIn': hasCheckedIn,
      'hasRetaken': hasRetaken,
    };
  }

  factory SecondClassroomActivity.fromStoredJson(Map<String, dynamic> json) {
    return SecondClassroomActivity(
      id: asInt(json['id']),
      title: asString(json['title'], trim: true),
      coverId: asString(json['coverId'], trim: true),
      iconId: asString(json['iconId'], trim: true),
      registrationStartAt: parseSecondClassroomDate(
        json['registrationStartAt'],
      ),
      registrationEndAt: parseSecondClassroomDate(json['registrationEndAt']),
      activityStartAt: parseSecondClassroomDate(json['activityStartAt']),
      activityEndAt: parseSecondClassroomDate(json['activityEndAt']),
      creditHours: asDouble(json['creditHours']),
      location: asString(json['location'], trim: true),
      summary: asString(json['summary'], trim: true),
      contactName: asString(json['contactName'], trim: true),
      contactPhone: asString(json['contactPhone'], trim: true),
      categoryName: asString(json['categoryName'], trim: true),
      organizerName: asString(json['organizerName'], trim: true),
      capacity: asInt(json['capacity']),
      enrolledCount: asInt(json['enrolledCount']),
      isRegistered: json['isRegistered'] == true,
      hasCheckedIn: json['hasCheckedIn'] == true,
      hasRetaken: json['hasRetaken'] == true,
    );
  }
}

/// 报名状态三态：游客/会话失效时不能把服务端的 `sfbm:false` 当成“未报名”。
enum SecondClassroomRegistrationState { registered, notRegistered, unknown }

class SecondClassroomActivityDetail {
  const SecondClassroomActivityDetail({
    required this.activity,
    required this.signUpMode,
    required this.limitedCollege,
    required this.limitedGrade,
    required this.hasCredit,
    required this.isFavorite,
    required this.isInRegistrationTime,
    this.registrationState = SecondClassroomRegistrationState.unknown,
    this.registrationStatusLabel = '',
    this.requiresRegistrationForm,
  });

  final SecondClassroomActivity activity;
  final String signUpMode;
  final String limitedCollege;
  final String limitedGrade;
  final bool hasCredit;
  final bool isFavorite;
  final bool isInRegistrationTime;

  /// 详情接口的 `extend.sfbm` / `extend.hdbm` 只有在已登录时才有意义。
  final SecondClassroomRegistrationState registrationState;

  /// 报名记录状态（如「审核通过」「待审核」）；无记录时为空。
  final String registrationStatusLabel;

  /// null 表示详情未给出字段，不能安全判断是否允许自动报名。
  final bool? requiresRegistrationForm;

  /// null means the school has not supplied enough information.
  bool? canRegister(SecondClassroomMySummary? student) {
    if (!isInRegistrationTime ||
        activity.isFull ||
        registrationState == SecondClassroomRegistrationState.registered) {
      return false;
    }
    bool? matches(String rule, String? actual, {bool grade = false}) {
      if (const [
        '',
        '不限',
        '全部',
        '全校',
        '无限制',
        '所有学院',
        '全部学院',
        '所有年级',
        '全部年级',
        '全校学生',
      ].contains(rule.trim())) {
        return true;
      }
      if (actual == null || actual.trim().isEmpty) return null;
      final parts = rule
          .trim()
          .split(RegExp(r'[,，、;；|/\s]+'))
          .where((s) => s.isNotEmpty)
          .toList();
      if (parts.isEmpty) return null;
      if (grade) {
        String year(String value) => value.replaceFirst(RegExp(r'级$'), '');
        bool valid(String value) => RegExp(r'^20\d{2}级?$').hasMatch(value);
        if (!valid(actual) || !parts.every(valid)) return null;
        return parts.map(year).contains(year(actual));
      }
      if (parts.contains(actual.trim())) return true;
      if (!actual.endsWith('学院') || !parts.every((s) => s.endsWith('学院'))) {
        return null;
      }
      return false;
    }

    final college = matches(limitedCollege, student?.collegeName);
    final grade = matches(limitedGrade, student?.grade, grade: true);
    if (college == false || grade == false) return false;
    if (college == null ||
        grade == null ||
        registrationState == SecondClassroomRegistrationState.unknown) {
      return null;
    }
    return true;
  }

  factory SecondClassroomActivityDetail.fromExtend(
    Map<String, dynamic> extend, {
    bool authenticated = false,
  }) {
    final hd = extend['hd'];
    if (hd is! Map<String, dynamic>) {
      throw const FormatException('第二课堂活动详情缺少 hd 字段');
    }
    final signUpMode = hd['bmfs'];
    final registrationRecord = _mapValue(extend['hdbm']);
    final hasRegistrationRecord =
        registrationRecord != null && registrationRecord.isNotEmpty;
    final sfbm = extend['sfbm'] == true;
    final registrationState = hasRegistrationRecord || sfbm
        ? SecondClassroomRegistrationState.registered
        : authenticated
        ? SecondClassroomRegistrationState.notRegistered
        : SecondClassroomRegistrationState.unknown;
    final activity = SecondClassroomActivity.fromDetailJson(hd).copyWith(
      enrolledCount: extend.containsKey('bmrs') ? asInt(extend['bmrs']) : null,
      isRegistered: hasRegistrationRecord || sfbm,
    );
    return SecondClassroomActivityDetail(
      activity: activity,
      signUpMode: signUpMode is Map<String, dynamic>
          ? asString(signUpMode['label'], trim: true)
          : '',
      limitedCollege: asString(hd['kcyxy'], trim: true),
      limitedGrade: asString(hd['kcynj'], trim: true),
      hasCredit: asDouble(hd['xs']) > 0,
      isFavorite: extend['sfsc'] == true,
      isInRegistrationTime: extend['inTime'] == true,
      registrationState: registrationState,
      requiresRegistrationForm: extend['sfthdmb'] is bool
          ? extend['sfthdmb'] as bool
          : null,
      registrationStatusLabel: _registrationStatusLabel(
        registrationRecord,
        fallback: sfbm ? '已报名' : '',
      ),
    );
  }
}

Map<String, dynamic>? _mapValue(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String _registrationStatusLabel(
  Map<String, dynamic>? record, {
  required String fallback,
}) {
  if (record == null) return fallback;
  final status = _mapValue(record['shzt']);
  final label = asString(status?['label'], trim: true);
  return label.isEmpty ? (fallback.isEmpty ? '已报名' : fallback) : label;
}

DateTime? parseSecondClassroomDate(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty || text == 'null') return null;
  return DateTime.tryParse(text)?.toLocal();
}

/// `POST /dekt/mobile/wdhd` 单条我的活动记录。
///
/// 服务端 `id` 为报名记录 ID，活动本体在 `hdjl` 字段内。
class SecondClassroomMyActivityRecord {
  const SecondClassroomMyActivityRecord({
    required this.recordId,
    required this.activity,
    required this.statusLabel,
    required this.hasCheckedIn,
    required this.hasCheckedOut,
    this.enrolledAt,
    this.checkedInAt,
    this.checkedOutAt,
  });

  final int recordId;
  final SecondClassroomActivity activity;
  final String statusLabel;
  final bool hasCheckedIn;
  final bool hasCheckedOut;
  final DateTime? enrolledAt;

  /// 签到 / 签退时间；服务端缺失时为 null，不影响布尔标记。
  final DateTime? checkedInAt;
  final DateTime? checkedOutAt;

  factory SecondClassroomMyActivityRecord.fromJson(Map<String, dynamic> json) {
    final hdjl = _mapValue(json['hdjl']) ?? _mapValue(json['hd']) ?? json;
    final parsedActivity = SecondClassroomActivity.fromDetailJson(hdjl);
    final shzt = _mapValue(json['shzt']);
    final statusLabel = shzt != null
        ? asString(shzt['label'], trim: true)
        : asString(json['shzt'], trim: true);
    final checkedIn = json['sfqd'] == true;
    final checkedOut = json['sfqt'] == true;
    final recordCredit = asDouble(json['xs']);
    final activity = parsedActivity.copyWith(
      isRegistered: true,
      hasCheckedIn: checkedIn,
      hasRetaken: checkedOut,
      creditHours: recordCredit > 0 ? recordCredit : parsedActivity.creditHours,
    );
    return SecondClassroomMyActivityRecord(
      recordId: asInt(json['id']),
      activity: activity,
      statusLabel: statusLabel.isEmpty ? '已报名' : statusLabel,
      hasCheckedIn: checkedIn,
      hasCheckedOut: checkedOut,
      enrolledAt: parseSecondClassroomDate(json['bmsj'] ?? json['cjsj']),
      checkedInAt: parseSecondClassroomDate(json['qdsj']),
      checkedOutAt: parseSecondClassroomDate(json['qtsj']),
    );
  }
}

/// `POST /dekt/mobile/wdhd` 的单页结果：记录列表 + 分页元信息。
///
/// 分页字段与 `mobile/search` 同构（`pageIndex` / `pageSize` / `totalPages` /
/// `count`）；部分接口把列表嵌在 `extend.list`、分页元信息仍在顶层。
class SecondClassroomMyActivitiesPage {
  const SecondClassroomMyActivitiesPage({
    required this.items,
    required this.pageIndex,
    required this.pageSize,
    required this.totalPages,
    required this.count,
  });

  final List<SecondClassroomMyActivityRecord> items;
  final int pageIndex;
  final int pageSize;
  final int totalPages;
  final int count;

  /// 是否还有后续页；分页元信息缺失（totalPages <= 0）时视为单页。
  bool get hasMore => totalPages > 0 && pageIndex < totalPages;
}

class SecondClassroomCreditCategory {
  const SecondClassroomCreditCategory({
    required this.name,
    required this.earned,
    this.requiredHours = 0,
  });

  final String name;
  final double earned;
  final double requiredHours;
}

class SecondClassroomMySummary {
  const SecondClassroomMySummary({
    required this.totalHours,
    required this.requiredHours,
    required this.categories,
    this.studentName = '',
    this.collegeName = '',
    this.grade = '',
  });

  final double totalHours;
  final double requiredHours;
  final List<SecondClassroomCreditCategory> categories;
  final String studentName;
  final String collegeName;
  final String grade;

  factory SecondClassroomMySummary.fromExtend(Map<String, dynamic> extend) {
    final xsjg = extend['xsjg'];
    final categories = <SecondClassroomCreditCategory>[];
    var totalHours = asDouble(
      extend['zjf'] ??
          extend['ljzjf'] ??
          extend['zxs'] ??
          extend['yxxs'] ??
          extend['totalXs'],
    );
    var requiredHours = asDouble(extend['yqxs'] ?? extend['zxf']);
    var studentName = '';
    var collegeName = '';

    void appendCategoryList(Object? rawList) {
      if (rawList is! List) return;
      for (final raw in rawList.whereType<Map>()) {
        final item = Map<String, dynamic>.from(raw);
        final name = asString(
          item['flmc'] ?? item['mc'] ?? item['name'],
          trim: true,
        );
        final earned = asDouble(
          item['jf'] ??
              item['yxxs'] ??
              item['xs'] ??
              item['hdxs'] ??
              item['score'],
        );
        final req = asDouble(
          item['jfxz'] ?? item['yqxs'] ?? item['zdxs'] ?? item['minXs'],
        );
        if (name.isNotEmpty) {
          categories.add(
            SecondClassroomCreditCategory(
              name: name,
              earned: earned,
              requiredHours: req,
            ),
          );
        }
      }
    }

    appendCategoryList(extend['sqbjfList']);

    final userMap = _mapValue(extend['xs']) ?? _mapValue(extend['student']);
    if (userMap != null) {
      studentName = asString(userMap['xm'] ?? userMap['name'], trim: true);
      collegeName = asString(
        userMap['xymc'] ?? userMap['xy'] ?? userMap['college'],
        trim: true,
      );
    }

    if (xsjg is List) {
      if (categories.isEmpty) {
        appendCategoryList(xsjg);
      }
      if (totalHours <= 0 && categories.isNotEmpty) {
        totalHours = categories.fold<double>(0, (sum, c) => sum + c.earned);
      }
      if (requiredHours <= 0 && categories.isNotEmpty) {
        requiredHours = categories.fold<double>(
          0,
          (sum, c) => sum + c.requiredHours,
        );
      }
    } else if (xsjg is Map) {
      final map = Map<String, dynamic>.from(xsjg);
      if (categories.isEmpty) {
        appendCategoryList(map['fljfList']);
      }
      if (totalHours <= 0) {
        totalHours = asDouble(
          map['zjf'] ?? map['ljzjf'] ?? map['zxs'] ?? map['yxxs'] ?? map['xs'],
        );
      }
      if (requiredHours <= 0) {
        requiredHours = asDouble(map['yqxs'] ?? map['zxf']);
      }
      if (studentName.isEmpty) {
        studentName = asString(map['xm'] ?? map['name'], trim: true);
      }
      if (collegeName.isEmpty) {
        collegeName = asString(map['xymc'] ?? map['xy'], trim: true);
      }
    }

    return SecondClassroomMySummary(
      totalHours: totalHours,
      requiredHours: requiredHours,
      categories: categories,
      studentName: studentName,
      collegeName: collegeName,
      grade: asString(
        userMap?['njmc'] ?? userMap?['nj'] ?? userMap?['njdm'],
        trim: true,
      ),
    );
  }
}

class SecondClassroomEnrollmentActionResult {
  const SecondClassroomEnrollmentActionResult({
    required this.success,
    required this.message,
    this.needsLogin = false,
  });

  final bool success;
  final String message;
  final bool needsLogin;
}

List<SecondClassroomFilterOption> _filterOptionsFromStoredJson(Object? value) {
  if (value is! List) return const <SecondClassroomFilterOption>[];
  return value
      .whereType<Map>()
      .map(
        (json) => SecondClassroomFilterOption.fromJson(
          Map<String, dynamic>.from(json),
        ),
      )
      .where((option) => option.value.isNotEmpty && option.text.isNotEmpty)
      .toList(growable: false);
}
