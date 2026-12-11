import 'dart:math' as math;

import 'package:cumobile/data/models/attendance.dart';
import 'package:cumobile/data/models/timetable.dart';

/// Дата и время по Москве: расписание LMS записано в московском времени, и
/// «сейчас» для пары — тоже московское, где бы ни находился студент.
///
/// День — номер суток с 1970-01-01, время — минуты от полуночи: дни
/// складываются и сравниваются как числа, переводы часов не мешают.
class MoscowNow {
  final int day;
  final int minutes;

  const MoscowNow(this.day, this.minutes);

  // Москва живёт в UTC+3 без перевода часов.
  static const Duration _utcOffset = Duration(hours: 3);

  factory MoscowNow.at(DateTime moment) {
    final moscow = moment.toUtc().add(_utcOffset);
    return MoscowNow(_dayNumber(moscow), moscow.hour * 60 + moscow.minute);
  }

  factory MoscowNow.now() => MoscowNow.at(DateTime.now());

  /// Этот день в формате LMS (YYYY-MM-DD) — для запроса занятий дня.
  String get isoDate {
    final date = _dateOf(day);
    return '${date.year}-${_two(date.month)}-${_two(date.day)}';
  }
}

int _dayNumber(DateTime date) {
  final midnight = DateTime.utc(date.year, date.month, date.day);
  return midnight.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}

DateTime _dateOf(int day) {
  return DateTime.fromMillisecondsSinceEpoch(
    day * Duration.millisecondsPerDay,
    isUtc: true,
  );
}

int _minutesOf(String time) {
  final parts = time.split(':');
  final hour = int.tryParse(parts[0]) ?? 0;
  final minute = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
  return hour * 60 + minute;
}

int? _dayOfIsoDate(String isoDate) {
  final parts = isoDate.split('-');
  if (parts.length != 3) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return null;
  return _dayNumber(DateTime.utc(year, month, day));
}

String _two(int value) => value.toString().padLeft(2, '0');

String hhmm(int minutes) => '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';

const _monthsShort = [
  'янв.', 'февр.', 'мар.', 'апр.', 'мая', 'июн.',
  'июл.', 'авг.', 'сент.', 'окт.', 'нояб.', 'дек.',
];

/// «сегодня», «завтра» или «ср, 16 дек.».
String dayLabel(int day, MoscowNow now) {
  if (day == now.day) return 'сегодня';
  if (day == now.day + 1) return 'завтра';
  final date = _dateOf(day);
  return '${lessonWeekdayShort[date.weekday - 1]}, ${date.day} ${_monthsShort[date.month - 1]}';
}

/// Занятие серии: день и время начала и конца (минуты от полуночи Москвы).
class LessonOccurrence {
  final int day;
  final int start;
  final int end;

  const LessonOccurrence(this.day, this.start, this.end);

  @override
  bool operator ==(Object other) {
    return other is LessonOccurrence &&
        other.day == day &&
        other.start == start &&
        other.end == end;
  }

  @override
  int get hashCode => Object.hash(day, start, end);
}

/// Ближайшее занятие серии, не закончившееся к [now]: по дню недели, интервалу
/// (фаза отсчитывается от startDate) и границам семестра. null — занятия по
/// этому расписанию закончились.
LessonOccurrence? nextLessonOccurrence(
  TimetableSchedule? schedule,
  MoscowNow now,
) {
  if (schedule == null) return null;
  final weekday = lessonWeekdays[schedule.dayOfWeek.toLowerCase()];
  final firstDay = _dayOfIsoDate(schedule.startDate);
  final lastDay = _dayOfIsoDate(schedule.endDate);
  if (weekday == null || firstDay == null || lastDay == null) return null;

  final interval = math.max(1, schedule.interval);
  final start = _minutesOf(schedule.startTime);
  final end = _minutesOf(schedule.endTime);
  // Первый день серии: своя дата startDate, сдвинутая до своего дня недели.
  final first = firstDay + (weekday - _dateOf(firstDay).weekday) % 7;

  var day = math.max(first, now.day);
  // Подровнять к своему дню недели и своей неделе (раз в две недели).
  day += (weekday - _dateOf(day).weekday) % 7;
  final weeksFromFirst = (day - first) ~/ 7;
  day += (interval - weeksFromFirst % interval) % interval * 7;
  if (day == now.day && now.minutes >= end) day += 7 * interval;
  if (day > lastDay) return null;
  return LessonOccurrence(day, start, end);
}

/// Пара «сейчас» уже за столько минут до начала — успеть подключиться.
const int lessonSoonMinutes = 15;

bool isLessonLive(LessonOccurrence next, MoscowNow now) {
  return next.day == now.day &&
      next.start - lessonSoonMinutes <= now.minutes &&
      now.minutes < next.end;
}

