class MoodScoreService {
  MoodScoreService._();

  static const Map<String, int> moodValues = {
    'CALM': 100,
    'OKAY': 75,
    'ANXIOUS': 25,
    'SAD': 25,
    'STRESSED': 25,
  };

  static int? scoreForMood(String mood) {
    return moodValues[mood.trim().toUpperCase()];
  }

  static int? calculateDailyScore(List<String> moods) {
    final scores = moods.map(scoreForMood).whereType<int>().toList();
    if (scores.isEmpty) return null;
    final total = scores.reduce((a, b) => a + b);
    return (total / scores.length).round();
  }
}
