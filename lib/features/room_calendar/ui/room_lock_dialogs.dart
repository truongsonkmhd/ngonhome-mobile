import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/stamp_field.dart';
import '../../../core/ui/state_widgets.dart';
import '../../../core/ui/write_dialog.dart';
import '../data/room_calendar.dart';
import 'day_plan.dart';

/// Nội dung khoá phòng đang nhập, giữ lại để sửa sau khi máy chủ từ chối.
class LockDraft {
  LockDraft({this.start, this.end});

  /// Điền sẵn khoảng trống đầu tiên chưa qua trong ngày, bắt đầu không sớm hơn
  /// lúc này, làm tròn lên nửa giờ. Không còn khoảng nào thì để trống.
  factory LockDraft.suggest(RoomDay day, DateTime now) {
    const step = Duration.millisecondsPerMinute * 30;
    final soonest = DateTime.fromMillisecondsSinceEpoch(
      (now.millisecondsSinceEpoch / step).ceil() * step,
      isUtc: true,
    );
    for (final slot in day.slots.whereType<FreeSlot>()) {
      final start = slot.start.isBefore(soonest) ? soonest : slot.start;
      if (start.isBefore(slot.end)) {
        return LockDraft(start: start, end: slot.end);
      }
    }
    return LockDraft();
  }

  static const maxLength = Duration(days: 366);
  static const maxNote = 500;

  DateTime? start;
  DateTime? end;
  RoomLockKind kind = RoomLockKind.maintenance;
  String note = '';

  String? get startError => start == null ? 'Hãy chọn giờ bắt đầu' : null;

  String? endError(DateTime now) {
    final (start, end) = (this.start, this.end);
    if (end == null) return 'Hãy chọn giờ kết thúc';
    if (start != null && !end.isAfter(start)) {
      return 'Giờ kết thúc phải sau giờ bắt đầu';
    }
    if (!end.isAfter(now)) return 'Giờ kết thúc đã qua';
    return start != null && end.difference(start) > maxLength
        ? 'Mỗi lần khoá tối đa ${maxLength.inDays} ngày'
        : null;
  }

  String? get noteError => note.trim().length > maxNote
      ? 'Ghi chú dài ${note.trim().length} ký tự, tối đa $maxNote.'
      : null;
}

/// `2 ngày 3 giờ 30 phút`.
String formatLockLength(DateTime start, DateTime end) {
  final length = end.difference(start);
  return [
    if (length.inDays > 0) '${length.inDays} ngày',
    if (length.inHours % 24 > 0) '${length.inHours % 24} giờ',
    if (length.inMinutes % 60 > 0) '${length.inMinutes % 60} phút',
  ].join(' ');
}

class LockRoomDialog extends StatefulWidget {
  const LockRoomDialog({
    super.key,
    required this.room,
    required this.facilityName,
    required this.guestStillIn,
    required this.checkOuts,
    required this.draft,
    required this.now,
    required this.onEditAgain,
    required this.send,
  });

  final CalendarRoom room;
  final String facilityName;

  /// Máy chủ vẫn cho khoá vì giờ của đơn đã hết.
  final bool guestStillIn;

  /// Giờ trả của các đơn trong ngày. Lịch không có số phút dọn sau đó.
  final List<DateTime> checkOuts;

  /// Hộp ghi thẳng vào đây.
  final LockDraft draft;
  final DateTime Function() now;

  /// Bị từ chối vì nội dung: mở lại hộp với [draft] và khoá mới.
  final VoidCallback onEditAgain;
  final Future<RoomLock> Function(String idempotencyKey) send;

  @override
  State<LockRoomDialog> createState() => _LockRoomDialogState();
}

class _LockRoomDialogState extends State<LockRoomDialog> {
  late final _note = TextEditingController(text: widget.draft.note);

  /// Đã bấm gửi khi còn thiếu.
  bool _submitted = false;

  bool _validate() {
    setState(() => _submitted = true);
    final draft = widget.draft;
    return draft.startError == null &&
        draft.endError(widget.now()) == null &&
        draft.noteError == null;
  }

