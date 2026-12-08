import 'package:flutter/material.dart';

enum SleepTimerOption {
  off('Tắt hẹn giờ', null),
  mins15('15 phút', Duration(minutes: 15)),
  mins30('30 phút', Duration(minutes: 30)),
  mins45('45 phút', Duration(minutes: 45)),
  mins60('60 phút', Duration(minutes: 60)),
  endOfChapter('Hết chương hiện tại', null);

  final String label;
  final Duration? duration;
  const SleepTimerOption(this.label, this.duration);
}

class SleepTimerModal extends StatelessWidget {
  final SleepTimerOption currentOption;
  final Duration? remainingTime;
  final Function(SleepTimerOption option) onSelectOption;

  const SleepTimerModal({
    super.key,
    required this.currentOption,
    required this.remainingTime,
    required this.onSelectOption,
  });

  static Future<void> show(
    BuildContext context, {
    required SleepTimerOption currentOption,
    Duration? remainingTime,
    required Function(SleepTimerOption option) onSelectOption,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 768;

    if (isMobile) {
      return showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (ctx) => SleepTimerModal(
          currentOption: currentOption,
          remainingTime: remainingTime,
          onSelectOption: (opt) {
            Navigator.of(ctx).pop();
            onSelectOption(opt);
          },
        ),
      );
    }

    return showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: SleepTimerModal(
            currentOption: currentOption,
            remainingTime: remainingTime,
            onSelectOption: (opt) {
              Navigator.of(ctx).pop();
              onSelectOption(opt);
            },
          ),
        ),
      ),
    );
  }

  String _formatRemaining(Duration d) {
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.grey[300],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.bedtime_rounded,
                    size: 20, color: Colors.amber),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Hẹn giờ tắt sách nói',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    if (currentOption != SleepTimerOption.off)
                      Text(
                        currentOption == SleepTimerOption.endOfChapter
                            ? 'Sẽ dừng khi nghe hết chương hiện tại'
                            : 'Đang đếm ngược: ${remainingTime != null ? _formatRemaining(remainingTime!) : ""}',
                        style: const TextStyle(
                            fontSize: 12,
                            color: Colors.amber,
                            fontWeight: FontWeight.w600),
                      )
                    else
                      const Text(
                        'Tự động dừng phát sau khoảng thời gian cài đặt',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 8),

          // Timer Options
          ...SleepTimerOption.values.map((opt) {
            final isSelected = opt == currentOption;

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Material(
                color: isSelected
                    ? Colors.amber.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  leading: Icon(
                    opt == SleepTimerOption.off
                        ? Icons.timer_off_outlined
                        : opt == SleepTimerOption.endOfChapter
                            ? Icons.skip_next_rounded
                            : Icons.hourglass_bottom_rounded,
                    size: 20,
                    color: isSelected ? Colors.amber : Colors.grey,
                  ),
                  title: Text(
                    opt.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                      color: isSelected ? Colors.amber : null,
                    ),
                  ),
                  trailing: isSelected
                      ? const Icon(Icons.check_rounded,
                          size: 20, color: Colors.amber)
                      : null,
                  onTap: () => onSelectOption(opt),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
