import 'dart:typed_data';

class _Mp4Box {
  const _Mp4Box({
    required this.type,
    required this.start,
    required this.dataStart,
    required this.end,
  });

  final String type;
  final int start;
  final int dataStart;
  final int end;
}

class _AacConfig {
  const _AacConfig({
    required this.audioObjectType,
    required this.freqIndex,
    required this.channelConfig,
    this.trackId,
  });

  final int audioObjectType;
  final int freqIndex;
  final int channelConfig;
  final int? trackId;
}

class _StscEntry {
  const _StscEntry(this.firstChunk, this.samplesPerChunk);
  final int firstChunk;
  final int samplesPerChunk;
}

/// Pure-Dart extractor that reads raw AAC-LC frames from an MP4/M4A container
/// (standard `stbl` or fragmented DASH `moof`/`mdat`) and wraps each frame with
/// a 7-byte ADTS header so ESP32-C3's `FMT_AAC` decoder plays it directly.
class Mp4ToAdtsExtractor {
  const Mp4ToAdtsExtractor._();

  static const List<int> _sampleRates = [
    96000,
    88200,
    64000,
    48000,
    44100,
    32000,
    24000,
    22050,
    16000,
    12000,
    11025,
    8000,
    7350,
  ];

  static int freqIndexForRate(int sampleRate) {
    for (var i = 0; i < _sampleRates.length; i++) {
      if (_sampleRates[i] == sampleRate) return i;
    }
    return 4; // 44100 Hz fallback
  }

  static Uint8List buildAdtsHeader(
    int rawFrameLength,
    int audioObjectType,
    int freqIndex,
    int channelConfig,
  ) {
    final fullLen = rawFrameLength + 7;
    final profile = (audioObjectType - 1).clamp(0, 3);
    final freq = freqIndex.clamp(0, 12);
    final chan = channelConfig.clamp(1, 7);

    final h = Uint8List(7);
    h[0] = 0xFF;
    h[1] = 0xF1; // MPEG-4, Layer 0, no CRC
    h[2] = ((profile & 0x03) << 6) | ((freq & 0x0F) << 2) | ((chan >> 2) & 0x01);
    h[3] = ((chan & 0x03) << 6) | ((fullLen >> 11) & 0x03);
    h[4] = (fullLen >> 3) & 0xFF;
    h[5] = ((fullLen & 0x07) << 5) | 0x1F;
    h[6] = 0xFC;
    return h;
  }

