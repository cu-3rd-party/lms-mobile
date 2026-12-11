import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:cumobile/core/services/analytics_service.dart';
import 'package:cumobile/core/theme/app_colors.dart';
import 'package:cumobile/core/ui/app_dialogs.dart';
import 'package:cumobile/core/ui/sync_indicator.dart';
import 'package:cumobile/data/models/attendance.dart';
import 'package:cumobile/data/models/timetable.dart';
import 'package:cumobile/data/services/api_service.dart';
import 'package:cumobile/data/services/lesson_schedule.dart';

/// «Пары» курса: все группы каждой строки расписания — своя и других
/// преподавателей — с ближайшим занятием и ссылкой на комнату в Толке.
class CourseLessonsTab extends StatefulWidget {
  final int courseId;

  /// Открыт ли раздел: грузит данные и следит за временем, только пока открыт.
  final bool active;

  const CourseLessonsTab({super.key, required this.courseId, this.active = true});

  @override
  State<CourseLessonsTab> createState() => _CourseLessonsTabState();
}

class _CourseLessonsTabState extends State<CourseLessonsTab> {
  // «Идёт сейчас» живёт по часам — перерисовываем раз в минуту.
  static const Duration _tick = Duration(minutes: 1);

  List<TimetableRow> _rows = [];
  final Map<String, List<TimetableSlot>> _groups = {};