  /// Có thể còn nằm trong giờ dọn. Một giờ là đoán rộng, máy chủ mới biết đúng.
  bool _soonAfterCheckOut(DateTime start) => widget.checkOuts.any(
    (t) => !start.isBefore(t) && start.difference(t) < const Duration(hours: 1),
  );

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final now = widget.now();
    final LockDraft(:start, :end) = draft;
    final endError = draft.endError(now);
    final suggestedStart = start ?? now;
    return WriteDialog(
      title: 'Khoá phòng ${widget.room.code}',
      facilityName: widget.facilityName,
      submitLabel: 'Khoá phòng',
      validate: _validate,
      rejectionText: (error) => error.code == 'ROOM_LOCK_ORDER_OVERLAP'
          ? '${error.displayMessage} Máy chủ tính cả giờ dọn sau khi khách '
                'trả.'
          : null,
      rejectionAction: (error) =>
          error.status == 422 ||
              error.code == 'ROOM_LOCK_ORDER_OVERLAP' ||
              error.code == 'ROOM_LOCK_OVERLAP'
          ? (label: 'Sửa lại', run: widget.onEditAgain)
          : null,
      send: widget.send,
      content: (locked) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          StampField(
            label: 'Bắt đầu',
            value: start,
            suggested: suggestedStart,
            today: vietnamToday(now),
            error: _submitted ? draft.startError : null,
            enabled: !locked,
            onPicked: (value) => setState(() => draft.start = value),
          ),
          StampField(
            label: 'Kết thúc',
            value: end,
            suggested: suggestedStart.add(const Duration(days: 1)),
            today: vietnamToday(now),
            // Chưa chọn thì đợi bấm gửi mới nhắc
            error: _submitted || end != null ? endError : null,
            enabled: !locked,
            onPicked: (value) => setState(() => draft.end = value),
          ),
          if (start != null && _soonAfterCheckOut(start))
            const MutedText(
              'Ngay sau giờ khách trả. Máy chủ còn tính giờ dọn, có thể phải lùi '
              'giờ bắt đầu.',
            ),
          if (start != null && end != null && endError == null)
            MutedText('Khoá ${formatLockLength(start, end)}'),
          ChipGroup(
            label: 'Loại khoá',
            children: [
              for (final kind in RoomLockKind.values)
                ChoiceChip(
                  label: Text(kind.label),
                  selected: kind == draft.kind,
                  onSelected: locked
                      ? null
                      : (_) => setState(() => draft.kind = kind),
                ),
            ],
          ),
          TextField(
            controller: _note,
            enabled: !locked,
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'Ghi chú',
              helperText: draft.kind == RoomLockKind.guestHold
                  ? 'Nên ghi giữ cho đơn hay việc gì. Đừng ghi số điện thoại.'
                  : null,
              helperMaxLines: 4,
              errorText: draft.noteError,
              errorMaxLines: 4,
            ),
            onChanged: (value) => setState(() => draft.note = value),
          ),
          if (widget.guestStillIn)
            const Text(
              'Khách trước chưa trả phòng.',
              style: TextStyle(color: AppColors.warningText),
            ),
          const Text(
            'Phòng không bán được, không dời đơn vào được trong khoảng này.',
          ),
        ],
      ),
    );
  }
}

class UnlockRoomDialog extends StatelessWidget {
  const UnlockRoomDialog({
    super.key,
    required this.lock,
    required this.roomCode,
    required this.facilityName,
    required this.send,
  });

  final RoomLock lock;
  final String roomCode;
  final String facilityName;
  final Future<bool> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final note = lock.note;
    final createdBy = lock.createdBy;
    return WriteDialog(
      title: 'Mở khoá phòng $roomCode',
      facilityName: facilityName,
      submitLabel: 'Mở khoá',
      send: send,
      content: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text('Loại: ${lock.kindLabel}'),
          Text('Từ ${formatVietnamDateTime(lock.startsAt)}'),
          Text('Đến ${formatVietnamDateTime(lock.endsAt)}'),
          if (note != null && note.isNotEmpty) Text('Ghi chú: $note'),
          if (createdBy != null)
            Text('Người khoá: ${createdBy.replaceFirst('user:', '')}'),
          if (lock.kind == RoomLockKind.guestHold.wire)
            const Text(
              'Phòng đang giữ cho khách. Mở khoá là bán được cho người khác.',
              style: TextStyle(color: AppColors.warningText),
            ),
          const Text('Mở cả khoảng này. Muốn khoá lại thì phải tạo khoá mới.'),
        ],
      ),
    );
  }
}