  static Uint8List extract(Uint8List mp4Bytes) {
    if (mp4Bytes.length < 16) {
      throw const FormatException('Dữ liệu M4A/MP4 không hợp lệ.');
    }
    final data = ByteData.sublistView(mp4Bytes);
    final topBoxes = _readBoxes(mp4Bytes, data, 0, mp4Bytes.length);

    final moov = _findBox(topBoxes, 'moov');
    if (moov == null) {
      throw const FormatException('Không tìm thấy cấu trúc moov trong luồng MP4.');
    }

    _AacConfig? aacConfig;
    _Mp4Box? audioStbl;

    for (final trak in _findBoxes(mp4Bytes, data, moov, 'trak')) {
      final mdia = _findChild(mp4Bytes, data, trak, 'mdia');
      if (mdia == null) continue;
      final minf = _findChild(mp4Bytes, data, mdia, 'minf');
      if (minf == null) continue;
      final stbl = _findChild(mp4Bytes, data, minf, 'stbl');
      if (stbl == null) continue;
      final stsd = _findChild(mp4Bytes, data, stbl, 'stsd');
      if (stsd == null) continue;

      final parsed = _parseMp4aFromStsd(mp4Bytes, data, stsd);
      if (parsed != null) {
        final tkhd = _findChild(mp4Bytes, data, trak, 'tkhd');
        final trackId = tkhd != null ? _parseTrackId(data, tkhd) : null;
        aacConfig = _AacConfig(
          audioObjectType: parsed.audioObjectType,
          freqIndex: parsed.freqIndex,
          channelConfig: parsed.channelConfig,
          trackId: trackId,
        );
        audioStbl = stbl;
        break;
      }
    }

    if (aacConfig == null || audioStbl == null) {
      throw const FormatException('Luồng âm thanh không phải AAC (mp4a).');
    }

    final out = BytesBuilder(copy: false);

    // 1. Try standard MP4 sample table (stsz + stsc + stco/co64)
    final sampleSizes = _parseStsz(mp4Bytes, data, audioStbl);
    if (sampleSizes.isNotEmpty) {
      final stsc = _parseStsc(mp4Bytes, data, audioStbl);
      final chunkOffsets = _parseChunkOffsets(mp4Bytes, data, audioStbl);
      var sampleIdx = 0;

      for (var chunkIdx = 0; chunkIdx < chunkOffsets.length; chunkIdx++) {
        if (sampleIdx >= sampleSizes.length) break;
        final chunkNumber = chunkIdx + 1;
        var spc = 1;
        for (final entry in stsc) {
          if (chunkNumber >= entry.firstChunk) {
            spc = entry.samplesPerChunk;
          } else {
            break;
          }
        }
        var offset = chunkOffsets[chunkIdx];
        for (var j = 0; j < spc && sampleIdx < sampleSizes.length; j++) {
          final sz = sampleSizes[sampleIdx++];
          if (sz <= 0 || offset < 0 || offset + sz > mp4Bytes.length) {
            offset += sz;
            continue;
          }
          out.add(
            buildAdtsHeader(
              sz,
              aacConfig.audioObjectType,
              aacConfig.freqIndex,
              aacConfig.channelConfig,
            ),
          );
          out.add(mp4Bytes.sublist(offset, offset + sz));
          offset += sz;
        }
      }
    } else {
      // 2. Fragmented DASH MP4 (`moof` + `mdat`)
      for (final moof in topBoxes.where((b) => b.type == 'moof')) {
        for (final traf in _findBoxes(mp4Bytes, data, moof, 'traf')) {
          final tfhd = _findChild(mp4Bytes, data, traf, 'tfhd');
          if (tfhd == null) continue;
          final tfhdInfo = _parseTfhd(data, tfhd, moof.start);
          if (aacConfig.trackId != null &&
              tfhdInfo.trackId != aacConfig.trackId) {
            continue;
          }

          for (final trun in _findBoxes(mp4Bytes, data, traf, 'trun')) {
            final samples = _parseTrun(
              data,
              trun,
              tfhdInfo.baseDataOffset,
              tfhdInfo.defaultSampleSize,
            );
            for (final s in samples) {
              if (s.size <= 0 ||
                  s.offset < 0 ||
                  s.offset + s.size > mp4Bytes.length) {
                continue;
              }
              out.add(
                buildAdtsHeader(
                  s.size,
                  aacConfig.audioObjectType,
                  aacConfig.freqIndex,
                  aacConfig.channelConfig,
                ),
              );
              out.add(mp4Bytes.sublist(s.offset, s.offset + s.size));
            }
          }
        }
      }
    }

    final result = out.takeBytes();
    if (result.isEmpty) {
      throw const FormatException('Không tách được khung âm thanh AAC từ tệp.');
    }
    return result;
  }

  static List<_Mp4Box> _readBoxes(
    Uint8List bytes,
    ByteData data,
    int start,
    int end,
  ) {
    final boxes = <_Mp4Box>[];
    var pos = start;
    while (pos + 8 <= end) {
      var size = data.getUint32(pos);
      final type = String.fromCharCodes(bytes.sublist(pos + 4, pos + 8));
      var headerLen = 8;
      if (size == 1) {
        if (pos + 16 > end) break;
        size = data.getUint64(pos + 8);
        headerLen = 16;
      } else if (size == 0) {
        size = end - pos;
      }
      if (size < headerLen || pos + size > end) break;
      boxes.add(
        _Mp4Box(
          type: type,
          start: pos,
          dataStart: pos + headerLen,
          end: pos + size,
        ),
      );
      pos += size;
    }
    return boxes;
  }

  static _Mp4Box? _findBox(List<_Mp4Box> boxes, String type) {
    for (final b in boxes) {
      if (b.type == type) return b;
    }
    return null;
  }

  static _Mp4Box? _findChild(
    Uint8List bytes,
    ByteData data,
    _Mp4Box parent,
    String type,
  ) {
    final children = _readBoxes(bytes, data, parent.dataStart, parent.end);
    return _findBox(children, type);
  }

  static List<_Mp4Box> _findBoxes(
    Uint8List bytes,
    ByteData data,
    _Mp4Box parent,
    String type,
  ) {
    return _readBoxes(bytes, data, parent.dataStart, parent.end)
        .where((b) => b.type == type)
        .toList();
  }

