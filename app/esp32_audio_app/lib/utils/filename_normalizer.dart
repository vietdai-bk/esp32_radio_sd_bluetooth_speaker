class FilenameNormalizer {
  const FilenameNormalizer._();

  static const String _vietnameseChars =
      'àáạảãâầấậẩẫăằắặẳẵ'
      'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴ'
      'èéẹẻẽêềếệểễ'
      'ÈÉẸẺẼÊỀẾỆỂỄ'
      'ìíịỉĩ'
      'ÌÍỊỈĨ'
      'òóọỏõôồốộổỗơờớợởỡ'
      'ÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠ'
      'ùúụủũưừứựửữ'
      'ÙÚỤỦŨƯỪỨỰỬỮ'
      'ỳýỵỷỹ'
      'ỲÝỴỶỸ'
      'đĐ';

  static const String _asciiReplacements =
      'aaaaaaaaaaaaaaaaa'
      'AAAAAAAAAAAAAAAAA'
      'eeeeeeeeeee'
      'EEEEEEEEEEE'
      'iiiii'
      'IIIII'
      'ooooooooooooooooo'
      'OOOOOOOOOOOOOOOOO'
      'uuuuuuuuuuu'
      'UUUUUUUUUUU'
      'yyyyy'
      'YYYYY'
      'dD';

  static String stripVietnameseDiacritics(String input) {
    final buffer = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      final idx = _vietnameseChars.indexOf(ch);
      buffer.write(idx >= 0 ? _asciiReplacements[idx] : ch);
    }
    return buffer.toString();
  }

  /// Normalizes filenames for FAT32 SD card and ST7789 ASCII font display
  /// (per Section 7.3 of the project specification).
  static String normalizeForSd(
    String rawName, {
    String defaultExtension = '.mp3',
    int maxLength = 60,
  }) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) {
      return 'track$defaultExtension';
    }

    String ext = defaultExtension;
    String base = trimmed;

    final dotIndex = trimmed.lastIndexOf('.');
    if (dotIndex > 0 && dotIndex < trimmed.length - 1) {
      final candidateExt = trimmed.substring(dotIndex).toLowerCase();
      if (candidateExt == '.mp3' ||
          candidateExt == '.aac' ||
          candidateExt == '.wav') {
        ext = candidateExt;
        base = trimmed.substring(0, dotIndex);
      }
    }

    var ascii = stripVietnameseDiacritics(base);
    ascii = ascii.replaceAll(RegExp(r'[^A-Za-z0-9\-_]+'), '_');
    ascii = ascii.replaceAll(RegExp(r'_+'), '_');
    ascii = ascii.replaceAll(RegExp(r'^_+|_+$'), '');

    if (ascii.isEmpty) {
      ascii = 'audio_track';
    }

    final maxBaseLen = (maxLength - ext.length).clamp(8, 56);
    if (ascii.length > maxBaseLen) {
      ascii = ascii.substring(0, maxBaseLen);
      ascii = ascii.replaceAll(RegExp(r'_+$'), '');
    }

    return '$ascii$ext';
  }

  static bool isSupportedAudioExtension(String fileName) {
    final lower = fileName.toLowerCase().trim();
    return lower.endsWith('.mp3') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.wav');
  }

  /// Natural filename comparison matching firmware `name_cmp` in `logic.c`:
  /// case-insensitive, compares numeric runs by value ("2.mp3" < "10.mp3").
  static int naturalCompare(String a, String b) {
    var ia = 0;
    var ib = 0;
    while (ia < a.length && ib < b.length) {
      final ca = a.codeUnitAt(ia);
      final cb = b.codeUnitAt(ib);
      if (_isDigit(ca) && _isDigit(cb)) {
        while (ia < a.length && a.codeUnitAt(ia) == 48) {
          ia++;
        }
        while (ib < b.length && b.codeUnitAt(ib) == 48) {
          ib++;
        }
        final sa = ia;
        final sb = ib;
        while (ia < a.length && _isDigit(a.codeUnitAt(ia))) {
          ia++;
        }
        while (ib < b.length && _isDigit(b.codeUnitAt(ib))) {
          ib++;
        }
        final la = ia - sa;
        final lb = ib - sb;
        if (la != lb) return la < lb ? -1 : 1;
        for (var k = 0; k < la; k++) {
          final diff = a.codeUnitAt(sa + k) - b.codeUnitAt(sb + k);
          if (diff != 0) return diff;
        }
      } else {
        final la = a[ia].toLowerCase().codeUnitAt(0);
        final lb = b[ib].toLowerCase().codeUnitAt(0);
        if (la != lb) return la - lb;
        ia++;
        ib++;
      }
    }
    if (ia < a.length || ib < b.length) {
      return (ia < a.length ? a.codeUnitAt(ia) : 0) -
          (ib < b.length ? b.codeUnitAt(ib) : 0);
    }
    return a.toLowerCase().compareTo(b.toLowerCase());
  }

  static bool _isDigit(int codeUnit) => codeUnit >= 48 && codeUnit <= 57;

  static String formatDurationSeconds(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final h = safe ~/ 3600;
    final m = (safe % 3600) ~/ 60;
    final s = safe % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024.0;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024.0;
    return '${mb.toStringAsFixed(2)} MB';
  }
}
