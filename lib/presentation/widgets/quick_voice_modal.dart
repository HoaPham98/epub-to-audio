import 'package:flutter/material.dart';

class QuickVoiceModal extends StatefulWidget {
  final String currentVoice;
  final Function(String voice) onSelectVoice;

  const QuickVoiceModal({
    super.key,
    required this.currentVoice,
    required this.onSelectVoice,
  });

  static const List<String> availableVoices = [
    'Mai Anh',
    'Minh Quân Pro',
    'Ngọc Huyền',
    'Thùy Dung',
    'Quang Sơn',
    'Ngọc Trân',
    'Anh Khôi',
    'Trúc Ly',
    'Thiền Tâm Đức',
    'Minh Đức',
    'Phạm Tuyên',
    'Thái Sơn',
    'Xuân Vĩnh',
    'Thanh Bình',
    'Ngọc Linh',
    'Đoan Trang',
    'Thục Đoan',
    'Minh Triết',
    'Mỹ Duyên',
    'Adam bựa',
  ];

  static Future<void> show(
    BuildContext context, {
    required String currentVoice,
    required Function(String voice) onSelectVoice,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 768;

    if (isMobile) {
      return showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => FractionallySizedBox(
          heightFactor: 0.75,
          child: QuickVoiceModal(
            currentVoice: currentVoice,
            onSelectVoice: (v) {
              Navigator.of(ctx).pop();
              onSelectVoice(v);
            },
          ),
        ),
      );
    }

    return showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: QuickVoiceModal(
            currentVoice: currentVoice,
            onSelectVoice: (v) {
              Navigator.of(ctx).pop();
              onSelectVoice(v);
            },
          ),
        ),
      ),
    );
  }

  @override
  State<QuickVoiceModal> createState() => _QuickVoiceModalState();
}

class _QuickVoiceModalState extends State<QuickVoiceModal> {
  String _searchQuery = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final filtered = QuickVoiceModal.availableVoices.where((v) {
      if (_searchQuery.trim().isEmpty) return true;
      return v.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.indigo.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.record_voice_over_rounded,
                        size: 20,
                        color: Colors.indigo,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Chọn giọng đọc AI',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Giọng hiện tại: ${widget.currentVoice.isNotEmpty ? widget.currentVoice : "Chưa chọn"}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.indigo,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  tooltip: 'Đóng',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Search
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Tìm kiếm tên giọng đọc...',
                hintStyle: const TextStyle(fontSize: 13),
                prefixIcon: const Icon(Icons.search, size: 16),
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                filled: true,
                fillColor: isDark
                    ? const Color(0xFF27272A).withValues(alpha: 0.5)
                    : const Color(0xFFF4F4F5),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
              ),
              style: const TextStyle(fontSize: 13),
              onChanged: (val) => setState(() => _searchQuery = val),
            ),
          ),

          // Voices List
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              itemCount: filtered.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, idx) {
                final voice = filtered[idx];
                final isSelected = voice.toLowerCase() ==
                    widget.currentVoice.trim().toLowerCase();

                return Material(
                  color: isSelected
                      ? Colors.indigo.withValues(alpha: 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    leading: Icon(
                      Icons.mic_none_rounded,
                      size: 18,
                      color: isSelected ? Colors.indigo : Colors.grey,
                    ),
                    title: Text(
                      voice,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.normal,
                        color: isSelected ? Colors.indigo : null,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check_rounded,
                            size: 18, color: Colors.indigo)
                        : null,
                    onTap: () => widget.onSelectVoice(voice),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