  static int? _parseTrackId(ByteData data, _Mp4Box tkhd) {
    final p = tkhd.dataStart;
    if (p + 24 > tkhd.end) return null;
    final version = data.getUint8(p);
    final idOffset = version == 1 ? p + 20 : p + 12;
    if (idOffset + 4 > tkhd.end) return null;
    return data.getUint32(idOffset);
  }

  static _AacConfig? _parseMp4aFromStsd(
    Uint8List bytes,
    ByteData data,
    _Mp4Box stsd,
  ) {
    // FullBox: 4 bytes version+flags + 4 bytes entry_count
    if (stsd.dataStart + 8 > stsd.end) return null;
    final entries = _readBoxes(bytes, data, stsd.dataStart + 8, stsd.end);
    for (final entry in entries) {
      if (entry.type != 'mp4a') continue;
      // AudioSampleEntry header is 28 bytes after box header
      final p = entry.dataStart;
      if (p + 28 > entry.end) continue;
      final channelCount = data.getUint16(p + 16);
      final sampleRate = data.getUint32(p + 24) >> 16;

      var objType = 2; // AAC-LC
      var freqIdx = freqIndexForRate(sampleRate);
      var chanCfg = channelCount.clamp(1, 7);

      final subBoxes = _readBoxes(bytes, data, p + 28, entry.end);
      final esds = _findBox(subBoxes, 'esds');
      if (esds != null) {
        final asc = _parseAudioSpecificConfigFromEsds(bytes, esds);
        if (asc != null) {
          objType = asc.audioObjectType;
          freqIdx = asc.freqIndex;
          chanCfg = asc.channelConfig;
        }
      }
      return _AacConfig(
        audioObjectType: objType,
        freqIndex: freqIdx,
        channelConfig: chanCfg,
      );
    }
    return null;
  }

  static _AacConfig? _parseAudioSpecificConfigFromEsds(
    Uint8List bytes,
    _Mp4Box esds,
  ) {
    var pos = esds.dataStart + 4; // skip version+flags
    final end = esds.end;
    while (pos < end) {
      final tag = bytes[pos++];
      final lenRes = _readDescrLen(bytes, pos, end);
      if (lenRes == null) break;
      final len = lenRes.$1;
      pos = lenRes.$2;
      if (pos + len > end) break;

      if (tag == 0x03) {
        // ES_Descriptor: 2B ES_ID + 1B flags
        if (pos + 3 > end) break;
        final flags = bytes[pos + 2];
        pos += 3;
        if ((flags & 0x80) != 0) pos += 2; // dependsOn
        if ((flags & 0x40) != 0 && pos < end) pos += 1 + bytes[pos]; // URL
        if ((flags & 0x20) != 0) pos += 2; // OCR
      } else if (tag == 0x04) {
        // DecoderConfigDescriptor: 13 bytes before sub-descriptors
        if (pos + 13 > end) break;
        pos += 13;
      } else if (tag == 0x05) {
        // DecoderSpecificInfo (AudioSpecificConfig)
        if (len >= 2 && pos + 2 <= end) {
          final b0 = bytes[pos];
          final b1 = bytes[pos + 1];
          final aot = (b0 >> 3) & 0x1F;
          final freqIdx = ((b0 & 0x07) << 1) | ((b1 >> 7) & 0x01);
          final chanCfg = (b1 >> 3) & 0x0F;
          if (freqIdx < 13 && chanCfg > 0) {
            return _AacConfig(
              audioObjectType: aot == 0 ? 2 : aot,
              freqIndex: freqIdx,
              channelConfig: chanCfg,
            );
          }
        }
        break;
      } else {
        pos += len;
      }
    }
    return null;
  }

  static (int, int)? _readDescrLen(Uint8List bytes, int pos, int end) {
    var len = 0;
    for (var i = 0; i < 4; i++) {
      if (pos >= end) return null;
      final b = bytes[pos++];
      len = (len << 7) | (b & 0x7F);
      if ((b & 0x80) == 0) return (len, pos);
    }
    return (len, pos);
  }

