import 'package:flutter/material.dart';

enum ReadingTheme {
  oledDark(
    'OLED Tối sâu',
    Color(0xFF09090B),
    Color(0xFFF4F4F5),
    Color(0xFF18181B),
    Color(0xFF6366F1),
  ),
  warmSepia(
    'Warm Sepia',
    Color(0xFFF7F1E5),
    Color(0xFF382A1B),
    Color(0xFFECE1CF),
    Color(0xFFD97706),
  ),
  cleanLight(
    'Clean Sáng',
    Color(0xFFFFFFFF),
    Color(0xFF18181B),
    Color(0xFFF4F4F5),
    Color(0xFF4F46E5),
  );

  final String displayName;
  final Color background;
  final Color text;
  final Color cardBackground;
  final Color accent;

  const ReadingTheme(
    this.displayName,
    this.background,
    this.text,
    this.cardBackground,
    this.accent,
  );
}

enum ReadingFontFamily {
  sans('Sans-serif (Hiện đại)', null),
  serif('Serif (Truyền thống)', 'serif');

  final String displayName;
  final String? fontPackage;
  const ReadingFontFamily(this.displayName, this.fontPackage);
}

enum ReaderLayoutMode {
  flowing('Chế độ Đọc sách'),
  segmented('Chế độ Thẻ đoạn');

  final String displayName;
  const ReaderLayoutMode(this.displayName);
}

class ReadingSettings {
  final double fontSize;
  final double lineHeight;
  final ReadingTheme theme;
  final ReadingFontFamily fontFamily;
  final ReaderLayoutMode layoutMode;
  final bool autoScroll;

  const ReadingSettings({
    this.fontSize = 16.0,
    this.lineHeight = 1.7,
    this.theme = ReadingTheme.oledDark,
    this.fontFamily = ReadingFontFamily.sans,
    this.layoutMode = ReaderLayoutMode.flowing,
    this.autoScroll = true,
  });

  ReadingSettings copyWith({
    double? fontSize,
    double? lineHeight,
    ReadingTheme? theme,
    ReadingFontFamily? fontFamily,
    ReaderLayoutMode? layoutMode,
    bool? autoScroll,
  }) {
    return ReadingSettings(
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      theme: theme ?? this.theme,
      fontFamily: fontFamily ?? this.fontFamily,
      layoutMode: layoutMode ?? this.layoutMode,
      autoScroll: autoScroll ?? this.autoScroll,
    );
  }

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'theme': theme.name,
        'fontFamily': fontFamily.name,
        'layoutMode': layoutMode.name,
        'autoScroll': autoScroll,
      };

  factory ReadingSettings.fromJson(Map<String, dynamic> json) =>
      ReadingSettings(
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 16.0,
        lineHeight: (json['lineHeight'] as num?)?.toDouble() ?? 1.7,
        theme: ReadingTheme.values.firstWhere(
          (e) => e.name == json['theme'],
          orElse: () => ReadingTheme.oledDark,
        ),
        fontFamily: ReadingFontFamily.values.firstWhere(
          (e) => e.name == json['fontFamily'],
          orElse: () => ReadingFontFamily.sans,
        ),
        layoutMode: ReaderLayoutMode.values.firstWhere(
          (e) => e.name == json['layoutMode'],
          orElse: () => ReaderLayoutMode.flowing,
        ),
        autoScroll: json['autoScroll'] as bool? ?? true,
      );
}