enum LessonStatus { live, upcoming, cancelledToday, ended }

/// Группа строки расписания вместе с её ближайшим занятием.
class LessonItem {
  final TimetableRow row;
  final TimetableSlot slot;
  final bool isOwn;

  /// Ближайшее занятие; null — занятия закончились.
  final LessonOccurrence? next;

  /// Аудитория: из расписания, а у сегодняшнего семинара — фактическая.
  final String location;
  final LessonStatus status;

  /// Место в ответе LMS — им разбираем ничьи при сортировке.
  final int order;

  const LessonItem({
    required this.row,
    required this.slot,
    required this.isOwn,
    required this.next,
    required this.location,
    required this.status,
    required this.order,
  });

  String get label => '${slot.typeLabel} ${row.eventRowNumber}';
}

/// Все группы строк расписания — своя и других преподавателей — с ближайшим
/// занятием каждой, по порядку: идущие сейчас, дальше по времени.
///
/// [todaySeminars] — фактические семинары курса сегодня из LMS (в занятиях дня
/// лекций не бывает). null — не сверяли: либо сегодня семинаров нет, либо LMS
/// не ответила, и верим расписанию.
List<LessonItem> buildLessonItems({
  required List<TimetableRow> rows,
  required Map<String, List<TimetableSlot>> groups,
  required List<AttendanceEvent>? todaySeminars,
  required MoscowNow now,
}) {
  final actualById = {
    for (final event in todaySeminars ?? const <AttendanceEvent>[])
      event.eventId: event,
  };
  final items = <LessonItem>[];

  for (final row in rows) {
    // Пока варианты строки не загрузились, показываем свою группу.
    final slots = groups[row.key] ?? [if (row.slot != null) row.slot!];
    for (final slot in slots) {
      var next = nextLessonOccurrence(slot.schedule, now);
      var location = slot.location;
      var isCancelledToday = false;

      if (todaySeminars != null &&
          slot.eventType == 'seminar' &&
          next != null &&
          next.day == now.day) {
        final actual = actualById[slot.calendarEventId];
        if (actual == null) {
          isCancelledToday = true;
        } else {
          // Состоявшаяся пара идёт сегодня в своё время и в своей аудитории.
          final actualStart = _minutesOf(actual.startTime);
          final actualEnd = _minutesOf(actual.endTime);
          next = LessonOccurrence(
            now.day,
            actualStart != 0 ? actualStart : next.start,
            actualEnd != 0 ? actualEnd : next.end,
          );
          if (actual.locationTitle?.isNotEmpty ?? false) {
            location = actual.locationTitle!;
          }
        }
      }

      final LessonStatus status;
      if (isCancelledToday) {
        status = LessonStatus.cancelledToday;
      } else if (next == null) {
        status = LessonStatus.ended;
      } else {
        status = isLessonLive(next, now)
            ? LessonStatus.live
            : LessonStatus.upcoming;
      }

      items.add(
        LessonItem(
          row: row,
          slot: slot,
          isOwn: row.slot?.calendarEventId == slot.calendarEventId,
          next: next,
          location: location,
          status: status,
          order: items.length,
        ),
      );
    }
  }

  return items..sort(compareLessonItems);
}

int compareLessonItems(LessonItem a, LessonItem b) {
  // Порядок значений LessonStatus и есть порядок в списке.
  var diff = a.status.index - b.status.index;
  if (diff != 0) return diff;

  diff = (a.next?.day ?? 0) - (b.next?.day ?? 0);
  if (diff != 0) return diff;

  diff = (a.next?.start ?? 0) - (b.next?.start ?? 0);
  if (diff != 0) return diff;

  if (a.isOwn != b.isOwn) return a.isOwn ? -1 : 1;
  return a.order - b.order;
}

/// Когда паре быть: «идёт сейчас», «начнётся в 10:00», «ближайшая: завтра, 10:00».
String lessonWhenText(LessonItem item, MoscowNow now) {
  final next = item.next;
  return switch (item.status) {
    LessonStatus.cancelledToday =>
      'сегодня её нет в LMS — проверьте чат курса',
    LessonStatus.ended => 'занятия закончились',
    LessonStatus.live when now.minutes < next!.start =>
      'начнётся в ${hhmm(next.start)}',
    LessonStatus.live => 'идёт сейчас',
    LessonStatus.upcoming when next!.day == now.day =>
      'сегодня, ${hhmm(next.start)}–${hhmm(next.end)}',
    LessonStatus.upcoming =>
      'ближайшая: ${dayLabel(next!.day, now)}, ${hhmm(next.start)}',
  };
}