  static List<int> _parseStsz(Uint8List bytes, ByteData data, _Mp4Box stbl) {
    final stsz = _findChild(bytes, data, stbl, 'stsz');
    if (stsz == null || stsz.dataStart + 12 > stsz.end) return const [];
    final sampleSize = data.getUint32(stsz.dataStart + 4);
    final count = data.getUint32(stsz.dataStart + 8);
    if (count == 0) return const [];
    if (sampleSize != 0) {
      return List<int>.filled(count, sampleSize);
    }
    final list = <int>[];
    var p = stsz.dataStart + 12;
    for (var i = 0; i < count && p + 4 <= stsz.end; i++, p += 4) {
      list.add(data.getUint32(p));
    }
    return list;
  }

  static List<_StscEntry> _parseStsc(
    Uint8List bytes,
    ByteData data,
    _Mp4Box stbl,
  ) {
    final stsc = _findChild(bytes, data, stbl, 'stsc');
    if (stsc == null || stsc.dataStart + 8 > stsc.end) return const [];
    final count = data.getUint32(stsc.dataStart + 4);
    final list = <_StscEntry>[];
    var p = stsc.dataStart + 8;
    for (var i = 0; i < count && p + 12 <= stsc.end; i++, p += 12) {
      list.add(_StscEntry(data.getUint32(p), data.getUint32(p + 4)));
    }
    return list;
  }

  static List<int> _parseChunkOffsets(
    Uint8List bytes,
    ByteData data,
    _Mp4Box stbl,
  ) {
    final stco = _findChild(bytes, data, stbl, 'stco');
    if (stco != null && stco.dataStart + 8 <= stco.end) {
      final count = data.getUint32(stco.dataStart + 4);
      final list = <int>[];
      var p = stco.dataStart + 8;
      for (var i = 0; i < count && p + 4 <= stco.end; i++, p += 4) {
        list.add(data.getUint32(p));
      }
      return list;
    }
    final co64 = _findChild(bytes, data, stbl, 'co64');
    if (co64 != null && co64.dataStart + 8 <= co64.end) {
      final count = data.getUint32(co64.dataStart + 4);
      final list = <int>[];
      var p = co64.dataStart + 8;
      for (var i = 0; i < count && p + 8 <= co64.end; i++, p += 8) {
        list.add(data.getUint64(p));
      }
      return list;
    }
    return const [];
  }

  static ({int trackId, int baseDataOffset, int defaultSampleSize}) _parseTfhd(
    ByteData data,
    _Mp4Box tfhd,
    int moofStart,
  ) {
    var p = tfhd.dataStart;
    final flags = data.getUint32(p) & 0x00FFFFFF;
    final trackId = data.getUint32(p + 4);
    p += 8;
    var baseOffset = moofStart;
    var defaultSize = 0;
    if ((flags & 0x000001) != 0 && p + 8 <= tfhd.end) {
      baseOffset = data.getUint64(p);
      p += 8;
    }
    if ((flags & 0x000002) != 0) p += 4;
    if ((flags & 0x000008) != 0) p += 4;
    if ((flags & 0x000010) != 0 && p + 4 <= tfhd.end) {
      defaultSize = data.getUint32(p);
      p += 4;
    }
    return (
      trackId: trackId,
      baseDataOffset: baseOffset,
      defaultSampleSize: defaultSize,
    );
  }

  static List<({int offset, int size})> _parseTrun(
    ByteData data,
    _Mp4Box trun,
    int baseDataOffset,
    int defaultSampleSize,
  ) {
    var p = trun.dataStart;
    if (p + 8 > trun.end) return const [];
    final flags = data.getUint32(p) & 0x00FFFFFF;
    final count = data.getUint32(p + 4);
    p += 8;

    var dataOffset = 0;
    if ((flags & 0x000001) != 0 && p + 4 <= trun.end) {
      dataOffset = data.getInt32(p);
      p += 4;
    }
    if ((flags & 0x000004) != 0) p += 4;

    var curOffset = baseDataOffset + dataOffset;
    final samples = <({int offset, int size})>[];
    for (var i = 0; i < count; i++) {
      if ((flags & 0x000100) != 0) p += 4;
      var sz = defaultSampleSize;
      if ((flags & 0x000200) != 0) {
        if (p + 4 > trun.end) break;
        sz = data.getUint32(p);
        p += 4;
      }
      if ((flags & 0x000400) != 0) p += 4;
      if ((flags & 0x000800) != 0) p += 4;
      samples.add((offset: curOffset, size: sz));
      curOffset += sz;
    }
    return samples;
  }
}
