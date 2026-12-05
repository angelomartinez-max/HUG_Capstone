// Hug - Daily Check In popup

import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/colors.dart';
import '../services/mood_service.dart';
import 'dashboard_screen.dart' show WellnessRingPainter;
import 'manual_screening.dart';
import 'screening_screen.dart';

// Moods that require screening.

const Set<String> kScreeningMoods = {'Anxious', 'Sad', 'Stressed'};

bool _checkInFlowActive = false;

// =====================================================
// CHECK-IN RESULT MODEL
// =====================================================

class DailyCheckInResult {
  final String checkInId;
  final String mood;

  const DailyCheckInResult({required this.checkInId, required this.mood});
}

// =====================================================
// DAILY CHECK-IN FLOW
// =====================================================

Future<String?> showDailyCheckIn(
  BuildContext context, {
  required int? wellnessScore,
}) async {
  if (_checkInFlowActive) return null;

  _checkInFlowActive = true;

  final String? accountId = Supabase.instance.client.auth.currentUser?.id;

  try {
    if (accountId == null) {
      throw Exception('Not logged in');
    }

    // 1. Check four-hour cooldown.

    final Duration left = await MoodService.remainingCooldown();

    if (!context.mounted) return null;

    if (Supabase.instance.client.auth.currentUser?.id != accountId) {
      return null;
    }

    if (left > Duration.zero) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You can check in again in '
            '${MoodService.formatRemaining(left)}.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );

      return null;
    }

    // 2. Open daily check-in popup.

    final DailyCheckInResult? result = await _showCheckInDialog(
      context,
      wellnessScore: wellnessScore,
    );

    if (result == null) return null;

    final String mood = result.mood;
    final String checkInId = result.checkInId;

    if (!context.mounted) return mood;

    if (Supabase.instance.client.auth.currentUser?.id != accountId) {
      return null;
    }

    // Mood is already saved.
    // Four-hour cooldown has already started.

    // 3. Calm and Okay do not require screening.

    if (!kScreeningMoods.contains(mood)) {
      return mood;
    }

    // 4. Initialize the matching questionnaire.

    String? screeningId;

    try {
      screeningId = await ManualScreening.startForMoodWithId(mood);
    } catch (_) {
      screeningId = null;
    }

    if (!context.mounted) return mood;

    if (Supabase.instance.client.auth.currentUser?.id != accountId) {
      return null;
    }

    // 5. Handle screening initialization failure.

    if (screeningId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Your mood was saved, but the screening '
            'could not be started.',
          ),
        ),
      );

      return mood;
    }

    // 6. Link the screening to the saved check-in.

    try {
      await MoodService.linkScreening(
        checkInId: checkInId,
        screeningId: screeningId,
      );
    } catch (_) {
      if (!context.mounted) return mood;

      if (Supabase.instance.client.auth.currentUser?.id != accountId) {
        return null;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Screening started, but its check-in '
            'reference could not be saved.',
          ),
        ),
      );

      // Continue to the questionnaire even if
      // the tracking reference could not be saved.
    }

    if (!context.mounted) return mood;

    if (Supabase.instance.client.auth.currentUser?.id != accountId) {
      return null;
    }

    // 7. Open questionnaire directly.
    // No PAT or chatbot conversation.

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ScreeningScreen(screeningId: screeningId!),
      ),
    );

    // 8. Return to dashboard.

    return mood;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to complete the check-in process. '
            'Please try again.',
          ),
        ),
      );
    }

    return null;
  } finally {
    _checkInFlowActive = false;
  }
}

// =====================================================
// DAILY CHECK-IN DIALOG
// =====================================================

Future<DailyCheckInResult?> _showCheckInDialog(
  BuildContext context, {
  required int? wellnessScore,
}) {
  return showGeneralDialog<DailyCheckInResult>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Close',
    barrierColor: const Color(0x33000000),
    transitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (context, animation, secondaryAnimation) {
      return DailyCheckInPopup(wellnessScore: wellnessScore);
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOut,
      );

      return AnimatedBuilder(
        animation: curved,
        builder: (context, _) {
          return BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: 8 * curved.value,
              sigmaY: 8 * curved.value,
            ),
            child: FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
                child: child,
              ),
            ),
          );
        },
      );
    },
  );
}

// =====================================================
// DAILY CHECK-IN POPUP
// =====================================================

class DailyCheckInPopup extends StatefulWidget {
  final int? wellnessScore;

  const DailyCheckInPopup({super.key, this.wellnessScore});

  @override
  State<DailyCheckInPopup> createState() => _DailyCheckInPopupState();
}

// =====================================================
// CHECK-IN OPTION MODEL
// =====================================================

class CheckInOption {
  final String label;
  final IconData icon;

  const CheckInOption(this.label, this.icon);
}

// =====================================================
// DAILY CHECK-IN POPUP STATE
// =====================================================

class _DailyCheckInPopupState extends State<DailyCheckInPopup> {
  static const List<CheckInOption> options = [
    CheckInOption('Calm', Icons.sentiment_satisfied_alt),
    CheckInOption('Okay', Icons.sentiment_neutral),
    CheckInOption('Anxious', Icons.psychology_outlined),
    CheckInOption('Sad', Icons.sentiment_very_dissatisfied),
    CheckInOption('Stressed', Icons.sentiment_dissatisfied),
  ];

