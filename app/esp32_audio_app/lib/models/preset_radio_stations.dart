class PresetRadioStation {
  const PresetRadioStation({
    required this.name,
    required this.url,
    required this.category,
    required this.subtitle,
  });

  final String name;
  final String url;
  final String category;
  final String subtitle;
}

const List<String> kRadioPresetCategories = [
  'Tất cả',
  'Việt Nam',
  'Chill & Lo-Fi',
  'Jazz & Cổ điển',
  'Pop, Rock & Dance',
  'Quốc tế',
];

const List<PresetRadioStation> kPresetRadioStations = [
  // Việt Nam
  PresetRadioStation(
    name: 'VOV1 Thời sự',
    url: 'http://audio-lss.vov.vn/live/vov1.m3u8',
    category: 'Việt Nam',
    subtitle: 'Tin tức, thời sự tổng hợp · HLS',
  ),
  PresetRadioStation(
    name: 'VOV2 Văn hóa',
    url: 'http://audio-lss.vov.vn/live/vov2.m3u8',
    category: 'Việt Nam',
    subtitle: 'Văn hóa, đời sống, giáo dục · HLS',
  ),
  PresetRadioStation(
    name: 'VOV3 Âm nhạc',
    url: 'http://audio-lss.vov.vn/live/vov3.m3u8',
    category: 'Việt Nam',
    subtitle: 'Âm nhạc & giải trí · HLS',
  ),
  PresetRadioStation(
    name: 'VOV4 Dân tộc',
    url: 'http://audio-lss.vov.vn/live/vov4.m3u8',
    category: 'Việt Nam',
    subtitle: 'Phát thanh dân tộc · HLS',
  ),
  PresetRadioStation(
    name: 'VOV5 Đối ngoại',
    url: 'http://audio-lss.vov.vn/live/vov5.m3u8',
    category: 'Việt Nam',
    subtitle: 'Phát thanh đối ngoại · HLS',
  ),
  PresetRadioStation(
    name: 'VOV Giao thông Hà Nội',
    url: 'http://play.vovgiaothong.vn/live/gthn/playlist.m3u8',
    category: 'Việt Nam',
    subtitle: 'Cập nhật giao thông Thủ đô · HLS',
  ),
  PresetRadioStation(
    name: 'VOV Giao thông TP.HCM',
    url: 'http://play.vovgiaothong.vn/live/gthcm/playlist.m3u8',
    category: 'Việt Nam',
    subtitle: 'Cập nhật giao thông TP.HCM · HLS',
  ),
  PresetRadioStation(
    name: 'RFI Tiếng Việt',
    url: 'https://rfienvietnamien64k.ice.infomaniak.ch/rfienvietnamien-64.mp3',
    category: 'Việt Nam',
    subtitle: 'Đài phát thanh Pháp · MP3 64k',
  ),

  // Chill & Lo-Fi
  PresetRadioStation(
    name: 'Chill Radio',
    url: 'http://media-ice.musicradio.com/ChillMP3',
    category: 'Chill & Lo-Fi',
    subtitle: 'Nhạc nhẹ thư giãn · MP3',
  ),
  PresetRadioStation(
    name: 'ChillSynth FM',
    url: 'https://stream.nightride.fm/chillsynth.mp3',
    category: 'Chill & Lo-Fi',
    subtitle: 'Lo-Fi Synthwave, học tập & làm việc · MP3',
  ),
  PresetRadioStation(
    name: 'Nightride FM',
    url: 'https://stream.nightride.fm/nightride.mp3',
    category: 'Chill & Lo-Fi',
    subtitle: 'Synthwave & Retrowave · MP3',
  ),
  PresetRadioStation(
    name: 'Radio Paradise Mellow',
    url: 'http://stream.radioparadise.com/mellow-128',
    category: 'Chill & Lo-Fi',
    subtitle: 'Acoustic, chill mix · MP3 128k',
  ),
  PresetRadioStation(
    name: 'Smooth Radio',
    url: 'http://media-ice.musicradio.com/SmoothUKMP3',
    category: 'Chill & Lo-Fi',
    subtitle: 'Easy listening & Soul · MP3',
  ),
  PresetRadioStation(
    name: 'FIP Groove',
    url: 'https://icecast.radiofrance.fr/fipgroove-midfi.mp3',
    category: 'Chill & Lo-Fi',
    subtitle: 'Funk, Soul, R&B & Electro · MP3',
  ),

  // Jazz & Cổ điển
  PresetRadioStation(
    name: 'Radio Swiss Jazz',
    url: 'http://stream.srg-ssr.ch/m/rsj/mp3_128',
    category: 'Jazz & Cổ điển',
    subtitle: 'Jazz, Swing & Blues (không quảng cáo) · MP3',
  ),
  PresetRadioStation(
    name: 'FIP Jazz',
    url: 'https://icecast.radiofrance.fr/fipjazz-midfi.mp3',
    category: 'Jazz & Cổ điển',
    subtitle: 'Jazz chọn lọc (Radio France) · MP3',
  ),
  PresetRadioStation(
    name: 'Classic FM',
    url: 'http://media-ice.musicradio.com/ClassicFMMP3',
    category: 'Jazz & Cổ điển',
    subtitle: 'Nhạc cổ điển · MP3',
  ),
  PresetRadioStation(
    name: 'Radio Swiss Classic',
    url: 'http://stream.srg-ssr.ch/m/rsc_de/mp3_128',
    category: 'Jazz & Cổ điển',
    subtitle: 'Nhạc giao hưởng & thính phòng · MP3',
  ),
  PresetRadioStation(
    name: 'FIP Eclectic',
    url: 'https://icecast.radiofrance.fr/fip-midfi.mp3',
    category: 'Jazz & Cổ điển',
    subtitle: 'Đa thể loại tinh tế (Radio France) · MP3',
  ),

  // Pop, Rock & Dance
  PresetRadioStation(
    name: 'Radio Paradise',
    url: 'http://stream.radioparadise.com/mp3-128',
    category: 'Pop, Rock & Dance',
    subtitle: 'Indie, Rock, Eclectic · MP3 128k',
  ),
  PresetRadioStation(
    name: 'Radio Paradise Rock',
    url: 'http://stream.radioparadise.com/rock-128',
    category: 'Pop, Rock & Dance',
    subtitle: 'Classic & Modern Rock · MP3 128k',
  ),
  PresetRadioStation(
    name: 'Radio Swiss Pop',
    url: 'http://stream.srg-ssr.ch/m/rsp/mp3_128',
    category: 'Pop, Rock & Dance',
    subtitle: 'Pop quốc tế không quảng cáo · MP3',
  ),
  PresetRadioStation(
    name: 'Heart UK',
    url: 'http://media-ice.musicradio.com/HeartUKMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Pop Hits · MP3',
  ),
  PresetRadioStation(
    name: 'Capital FM',
    url: 'http://media-ice.musicradio.com/CapitalMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Top 40 & Dance · MP3',
  ),
  PresetRadioStation(
    name: 'Heart Dance',
    url: 'http://media-ice.musicradio.com/HeartDanceMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Club, Dance & EDM · MP3',
  ),
  PresetRadioStation(
    name: 'Heart 80s',
    url: 'http://media-ice.musicradio.com/Heart80sMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Nhạc bất hủ thập niên 80 · MP3',
  ),
  PresetRadioStation(
    name: 'Heart 90s',
    url: 'http://media-ice.musicradio.com/Heart90sMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Nhạc hits thập niên 90 · MP3',
  ),
  PresetRadioStation(
    name: 'Gold Radio',
    url: 'http://media-ice.musicradio.com/GoldMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Classic Oldies 60s–70s · MP3',
  ),
  PresetRadioStation(
    name: 'Radio X',
    url: 'http://media-ice.musicradio.com/RadioXUKMP3',
    category: 'Pop, Rock & Dance',
    subtitle: 'Alternative & Indie Rock · MP3',
  ),

  // Quốc tế
  PresetRadioStation(
    name: 'BBC World Service',
    url: 'http://stream.live.vc.bbcmedia.co.uk/bbc_world_service',
    category: 'Quốc tế',
    subtitle: 'Tin tức quốc tế (English) · MP3',
  ),
];