  /// Фактические семинары курса сегодня; null — не сверяли.
  List<AttendanceEvent>? _todaySeminars;
  MoscowNow _now = MoscowNow.now();
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _hasError = false;
  bool _started = false;
  int _requestId = 0;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    if (widget.active) _activate();
  }

  @override
  void didUpdateWidget(CourseLessonsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _activate();
    } else {
      _stopTicker();
    }
  }

  @override
  void dispose() {
    _stopTicker();
    super.dispose();
  }

  void _activate() {
    if (_started) {
      _syncClock();
    } else {
      _load();
    }
    _ticker ??= Timer.periodic(_tick, (_) => _syncClock());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// «Идёт сейчас» и «начнётся в» зависят от текущего времени.
  void _syncClock() {
    if (!mounted) return;
    final now = MoscowNow.now();
    if (now.day == _now.day) {
      if (now.minutes != _now.minutes) setState(() => _now = now);
      return;
    }
    // Ночь прошла: вчерашние занятия дня ничего не говорят о сегодняшних.
    _load();
  }

  Future<void> _load() async {
    _started = true;
    final requestId = ++_requestId;
    setState(() {
      _isLoading = true;
      _isRefreshing = true;
      _hasError = false;
      _todaySeminars = null;
    });

    final timetable = await apiService.fetchStudentTimetable(
      onCached: (cached) => _showTimetable(cached, requestId),
    );
    if (!mounted || requestId != _requestId) return;
    _showTimetable(timetable ?? const [], requestId);
    setState(() {
      _isLoading = false;
      _hasError = timetable == null;
    });

    await Future.wait(_rows.map((row) => _loadGroups(row, requestId)));
    if (!mounted || requestId != _requestId) return;
    await _loadTodaySeminars(requestId);
    if (!mounted || requestId != _requestId) return;
    setState(() => _isRefreshing = false);
  }

  void _showTimetable(List<TimetableCourse> courses, int requestId) {
    if (!mounted || requestId != _requestId) return;
    final rows = [
      for (final course in courses)
        if (course.courseId == widget.courseId)
          ...course.eventRows,
    ];
    // Из кеша и из сети приходит одно и то же — не перерисовываем дважды.
    if (_signature(rows) == _signature(_rows)) return;
    final keys = rows.map((row) => row.key).toSet();
    setState(() {
      _rows = rows;
      _groups.removeWhere((key, _) => !keys.contains(key));
    });
  }

  static String _signature(List<TimetableRow> rows) {
    return rows.map((row) => '${row.key}/${row.slot?.calendarEventId}').join('\n');
  }

  Future<void> _loadGroups(TimetableRow row, int requestId) async {
    final slots = await apiService.fetchTimetableVariants(
      row.courseId,
      row.eventType,
      row.eventRowNumber,
      onCached: (cached) => _showGroups(row, cached, requestId),
    );
    _showGroups(row, slots, requestId);
  }

  void _showGroups(TimetableRow row, List<TimetableSlot>? slots, int requestId) {
    if (slots == null || !mounted || requestId != _requestId) return;
    final own = row.slot;
    setState(() {
      _groups[row.key] = [
        // LMS не прислала свою группу — добавляем из расписания.
        if (own != null &&
            !slots.any((s) => s.calendarEventId == own.calendarEventId))
          own,
        ...slots,
      ];
    });
  }

  /// Сегодняшние семинары сверяем с занятиями дня: перенесённая пара идёт в
  /// другое время и аудиторию, отменённой там нет. Лекций в них не бывает.
  Future<void> _loadTodaySeminars(int requestId) async {
    final hasSeminarToday = _items.any(
      (item) => item.slot.eventType == 'seminar' && item.next?.day == _now.day,
    );
    if (!hasSeminarToday) return;

    final now = _now;
    final events = await apiService.fetchCourseEventsByDate(widget.courseId, now.isoDate);
    if (!mounted || requestId != _requestId || now.day != _now.day) return;
    // LMS не ответила — верим расписанию.
    setState(() => _todaySeminars = events);
  }

  List<LessonItem> get _items {
    return buildLessonItems(
      rows: _rows,
      groups: _groups,
      todaySeminars: _todaySeminars,
      now: _now,
    );
  }

  Future<void> _openRoom(LessonItem item) async {
    Analytics.courseLessonLinkPressed(courseId: widget.courseId, isOwn: item.isOwn);
    final uri = Uri.tryParse(item.slot.tolkUrl);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _showMessage('Не удалось открыть ссылку');
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    if (Platform.isIOS) {
      AppDialogs.message(context, message: text);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final isIos = Platform.isIOS;
    // Скрытая вкладка в IndexedStack продолжает анимировать: пока раздел
    // закрыт, индикатор загрузки не должен перерисовываться вхолостую.
    return TickerMode(
      enabled: widget.active,
      child: Stack(
        children: [
          Positioned.fill(child: _buildContent(isIos)),
          Positioned(
            top: 6,
            right: 16,
            child: SyncIndicator(visible: _isRefreshing && !_isLoading),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(bool isIos) {
    final c = AppColors.of(context);
    if (_isLoading) {
      return Center(
        child: isIos
            ? CupertinoActivityIndicator(radius: 14, color: c.accent)
            : CircularProgressIndicator(color: c.accent),
      );
    }
    if (_hasError) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Не удалось загрузить пары', style: TextStyle(color: c.textTertiary)),
            const SizedBox(height: 12),
            isIos
                ? CupertinoButton(onPressed: _load, child: const Text('Повторить'))
                : TextButton(onPressed: _load, child: const Text('Повторить')),
          ],
        ),
      );
    }

    final items = _items;
    if (items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isIos ? CupertinoIcons.calendar : Icons.event_busy,
              size: 48,
              color: c.textTertiary,
            ),
            const SizedBox(height: 16),
            Text(
              'В этом семестре у курса нет пар',
              style: TextStyle(color: c.textTertiary, fontSize: 16),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.of(context).padding.bottom),
      itemCount: items.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) return _buildHint();
        return _buildItemCard(items[index - 1], isIos);
      },
    );
  }

  Widget _buildHint() {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Text(
        'Пары всех групп курса — вашей и других преподавателей. Нажмите на пару, '
        'чтобы открыть её комнату в Толке',
        style: TextStyle(fontSize: 12, color: c.textTertiary),
      ),
    );
  }

  Widget _buildItemCard(LessonItem item, bool isIos) {
    final c = AppColors.of(context);
    final slot = item.slot;
    final live = item.status == LessonStatus.live;
    final schedule = [
      if (slot.schedule != null) slot.schedule!.label,
      if (item.location.isNotEmpty) item.location,
    ].join(' · ');

    final content = Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
              if (item.isOwn) ...[
                const SizedBox(width: 6),
                _buildBadge('ваша группа'),
              ],
            ],
          ),
          if (slot.hostsLabel.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              slot.hostsLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
          ],
          if (schedule.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              schedule,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c.textTertiary),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  lessonWhenText(item, _now),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: live ? FontWeight.w600 : FontWeight.normal,
                    color: live ? c.accent : c.textTertiary,
                  ),
                ),
              ),
              if (slot.hasTolkUrl) ...[
                const SizedBox(width: 8),
                _buildJoinButton(live),
              ],
            ],
          ),
        ],
      ),
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(12),
        border: live ? Border.all(color: c.accent.withValues(alpha: 0.6)) : null,
      ),
      child: isIos
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: slot.hasTolkUrl ? () => _openRoom(item) : null,
              child: content,
            )
          : InkWell(
              onTap: slot.hasTolkUrl ? () => _openRoom(item) : null,
              borderRadius: BorderRadius.circular(12),
              child: content,
            ),
    );
  }

  Widget _buildBadge(String text) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: c.accent)),
    );
  }

  Widget _buildJoinButton(bool live) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: live ? 0.2 : 0.1),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Platform.isIOS ? CupertinoIcons.videocam_fill : Icons.videocam,
            size: 14,
            color: c.accent,
          ),
          const SizedBox(width: 4),
          Text(
            'Подключиться',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.accent,
            ),
          ),
        ],
      ),
    );
  }
}
