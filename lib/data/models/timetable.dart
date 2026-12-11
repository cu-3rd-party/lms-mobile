/// Дни недели, как их называет LMS в расписании: monday … sunday —
/// номер от понедельника.
const Map<String, int> lessonWeekdays = {
  'monday': 1,
  'tuesday': 2,
  'wednesday': 3,
  'thursday': 4,
  'friday': 5,
  'saturday': 6,
  'sunday': 7,
};

/// Сокращения дней недели, с понедельника.
const List<String> lessonWeekdayShort = [
  'пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс',
];

/// Комната серии занятий в Контур.Толке. Ссылку на встречу LMS не отдаёт, но
/// комната называется по id серии без дефисов — та же формула, что в расширении.
String tolkRoomUrl(String calendarEventId) {
  return 'https://centraluniversity.ktalk.ru/${calendarEventId.replaceAll('-', '')}';
}

class TimetableHost {
  final String email;
  final String name;

  const TimetableHost({required this.email, required this.name});

  factory TimetableHost.fromJson(Map<String, dynamic> json) {
    return TimetableHost(
      email: json['email']?.toString() ?? '',
      name: (json['name']?.toString() ?? '').trim(),
    );
  }

  String get displayName => name.isNotEmpty ? name : email;
}

/// Расписание серии занятий: день недели, время и границы семестра.
/// Время в LMS записано по Москве.
class TimetableSchedule {
  final String dayOfWeek;
  final String startTime;
  final String endTime;

  /// Раз в сколько недель идёт пара.
  final int interval;
  final String startDate;
  final String endDate;

  const TimetableSchedule({
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    required this.interval,
    required this.startDate,
    required this.endDate,
  });

  factory TimetableSchedule.fromJson(Map<String, dynamic> json) {
    return TimetableSchedule(
      dayOfWeek: json['dayOfWeek']?.toString() ?? '',
      startTime: json['startTime']?.toString() ?? '',
      endTime: json['endTime']?.toString() ?? '',
      interval: (json['interval'] as num?)?.toInt() ?? 1,
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
    );
  }

  /// «сб, 13:00–14:20», у пары раз в две недели — с пометкой.
  String get label {
    final weekday = lessonWeekdays[dayOfWeek.toLowerCase()] ?? 1;
    final note = interval > 1 ? ' · раз в $interval ${_weeksWord(interval)}' : '';
    return '${lessonWeekdayShort[weekday - 1]}, $startTime–$endTime$note';
  }
}

String _weeksWord(int count) {
  final lastDigit = count % 10;
  final lastTwo = count % 100;
  if (lastDigit == 1 && lastTwo != 11) return 'неделю';
  if ([2, 3, 4].contains(lastDigit) && ![12, 13, 14].contains(lastTwo)) {
    return 'недели';
  }
  return 'недель';
}

/// Одна группа (вариант слота) строки расписания: серия занятий с её
/// расписанием, преподавателями и аудиторией. Своя группа и группы других
/// преподавателей устроены одинаково.
class TimetableSlot {
  final String calendarEventId;
  final String eventType;
  final TimetableSchedule? schedule;
  final String? locationTitle;
  final String? locationBuilding;
  final List<TimetableHost> hosts;

  const TimetableSlot({
    required this.calendarEventId,
    required this.eventType,
    required this.schedule,
    this.locationTitle,
    this.locationBuilding,
    this.hosts = const [],
  });

  factory TimetableSlot.fromJson(Map<String, dynamic> json) {
    final schedule = json['schedule'];
    final location = json['location'];
    final hosts = json['hosts'];
    return TimetableSlot(
      calendarEventId: json['calendarEventId']?.toString() ?? '',
      eventType: json['eventType']?.toString() ?? '',
      schedule: schedule is Map<String, dynamic>
          ? TimetableSchedule.fromJson(schedule)
          : null,
      locationTitle: location is Map<String, dynamic>
          ? location['title']?.toString()
          : null,
      locationBuilding: location is Map<String, dynamic>
          ? location['building']?.toString()
          : null,
      hosts: hosts is List
          ? hosts
              .whereType<Map<String, dynamic>>()
              .map(TimetableHost.fromJson)
              .toList()
          : const [],
    );
  }

  bool get hasTolkUrl => calendarEventId.isNotEmpty;

  String get tolkUrl => tolkRoomUrl(calendarEventId);

  String get typeLabel {
    return switch (eventType) {
      'lecture' => 'Лекция',
      'seminar' => 'Семинар',
      _ => eventType,
    };
  }

  /// Аудитория и корпус: «S202-2 · ЦТ».
  String get location {
    return [locationTitle, locationBuilding]
        .whereType<String>()
        .where((part) => part.isNotEmpty)
        .join(' · ');
  }

  String get hostsLabel {
    return hosts.map((h) => h.displayName).where((h) => h.isNotEmpty).join(', ');
  }
}

/// Строка расписания курса. Курс, тип занятия и номер вместе задают строку —
/// по ним LMS отдаёт все её варианты (группы).
class TimetableRow {
  final int courseId;
  final String eventType;
  final int eventRowNumber;

  /// Группа, на которую записан студент.
  final TimetableSlot? slot;

  const TimetableRow({
    required this.courseId,
    required this.eventType,
    required this.eventRowNumber,
    required this.slot,
  });

  factory TimetableRow.fromJson(Map<String, dynamic> json) {
    final event = json['calendarEvent'];
    final eventType = json['eventType']?.toString() ?? '';
    final slot = event is Map<String, dynamic>
        ? TimetableSlot.fromJson({...event, 'eventType': eventType})
        : null;
    return TimetableRow(
      courseId: 0,
      eventType: eventType,
      eventRowNumber: (json['eventRowNumber'] as num?)?.toInt() ?? 0,
      slot: slot == null || !slot.hasTolkUrl ? null : slot,
    );
  }

  String get key => '$courseId/$eventType/$eventRowNumber';
}

class TimetableCourse {
  final int courseId;
  final String courseName;
  final List<TimetableRow> eventRows;

  const TimetableCourse({
    required this.courseId,
    required this.courseName,
    required this.eventRows,
  });

  factory TimetableCourse.fromJson(Map<String, dynamic> json) {
    final courseId = (json['courseId'] as num?)?.toInt() ?? 0;
    final rows = json['eventRows'];
    return TimetableCourse(
      courseId: courseId,
      courseName: json['courseName']?.toString() ?? '',
      eventRows: rows is List
          ? rows
              .whereType<Map<String, dynamic>>()
              .map((row) {
                final parsed = TimetableRow.fromJson(row);
                return TimetableRow(
                  courseId: courseId,
                  eventType: parsed.eventType,
                  eventRowNumber: parsed.eventRowNumber,
                  slot: parsed.slot,
                );
              })
              .where((row) => row.slot != null)
              .toList()
          : const [],
    );
  }
}
