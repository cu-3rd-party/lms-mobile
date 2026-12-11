import 'dart:convert';

import 'package:cumobile/core/services/demo_service.dart';
import 'package:cumobile/data/models/course.dart';
import 'package:cumobile/features/course/pages/course_page.dart';
import 'package:cumobile/features/course/widgets/course_lessons_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

// Каналы плагинов: аналитика (Pigeon) и открытие ссылок.
const _analyticsChannel =
    'dev.flutter.pigeon.appmetrica_plugin.AppMetricaPigeon.reportEventWithJson';
const _launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');

Course _course(int id, String name, {bool isArchived = false}) {
  return Course(
    id: id,
    name: name,
    state: isArchived ? 'archived' : 'active',
    category: 'development',
    categoryCover: '',
    isArchived: isArchived,
  );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const codec = StandardMessageCodec();
  List<Object?>? analyticsEvent;
  late List<Map<Object?, Object?>> launched;

  // Страница курса форматирует даты через intl; в приложении русскую локаль
  // подключает flutter_localizations, в тесте — только так.
  setUpAll(() => initializeDateFormatting('ru_RU'));

  setUp(() {
    demoService.enableDemo();
    analyticsEvent = null;
    launched = [];
    binding.defaultBinaryMessenger.setMockMessageHandler(
      _analyticsChannel,
      (message) async {
        analyticsEvent = codec.decodeMessage(message) as List<Object?>;
        return codec.encodeMessage(<Object?>[null]);
      },
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _launcherChannel,
      (call) async {
        launched.add((call.arguments as Map).cast<Object?, Object?>());
        return true;
      },
    );
  });

  tearDown(() {
    demoService.exitDemo();
    binding.defaultBinaryMessenger.setMockMessageHandler(_analyticsChannel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_launcherChannel, null);
  });

  Future<void> openTab(WidgetTester tester, int courseId) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CourseLessonsTab(courseId: courseId))),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('все группы курса: своя с пометкой, у каждой кнопка «Подключиться»', (
    tester,
  ) async {
    // Демо-курс 1001: лекция Иванова и семинар Петровой, к каждой — две
    // группы других преподавателей.
    await openTab(tester, 1001);

    expect(find.text('Лекция 1'), findsNWidgets(3));
    expect(find.text('Семинар 1'), findsNWidgets(3));
    expect(find.text('ваша группа'), findsNWidgets(2));
    expect(find.text('Подключиться'), findsNWidgets(6));
    expect(find.text('Иванов Дмитрий Олегович'), findsNWidgets(2));
    expect(find.text('Смирнова Мария Андреевна'), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('нажатие на пару открывает её комнату в Толке', (tester) async {
    await openTab(tester, 1001);

    // Своя группа — единственная, где есть и «Семинар 1», и пометка.
    final ownCards = find.ancestor(
      of: find.text('ваша группа'),
      matching: find.byType(InkWell),
    );
    final ownSeminar = find.descendant(
      of: ownCards,
      matching: find.text('Семинар 1'),
    );
    expect(ownSeminar, findsOneWidget);

    await tester.tap(ownSeminar);
    await tester.pump();

    expect(launched.single['url'], startsWith('https://centraluniversity.ktalk.ru/demo1001'));
    // Семинар своего расписания начинается в 12:00 — это видно в id серии.
    expect(launched.single['url'], endsWith('1200'));
    expect(analyticsEvent?[0], 'course.lesson.linkPressed');
    expect(jsonDecode(analyticsEvent![1]! as String), {
      'courseId': 1001,
      'isOwn': true,
    });

    // Смирнова ведёт только чужие группы.
    await tester.tap(find.text('Смирнова Мария Андреевна').first);
    await tester.pump();

    expect(launched, hasLength(2));
    expect(launched.last['url'], startsWith('https://centraluniversity.ktalk.ru/demo1001'));
    expect(jsonDecode(analyticsEvent![1]! as String), {
      'courseId': 1001,
      'isOwn': false,
    });

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('на узком экране с крупным шрифтом ничего не переполняется', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: const Scaffold(body: CourseLessonsTab(courseId: 1001)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('раздел «Пары» на странице курса грузится, когда его открыли', (
    tester,
  ) async {
    // Узкий экран: три сегмента переключателя должны уместиться.
    tester.view.physicalSize = const Size(320, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: CoursePage(course: _course(1001, '💻 Основы программирования'))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Курс'), findsOneWidget);
    expect(find.text('Пары'), findsOneWidget);
    expect(find.text('Видеозаписи'), findsOneWidget);
    // Пока раздел закрыт, пары не грузятся.
    expect(find.text('Подключиться'), findsNothing);

    await tester.tap(find.text('Пары'));
    await tester.pumpAndSettle();
    expect(find.text('Подключиться'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('у архивного курса раздела «Пары» нет', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: CoursePage(course: _course(1005, '📚 Введение в алгоритмы', isArchived: true))),
    );
    await tester.pumpAndSettle();

    expect(find.text('Пары'), findsNothing);
    expect(find.text('Видеозаписи'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
