/// Solves YouTube `n`-parameter and `sig` challenges using an external EJS
/// JavaScript runtime (Android WebView V8 on mobile, Node in CLI tests).
abstract class YoutubeChallengeSolver {
  Future<Map<String, String>> solve({
    required String playerUrl,
    required Future<String> Function() loadPlayerJs,
    required List<Map<String, dynamic>> requests,
  });

  Future<Map<String, String>?> getPoToken(String videoId) async => null;
}
