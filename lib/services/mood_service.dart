// Hug - Mood Service

import 'package:supabase_flutter/supabase_flutter.dart';

class MoodCooldownException implements Exception {
  final Duration remaining;

  const MoodCooldownException(this.remaining);

  @override
  String toString() {
    if (remaining <= Duration.zero) {
      return 'Your four-hour cooldown is still active. '
          'Please try again later.';
    }

    return 'You can check in again in '
        '${MoodService.formatRemaining(remaining)}.';
  }
}

class MoodService {
  static SupabaseClient get _db => Supabase.instance.client;

  static const Duration cooldown = Duration(hours: 4);

  static const Set<String> validMoods = {
    'CALM',
    'OKAY',
    'ANXIOUS',
    'SAD',
    'STRESSED',
  };

  static bool _saving = false;

  // FORMAT REMAINING COOLDOWN

  static String formatRemaining(Duration duration) {
    final int totalMinutes = (duration.inMilliseconds / 60000).ceil();

    final int hours = totalMinutes ~/ 60;
    final int minutes = totalMinutes % 60;

    return '${hours}h ${minutes}m';
  }

  // GET REMAINING COOLDOWN

  static Future<Duration> remainingCooldown() async {
    final User? user = _db.auth.currentUser;

    if (user == null) {
      throw Exception('Not logged in');
    }

    final Map<String, dynamic>? row = await _db
        .from('mood_checkins')
        .select('created_at')
        .eq('student_id', user.id)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    if (_db.auth.currentUser?.id != user.id) {
      throw Exception('Account changed');
    }

    if (row == null) {
      return Duration.zero;
    }

    final DateTime lastCheckIn = DateTime.parse(row['created_at'] as String);

    final DateTime nextAllowed = lastCheckIn.add(cooldown);

    final Duration remaining = nextAllowed.difference(DateTime.now());

    return remaining.isNegative ? Duration.zero : remaining;
  }

  // CHECK IF STUDENT CAN CHECK IN

  static Future<bool> canCheckIn() async {
    final Duration remaining = await remainingCooldown();

    return remaining <= Duration.zero;
  }

  // SAVE CHECK-IN AND RETURN ITS ID

  static Future<String> saveCheckIn({
    required String mood,
    String? note,
  }) async {
    final User? user = _db.auth.currentUser;

    if (user == null) {
      throw Exception('Not logged in');
    }

    final String cleanMood = mood.trim().toUpperCase();

    if (!validMoods.contains(cleanMood)) {
      throw Exception('Invalid mood');
    }

    if (_saving) {
      throw Exception('Check-in already in progress');
    }

    _saving = true;

    try {
      final Duration remaining = await remainingCooldown();

      if (remaining > Duration.zero) {
        throw MoodCooldownException(remaining);
      }

      if (_db.auth.currentUser?.id != user.id) {
        throw Exception('Account changed');
      }

      final String cleanNote = (note ?? '').trim();

      final Map<String, dynamic> row = await _db
          .from('mood_checkins')
          .insert({
            'student_id': user.id,
            'mood': cleanMood,
            'note': cleanNote.isEmpty ? null : cleanNote,
          })
          .select('id')
          .single();

      if (_db.auth.currentUser?.id != user.id) {
        throw Exception('Account changed');
      }

            return row['id'] as String;
    } on PostgrestException catch (e) {
      if (e.code == 'P0001' &&
          e.message == 'Mood check-in cooldown is still active.') {
        if (_db.auth.currentUser?.id != user.id) {
          throw Exception('Account changed');
        }

        Duration? remaining;

        try {
          remaining = await remainingCooldown();
        } catch (_) {
          remaining = null;
        }

        if (_db.auth.currentUser?.id != user.id) {
          throw Exception('Account changed');
        }

        if (remaining != null && remaining > Duration.zero) {
          throw MoodCooldownException(remaining);
        }

        throw const MoodCooldownException(Duration.zero);
      }

      rethrow;
    } finally {
      _saving = false;
    }
  }

  // LINK CHECK-IN TO SCREENING SESSION

  static Future<void> linkScreening({
    required String checkInId,
    required String screeningId,
  }) async {
    final User? user = _db.auth.currentUser;

    if (user == null) {
      throw Exception('Not logged in');
    }

    await _db.rpc(
      'link_mood_screening',
      params: {'p_checkin_id': checkInId, 'p_screening_id': screeningId},
    );

    if (_db.auth.currentUser?.id != user.id) {
      throw Exception('Account changed');
    }
  }

  // GET TODAY'S LATEST MOOD

  static Future<String?> latestMoodToday() async {
    final User? user = _db.auth.currentUser;

    if (user == null) return null;

    final DateTime now = DateTime.now();

    final DateTime startOfToday = DateTime(now.year, now.month, now.day);

    final DateTime endOfToday = DateTime(now.year, now.month, now.day + 1);

    try {
      final Map<String, dynamic>? row = await _db
          .from('mood_checkins')
          .select('mood')
          .eq('student_id', user.id)
          .gte('created_at', startOfToday.toUtc().toIso8601String())
          .lt('created_at', endOfToday.toUtc().toIso8601String())
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();

      if (_db.auth.currentUser?.id != user.id) {
        return null;
      }

      if (row == null) return null;

      return row['mood'] as String?;
    } catch (_) {
      return null;
    }
  }
}