  String? selected;

  final TextEditingController noteController = TextEditingController();

  bool saving = false;

  String? errorText;

  late final String? _accountId;

  @override
  void initState() {
    super.initState();

    _accountId = Supabase.instance.client.auth.currentUser?.id;
  }

  @override
  void dispose() {
    noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !saving,
      child: Material(
        color: Colors.transparent,
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(context).viewInsets.bottom + 20,
            ),
            child: buildCard(),
          ),
        ),
      ),
    );
  }

  // ===================================================
  // POPUP CARD
  // ===================================================

  Widget buildCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: kCoral,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // DAILY CHECK-IN LABEL AND CLOSE BUTTON

          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Daily Check In',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
              ),

              const Spacer(),

              GestureDetector(
                onTap: saving ? null : () => Navigator.pop(context),
                child: const Icon(Icons.close, size: 24, color: Colors.white),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // TEXT AND MOOD SCORE RING
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'How are you\nfeeling today?',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                        color: Colors.white,
                      ),
                    ),

                    SizedBox(height: 8),

                    Text(
                      'Small check-ins help HUG '
                      'understand your patterns.',
                      style: TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 12),

              SizedBox(
                width: 92,
                height: 92,
                child: CustomPaint(
                  painter: WellnessRingPainter(
                    progress: (widget.wellnessScore ?? 0) / 100,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.wellnessScore?.toString() ?? '--',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: kStarYellow,
                          ),
                        ),

                        const Text(
                          'Mood Score',
                          style: TextStyle(fontSize: 10, color: kStarYellow),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),

          // EMOTION OPTIONS
          Row(
            children: [
              for (int i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),

                Expanded(child: buildOption(options[i])),
              ],
            ],
          ),

          const SizedBox(height: 16),

          // OPTIONAL NOTE
          buildNoteField(),

          const SizedBox(height: 12),

          // COOLDOWN INFORMATION
          const Row(
            children: [
              Icon(Icons.access_time, color: Colors.white, size: 15),

              SizedBox(width: 6),

              Expanded(
                child: Text(
                  'You can check in once every 4 hours.',
                  style: TextStyle(fontSize: 11, color: Colors.white),
                ),
              ),
            ],
          ),

          // ERROR MESSAGE
          if (errorText != null) ...[
            const SizedBox(height: 8),

            Text(
              errorText!,
              style: const TextStyle(
                fontSize: 11,
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],

          const SizedBox(height: 16),

          // SAVE BUTTON
          buildSaveButton(),
        ],
      ),
    );
  }

  // ===================================================
  // EMOTION OPTION BUTTON
  // ===================================================

  Widget buildOption(CheckInOption option) {
    final bool isSelected = selected == option.label;

    return Material(
      color: isSelected ? Colors.white : const Color(0x33FFFFFF),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: saving
            ? null
            : () {
                setState(() {
                  selected = option.label;
                  errorText = null;
                });
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              Icon(
                option.icon,
                size: 30,
                color: isSelected ? kCoral : Colors.white,
              ),

              const SizedBox(height: 6),

              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  option.label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? kCoral : Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===================================================
  // OPTIONAL NOTE FIELD
  // ===================================================

  Widget buildNoteField() {
    return TextField(
      controller: noteController,
      enabled: !saving,
      maxLength: 200,
      minLines: 1,
      maxLines: 2,
      style: const TextStyle(fontSize: 13, color: Colors.black),
      decoration: InputDecoration(
        hintText: 'Optional: what happened?',
        hintStyle: const TextStyle(fontSize: 12, color: Colors.black45),
        counterText: '',
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  // ===================================================
  // SAVE CHECK-IN TO SUPABASE
  // ===================================================

  Future<void> saveCheckIn() async {
    if (selected == null || saving) return;

    final String selectedMood = selected!;

    if (_accountId == null ||
        Supabase.instance.client.auth.currentUser?.id != _accountId) {
      setState(() {
        errorText =
            'Your account changed. Please reopen '
            'Daily Check In.';
      });

      return;
    }

    setState(() {
      saving = true;
      errorText = null;
    });

    try {
      final String checkInId = await MoodService.saveCheckIn(
        mood: selectedMood,
        note: noteController.text,
      );

      if (!mounted) return;

      setState(() {
        saving = false;
      });

      if (Supabase.instance.client.auth.currentUser?.id != _accountId) {
        Navigator.pop(context);
        return;
      }

      Navigator.pop(
        context,
        DailyCheckInResult(checkInId: checkInId, mood: selectedMood),
      );
    } on MoodCooldownException catch (e) {
      if (!mounted) return;

      setState(() {
        saving = false;
        errorText = e.toString();
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        saving = false;
        errorText = 'Could not save. Please try again.';
      });
    }
  }

  // ===================================================
  // SAVE CHECK-IN BUTTON
  // ===================================================

  Widget buildSaveButton() {
    final bool canSave = selected != null && !saving;

    return Material(
      color: canSave ? Colors.white : const Color(0x33FFFFFF),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: canSave ? saveCheckIn : null,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: Center(
            child: Text(
              saving ? 'Saving...' : 'Save Check-In',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: canSave ? kCoral : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
