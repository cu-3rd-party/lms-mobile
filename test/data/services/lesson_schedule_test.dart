import 'package:cumobile/core/services/demo_service.dart';
import 'package:cumobile/data/models/attendance.dart';
import 'package:cumobile/data/models/timetable.dart';
import 'package:cumobile/data/services/lesson_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

/// Московское время в заданный момент.
MoscowNow moscow(int year, int month, int day, int hour, int minute) {
  return MoscowNow.at(DateTime.utc(year, month, day, hour - 3, minute));
}

int dayOf(int year, int month, int day) {
  return DateTime.utc(year, month, day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

TimetableSlot slot(
  String id, {
  String weekday = 'saturday',
  String start = '13:00',
  String end = '14:20',
  int interval = 1,
  String startDate = '2026-09-07',
  String endDate = '2026-12-20',
  String type = 'seminar',
  String host = 'Масленников Владислав',
}) {
  return TimetableSlot(
    calendarEventId: id,
    eventType: type,
    schedule: TimetableSchedule(
      dayOfWeek: weekday,
      startTime: start,
      endTime: end,
      interval: interval,
      startDate: startDate,
      endDate: endDate,
    ),
    locationTitle: 'S202-2',
    locationBuilding: 'ЦТ',
    hosts: [TimetableHost(email: 'x@centraluniversity.ru', name: host)],
  );
}

TimetableRow row(String type, int number, TimetableSlot own) {
  return TimetableRow(
    courseId: 1127,
    eventType: type,
    eventRowNumber: number,
    slot: own,
  );
}

// Курс «Базы данных»: лекция во вторник, семинар в субботу и его варианты —
// данные из ответа LMS.
const _lectureId = '08df02ae-ee6e-298c-ee51-4e0001020af4';
const _ownSeminarId = '08df02af-4616-6a38-ee51-4e000102391f';
const _seredaId = '08df02af-0bcf-9e3d-ee51-4e0001021ec4';
const _otherMaslennikovId = '08df02af-4634-7396-ee51-4e0001023922';

final _rows = [
  row(
    'lecture',
    1,
    slot(_lectureId, weekday: 'tuesday', start: '11:30', end: '12:50', type: 'lecture'),
  ),
  row('seminar', 1, slot(_ownSeminarId)),
];

final _groups = {
  '1127/seminar/1': [
    slot(_seredaId, start: '14:30', end: '15:50', host: 'Середа Андрей'),
    slot(_otherMaslennikovId, start: '14:30', end: '15:50'),
    slot(_ownSeminarId),
  ],
};

AttendanceEvent dayEvent(String id, {String start = '13:00:00', String end = '14:20:00', String? room}) {
  return AttendanceEvent(
    eventId: id,
    isParticipant: id == _ownSeminarId,
    actualDate: '2026-12-12',
    startTime: start,
    endTime: end,
    title: 'Базы данных',
    eventType: 'seminar',
    format: 'offline',
    locationTitle: room,
  );
}

void main() {
  group('MoscowNow', () {
    test('переводит момент времени в московские дату и время', () {
      // 22:30 по Гринвичу — уже 11 декабря в Москве.
      final now = MoscowNow.at(DateTime.utc(2026, 12, 10, 22, 30));
      expect(now.day, dayOf(2026, 12, 11));
      expect(now.minutes, 90);
      expect(now.isoDate, '2026-12-11');
    });
  });

  group('nextLessonOccurrence', () {
    final weekly = slot(_ownSeminarId).schedule!;

    test('еженедельная пара: до семестра, на неделе, идёт, кончилась', () {
      expect(
        nextLessonOccurrence(weekly, moscow(2026, 9, 4, 12, 0)),
        LessonOccurrence(dayOf(2026, 9, 12), 13 * 60, 14 * 60 + 20),
      );
      expect(
        nextLessonOccurrence(weekly, moscow(2026, 12, 11, 12, 0)),
        LessonOccurrence(dayOf(2026, 12, 12), 13 * 60, 14 * 60 + 20),
      );
      expect(
        nextLessonOccurrence(weekly, moscow(2026, 12, 12, 13, 30)),
        LessonOccurrence(dayOf(2026, 12, 12), 13 * 60, 14 * 60 + 20),
      );
      // В 14:20 пара уже кончилась — ближайшая через неделю.
      expect(
        nextLessonOccurrence(weekly, moscow(2026, 12, 12, 14, 20)),
        LessonOccurrence(dayOf(2026, 12, 19), 13 * 60, 14 * 60 + 20),
      );
      expect(nextLessonOccurrence(weekly, moscow(2026, 12, 20, 23, 59)), isNull);
    });

    test('пара раз в две недели: фаза от startDate', () {
      final biweekly = slot(
        _ownSeminarId,
        weekday: 'wednesday',
        start: '13:00',
        end: '15:50',
        interval: 2,
        endDate: '2026-11-15',
      ).schedule!;
      // Среда 9 сентября, потом 23 сентября, 7 и 21 октября, 4 ноября.
      expect(
        nextLessonOccurrence(biweekly, moscow(2026, 9, 8, 12, 0)),
        LessonOccurrence(dayOf(2026, 9, 9), 13 * 60, 15 * 60 + 50),
      );
      // 16 сентября — «чужая» неделя.
      expect(
        nextLessonOccurrence(biweekly, moscow(2026, 9, 16, 12, 0)),
        LessonOccurrence(dayOf(2026, 9, 23), 13 * 60, 15 * 60 + 50),
      );
      expect(
        nextLessonOccurrence(biweekly, moscow(2026, 10, 7, 13, 30)),
        LessonOccurrence(dayOf(2026, 10, 7), 13 * 60, 15 * 60 + 50),
      );
      expect(nextLessonOccurrence(biweekly, moscow(2026, 11, 5, 12, 0)), isNull);
    });

    test('без расписания или с непонятными датами — null', () {
      final now = moscow(2026, 12, 11, 12, 0);
      expect(nextLessonOccurrence(null, now), isNull);
      expect(
        nextLessonOccurrence(
          slot(_ownSeminarId, startDate: 'вчера').schedule,
          now,
        ),
        isNull,
      );
      expect(
        nextLessonOccurrence(
          slot(_ownSeminarId, weekday: 'someday').schedule,
          now,
        ),
        isNull,
      );
    });
  });

  group('isLessonLive', () {
    final next = LessonOccurrence(dayOf(2026, 12, 12), 13 * 60, 14 * 60 + 20);

    test('за 15 минут до начала уже «сейчас», за 16 — ещё нет', () {
      expect(isLessonLive(next, moscow(2026, 12, 12, 12, 45)), isTrue);
      expect(isLessonLive(next, moscow(2026, 12, 12, 12, 44)), isFalse);
    });

    test('до конца пары включительно по минутам, в конец — уже нет', () {
      expect(isLessonLive(next, moscow(2026, 12, 12, 14, 19)), isTrue);
      expect(isLessonLive(next, moscow(2026, 12, 12, 14, 20)), isFalse);
      expect(isLessonLive(next, moscow(2026, 12, 13, 13, 30)), isFalse);
    });
  });

  group('модели расписания', () {
    test('комната в Толке — id серии без дефисов', () {
      expect(
        tolkRoomUrl('08df02af-4616-6a38-ee51-4e000102391f'),
        'https://centraluniversity.ktalk.ru/08df02af46166a38ee514e000102391f',
      );
    });

    test('вариант слота из ответа LMS', () {
      final parsed = TimetableSlot.fromJson({
        'calendarEventId': _seredaId,
        'conflicts': null,
        'eventType': 'seminar',
        'format': 'offline',
        'hosts': [
          {'email': 't.karimullin@cu.ru', 'name': null},
          {'email': 'a.sereda@centraluniversity.ru', 'name': 'Середа Андрей'},
        ],
        'location': {'building': 'ЦТ', 'id': 'f22187ea', 'title': 'S309'},
        'schedule': {
          'comment': null,
          'dayOfWeek': 'saturday',
          'endDate': '2026-12-20',
          'endTime': '15:50',
          'interval': 2,
          'startDate': '2026-09-07',
          'startTime': '14:30',
        },
      });

      expect(parsed.tolkUrl, tolkRoomUrl(_seredaId));
      expect(parsed.hasTolkUrl, isTrue);
      expect(parsed.typeLabel, 'Семинар');
      // Без имени остаётся почта.
      expect(parsed.hostsLabel, 't.karimullin@cu.ru, Середа Андрей');
      expect(parsed.location, 'S309 · ЦТ');
      expect(parsed.schedule!.label, 'сб, 14:30–15:50 · раз в 2 недели');
      expect(TimetableSlot.fromJson(const {}).hasTolkUrl, isFalse);
    });

    test('курс из ответа LMS: строки без серии занятий отбрасываются', () {
      final course = TimetableCourse.fromJson({
        'courseId': 1127,
        'courseName': 'Базы данных',
        'eventRows': [
          {
            'calendarEvent': {
              'calendarEventId': _ownSeminarId,
              'eventType': 'seminar',
              'hosts': [
                {'email': 'v.maslennikov@centraluniversity.ru', 'name': null},
              ],
              'schedule': null,
            },
            'eventRowNumber': 1,
            'eventType': 'seminar',
          },
          {'calendarEvent': null, 'eventRowNumber': 2, 'eventType': 'seminar'},
        ],
      });

      expect(course.courseId, 1127);
      expect(course.eventRows, hasLength(1));
      final only = course.eventRows.single;
      expect(only.key, '1127/seminar/1');
      expect(only.slot!.calendarEventId, _ownSeminarId);
      expect(only.slot!.typeLabel, 'Семинар');
      expect(only.slot!.hostsLabel, 'v.maslennikov@centraluniversity.ru');
    });
  });

  group('buildLessonItems', () {
    final friday = moscow(2026, 12, 11, 12, 0);

    List<String> idsOf(List<LessonItem> items) {
      return items.map((item) => item.slot.calendarEventId).toList();
    }

    test('все группы курса по времени ближайшей пары, у своей пометка', () {
      final items = buildLessonItems(
        rows: _rows,
        groups: _groups,
        todaySeminars: null,
        now: friday,
      );

      expect(idsOf(items), [
        _ownSeminarId,
        _seredaId,
        _otherMaslennikovId,
        _lectureId,
      ]);
      expect(items.map((item) => item.label), [
        'Семинар 1',
        'Семинар 1',
        'Семинар 1',
        'Лекция 1',
      ]);
      expect(items.map((item) => item.isOwn), [true, false, false, true]);
      expect(items.map((item) => item.status), everyElement(LessonStatus.upcoming));
      expect(items.first.location, 'S202-2 · ЦТ');
    });

    test('при равном времени своя группа раньше других', () {
      final items = buildLessonItems(
        rows: _rows,
        groups: {
          '1127/seminar/1': [
            slot(_seredaId, start: '13:00', end: '14:20'),
            slot(_ownSeminarId),
          ],
        },
        todaySeminars: null,
        now: friday,
      );

      expect(idsOf(items), [_ownSeminarId, _seredaId, _lectureId]);
    });

    test('пока варианты строки не загрузились, видна своя группа', () {
      final items = buildLessonItems(
        rows: _rows,
        groups: {},
        todaySeminars: null,
        now: friday,
      );

      expect(idsOf(items), [_ownSeminarId, _lectureId]);
    });

    test('идущая сейчас пара — первая, закончившиеся — в конце', () {
      const endedId = 'ended';
      final items = buildLessonItems(
        rows: _rows,
        groups: {
          '1127/seminar/1': [..._groups['1127/seminar/1']!, slot(endedId, endDate: '2026-12-01')],
        },
        todaySeminars: null,
        now: moscow(2026, 12, 12, 13, 30),
      );

      expect(idsOf(items), [
        _ownSeminarId,
        _seredaId,
        _otherMaslennikovId,
        _lectureId,
        endedId,
      ]);
      expect(items.first.status, LessonStatus.live);
      expect(items.last.status, LessonStatus.ended);
      expect(items.last.next, isNull);
    });

    test('сегодняшний семинар сверяется с занятиями дня', () {
      // Суббота, 13:40. По расписанию своя пара идёт (13:00–14:20), а семинара
      // Середы ещё нет (14:30) — занятия дня говорят обратное.
      final saturday = moscow(2026, 12, 12, 13, 40);
      final items = buildLessonItems(
        rows: _rows,
        groups: _groups,
        todaySeminars: [
          // Свою перенесли: другое время и аудитория.
          dayEvent(_ownSeminarId, start: '14:00:00', end: '15:20:00', room: 'N999'),
          dayEvent(_seredaId, start: '13:30:00', end: '14:30:00'),
          // Группы Масленникова в N319 в списке нет — сегодня её не было.
        ],
        now: saturday,
      );

      final today = dayOf(2026, 12, 12);
      expect(idsOf(items), [_seredaId, _ownSeminarId, _lectureId, _otherMaslennikovId]);

      final sereda = items[0];
      expect(sereda.status, LessonStatus.live);
      expect(sereda.next, LessonOccurrence(today, 13 * 60 + 30, 14 * 60 + 30));
      // Аудитории в занятиях дня не было — осталась из расписания.
      expect(sereda.location, 'S202-2 · ЦТ');

      final own = items[1];
      expect(own.status, LessonStatus.upcoming);
      expect(own.next, LessonOccurrence(today, 14 * 60, 15 * 60 + 20));
      expect(own.location, 'N999');

      expect(items[3].status, LessonStatus.cancelledToday);
      expect(
        lessonWhenText(items[3], saturday),
        'сегодня её нет в LMS — проверьте чат курса',
      );
    });

    test('лекции с занятиями дня не сверяются — LMS их туда не отдаёт', () {
      final items = buildLessonItems(
        rows: _rows,
        groups: _groups,
        todaySeminars: [],
        now: moscow(2026, 12, 15, 11, 40),
      );

      final lecture = items.singleWhere((item) => item.slot.calendarEventId == _lectureId);
      expect(lecture.status, LessonStatus.live);
    });

    test('занятия дня не загрузились — верим расписанию', () {
      final items = buildLessonItems(
        rows: _rows,
        groups: _groups,
        todaySeminars: null,
        now: moscow(2026, 12, 12, 13, 30),
      );

      expect(items.first.slot.calendarEventId, _ownSeminarId);
      expect(items.first.status, LessonStatus.live);
      expect(
        items.map((item) => item.status),
        everyElement(anyOf(LessonStatus.live, LessonStatus.upcoming)),
      );
    });
  });

  group('lessonWhenText', () {
    String whenFor(
      String id, {
      required MoscowNow now,
      List<AttendanceEvent>? todaySeminars,
    }) {
      final items = buildLessonItems(
        rows: _rows,
        groups: _groups,
        todaySeminars: todaySeminars,
        now: now,
      );
      return lessonWhenText(
        items.singleWhere((item) => item.slot.calendarEventId == id),
        now,
      );
    }

    test('идущая и вот-вот начинающаяся пара', () {
      expect(whenFor(_ownSeminarId, now: moscow(2026, 12, 12, 12, 50)), 'начнётся в 13:00');
      expect(whenFor(_ownSeminarId, now: moscow(2026, 12, 12, 13, 30)), 'идёт сейчас');
    });

    test('будущие: сегодня, завтра и дальше', () {
      expect(
        whenFor(_ownSeminarId, now: moscow(2026, 12, 12, 10, 0)),
        'сегодня, 13:00–14:20',
      );
      expect(
        whenFor(_ownSeminarId, now: moscow(2026, 12, 11, 12, 0)),
        'ближайшая: завтра, 13:00',
      );
      expect(
        whenFor(_lectureId, now: moscow(2026, 12, 11, 12, 0)),
        'ближайшая: вт, 15 дек., 11:30',
      );
    });

    test('семестр кончился', () {
      expect(whenFor(_ownSeminarId, now: moscow(2026, 12, 21, 12, 0)), 'занятия закончились');
    });
  });

  group('демо-расписание', () {
    test('у актуальных курсов есть строки со своей группой', () {
      final courses = demoService.demoStudentTimetable();

      expect(courses.map((course) => course.courseId), [1001, 1002, 1003, 1004]);
      for (final course in courses) {
        for (final row in course.eventRows) {
          expect(row.courseId, course.courseId);
          expect(row.slot!.hasTolkUrl, isTrue);
          expect(row.slot!.schedule, isNotNull);
        }
      }
    });

    test('варианты строки: своя группа и группы других преподавателей', () {
      final own = demoService
          .demoStudentTimetable()
          .singleWhere((course) => course.courseId == 1001)
          .eventRows
          .singleWhere((row) => row.eventType == 'seminar')
          .slot!;
      final variants = demoService.demoTimetableVariants(1001, 'seminar', 1);

      expect(variants.first.calendarEventId, own.calendarEventId);
      expect(variants, hasLength(3));
      expect(variants.map((slot) => slot.calendarEventId).toSet(), hasLength(3));
      expect(demoService.demoTimetableVariants(1001, 'seminar', 5), isEmpty);
    });
  });
}
