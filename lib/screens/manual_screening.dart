import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

// Supabase Edge Function
const String kScreeningFunctionName = 'hug-screening';

// Mood to questionnaire mapping
const Map<String, String> kMoodToQuestionnaire = {
  'Stressed': 'PSS-4',
  'Anxious': 'GAD-7',
  'Sad': 'PHQ-9',
};

class ManualScreening {
  static Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    final response = await Supabase.instance.client.functions.invoke(
      kScreeningFunctionName,
      body: body,
    );

    return Map<String, dynamic>.from(response.data as Map);
  }

  // Starts a screening and returns its screening ID.
  static Future<String?> startForMoodWithId(
    String mood, {
    String? chatSessionId,
  }) async {
    final String? code = kMoodToQuestionnaire[mood];

    if (code == null) {
      debugPrint('ManualScreening: no questionnaire for mood "$mood"');
      return null;
    }

    try {
      // 1. Get the matching questionnaire.
      final list = await _call({
        'action': 'get_questionnaires',
        'codes': [code],
      });

      final questionnaires = (list['questionnaires'] as List?) ?? [];

      if (questionnaires.isEmpty) {
        debugPrint('ManualScreening: questionnaire $code not found');
        return null;
      }

      final String questionnaireId =
          (questionnaires.first as Map)['questionnaire_id'] as String;

      // 2. Start the screening session.
      final started = await _call({
        'action': 'start_screening',
        'questionnaire_id': questionnaireId,
        'chat_session_id': chatSessionId,
      });

      if (started['error'] != null) {
        debugPrint('ManualScreening: screening could not start');
        return null;
      }

      // 3. Retrieve the screening ID.
      final screeningId = started['screening_id'];

      if (screeningId is! String || screeningId.isEmpty) {
        debugPrint('ManualScreening: screening_id not returned');
        return null;
      }

      debugPrint('ManualScreening: $code started successfully');

      return screeningId;
    } catch (e) {
      debugPrint('ManualScreening error: ${e.runtimeType}');
      return null;
    }
  }

  // Retained for compatibility with existing HUG features.
  static Future<bool> startForMood(String mood, {String? chatSessionId}) async {
    final screeningId = await startForMoodWithId(
      mood,
      chatSessionId: chatSessionId,
    );

    return screeningId != null;
  }
}
