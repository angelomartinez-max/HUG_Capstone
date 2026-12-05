import 'dart:math';
import 'dart:async';

import 'package:health/health.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../constants/colors.dart';
import '../services/health_service.dart';
import 'daily_checkin_screen.dart';
import 'notifications_screen.dart';

class DashboardScreen extends StatefulWidget {
  final String userName;

  const DashboardScreen({super.key, this.userName = ''});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  // DASHBOARD DATA

  int? wellnessScore;

  String? mood;
  String? heartRate;
  String? steps;
  String? sleep;

  List<String> todayMoods = [];

  static const Map<String, int> moodScores = {
    'CALM': 100,
    'OKAY': 75,
    'ANXIOUS': 25,
    'SAD': 25,
    'STRESSED': 25,
  };

  static const Color kBackground = Color(0xFFF4F4F4);
  static const Color kHeartCard = Color(0xFFFDDDE0);
  static const Color kStepsCard = Color(0xFFD9D2EC);
  static const Color kSleepCard = Color(0xFFF8EFD8);

  Timer? _timer;
  StreamSubscription<AuthState>? _auth;

  bool _checkInOpen = false;
  bool _refreshingVitals = false;

  int _moodRequest = 0;

  String? _accountId;
  String? _lastMoodDate;

  final _health = HealthService.instance;

  // LOGGED-IN STUDENT NAME

  String get _name {
    final meta = Supabase.instance.client.auth.currentUser?.userMetadata;

    final first = meta?['first_name'];

    if (first is String && first.trim().isNotEmpty) {
      return first.trim();
    }

    if (widget.userName.trim().isNotEmpty) {
      return widget.userName.trim();
    }

    return 'Student';
  }

  // INITIALIZATION

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _accountId = Supabase.instance.client.auth.currentUser?.id;

    _lastMoodDate = todayText();

    _loadVitals();
    loadTodayMood();

    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      _loadVitals();

      final currentDate = todayText();

      if (_lastMoodDate != currentDate) {
        _lastMoodDate = currentDate;

        if (mounted) {
          setState(() {
            todayMoods = [];
            mood = null;
            wellnessScore = null;
          });
        }

        loadTodayMood();
      }
    });

    _auth = Supabase.instance.client.auth.onAuthStateChange.listen((event) {
      if (!mounted) return;

      final id = event.session?.user.id;

      if (id != _accountId) {
        _accountId = id;
        _moodRequest++;

        setState(() {
          mood = null;
          heartRate = null;
          steps = null;
          sleep = null;
          wellnessScore = null;
          todayMoods = [];
        });

        loadTodayMood();
        _loadVitals();
      } else {
        setState(() {});
      }
    });
  }

  // CALCULATE DAILY MOOD SCORE

  int? calculateDailyMoodScore(List<String> moods) {
    final scores = moods
        .map((m) => moodScores[m.trim().toUpperCase()])
        .whereType<int>()
        .toList();

    if (scores.isEmpty) return null;

    final total = scores.fold<int>(0, (sum, score) => sum + score);

    return (total / scores.length).round();
  }

  // LOAD TODAY'S MANUAL CHECK-INS

  Future<void> loadTodayMood() async {
    final id = _accountId;
    final request = ++_moodRequest;

    if (id == null) return;

    try {
      final now = DateTime.now();

      final startOfDay = DateTime(now.year, now.month, now.day);

      final endOfDay = DateTime(now.year, now.month, now.day + 1);

      final rows = await Supabase.instance.client
          .from('mood_checkins')
          .select('mood, created_at')
          .eq('student_id', id)
          .gte('created_at', startOfDay.toUtc().toIso8601String())
          .lt('created_at', endOfDay.toUtc().toIso8601String())
          .order('created_at', ascending: true);

      final moods = rows
          .map((row) => row['mood'].toString().trim().toUpperCase())
          .where((m) => moodScores.containsKey(m))
          .toList();

      if (!mounted || id != _accountId || request != _moodRequest) {
        return;
      }

      if (todayText() != '${_months[now.month - 1]} ${now.day}, ${now.year}') {
        return;
      }

      final calculatedScore = calculateDailyMoodScore(moods);

      setState(() {
        todayMoods = moods;

        mood = moods.isEmpty ? null : moods.last;

        wellnessScore = calculatedScore;
      });

      debugPrint('Today moods: $todayMoods');

      debugPrint('Daily Mood Score: $wellnessScore');
    } catch (e) {
      debugPrint('Daily Mood Score error: $e');

      if (!mounted || id != _accountId || request != _moodRequest) {
        return;
      }

      setState(() {
        todayMoods = [];
        mood = null;
        wellnessScore = null;
      });
    }
  }

  // LOAD ACTUAL HEALTH CONNECT DATA

  Future<void> _loadVitals() async {
    if (_refreshingVitals || !mounted) return;

    _refreshingVitals = true;

    final account = _accountId;

    try {
      String? hrText;
      String? stepsText;
      String? sleepText;

      if (account != null && await _health.isConnected()) {
        // HEART RATE

        try {
          final hr = await _health.latestHeartRate();

          final value = hr?.value;

          if (value is NumericHealthValue) {
            hrText = value.numericValue.round().toString();
          }
        } catch (e) {
          debugPrint('Heart rate retrieval failed: $e');
        }

        // STEPS

        try {
          final count = await _health.todaySteps();

          if (count != null) {
            stepsText = count.toString().replaceAllMapped(
              RegExp(r'\B(?=(\d{3})+(?!\d))'),
              (_) => ',',
            );
          }
        } catch (e) {
          debugPrint('Steps retrieval failed: $e');
        }

        // SLEEP DURATION

        try {
          final duration = await _health.latestSleepDuration();

          if (duration != null) {
            final hours = duration.inHours;

            final minutes = duration.inMinutes.remainder(60);

            sleepText = '${hours}h ${minutes}m';
          }
        } catch (e) {
          debugPrint('Sleep retrieval failed: $e');
        }

        if (!await _health.isConnected()) {
          hrText = null;
          stepsText = null;
          sleepText = null;
        }
      }

      if (!mounted || account != _accountId) {
        return;
      }

      setState(() {
        heartRate = hrText;
        steps = stepsText;
        sleep = sleepText;
      });
    } catch (e) {
      debugPrint('Dashboard health refresh failed: $e');

      if (mounted && account == _accountId) {
        setState(() {
          heartRate = null;
          steps = null;
          sleep = null;
        });
      }
    } finally {
      _refreshingVitals = false;
    }
  }

  // APP LIFECYCLE

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final currentDate = todayText();

      if (_lastMoodDate != currentDate) {
        _lastMoodDate = currentDate;

        setState(() {
          todayMoods = [];
          mood = null;
          wellnessScore = null;
        });
      }

      _loadVitals();
      loadTodayMood();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _auth?.cancel();

    WidgetsBinding.instance.removeObserver(this);

    super.dispose();
  }

  // DAILY MOOD SCORE TITLE

  String wellnessTitle() {
    if (wellnessScore == null) {
      return 'Daily Mood Score\nNo Check-In Yet';
    }

    final count = todayMoods.length;

    return 'Daily Mood Score\n'
        '$count Check-In${count == 1 ? '' : 's'}';
  }

  // TODAY'S DATE

  static const List<String> _months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  String todayText() {
    final now = DateTime.now();

    return '${_months[now.month - 1]} '
        '${now.day}, ${now.year}';
  }

  // MOOD COLORS

  Color moodColor(String? m) {
    if (m == null) {
      return const Color(0xFFDADADA);
    }

    switch (m.toUpperCase()) {
      case 'CALM':
        return const Color(0xFF7CC9A0);

      case 'OKAY':
        return kStarYellow;

      case 'ANXIOUS':
        return const Color(0xFFB7A9E0);

      case 'SAD':
        return const Color(0xFF7FA8D9);

      case 'STRESSED':
        return const Color(0xFFF0443C);

      default:
        return const Color(0xFFDADADA);
    }
  }

  // MOOD DESCRIPTION

  String moodNoteFor(String? m) {
    if (m == null) {
      return 'Tap Daily Check In to log your mood';
    }

    switch (m.toUpperCase()) {
      case 'CALM':
        return 'Feeling Relaxed';

      case 'OKAY':
        return 'Feeling Fine';

      case 'ANXIOUS':
        return 'Feeling Worried';

      case 'SAD':
        return 'Feeling Down';

      case 'STRESSED':
        return 'Feeling Pressured';

      default:
        return 'Mood Not Available';
    }
  }

  // DAILY CHECK-IN

  Future<void> openCheckIn() async {
    if (_checkInOpen || _accountId == null) {
      return;
    }

    _checkInOpen = true;

    final id = _accountId;

    try {
      await showDailyCheckIn(context, wellnessScore: wellnessScore);

      if (!mounted || id != _accountId) {
        return;
      }

      // Reload all saved manual check-ins.
      // This recalculates the average and updates
      // the progress ring and mood history bars.

      await loadTodayMood();

      // Screening is handled inside
      // daily_checkin_screen.dart.
      // Do not start another screening here.
      // Manual check-in does not open PAT.
    } catch (e) {
      debugPrint('Daily check-in failed: $e');

      if (mounted && id == _accountId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to open check-in. Please retry.'),
          ),
        );
      }
    } finally {
      _checkInOpen = false;
    }
  }

  // MAIN DASHBOARD UI

  @override
  Widget build(BuildContext context) {
    return Container(
      color: kBackground,
      child: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 130),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              buildHeader(),

              const SizedBox(height: 18),

              buildCheckInCard(),

              const SizedBox(height: 14),

              buildMoodCard(),

              const SizedBox(height: 22),

              const Text(
                'Vitals',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),

              const SizedBox(height: 10),

              buildVitalsRow(),
            ],
          ),
        ),
      ),
    );
  }

  // HEADER

  Widget buildHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hello, $_name!',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),

              Text(
                todayText(),
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),

        IconButton(
          tooltip: 'Notifications',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationsScreen()),
            );
          },
          icon: const Icon(
            Icons.notifications_none,
            size: 28,
            color: Colors.black,
          ),
        ),
      ],
    );
  }

  // DAILY CHECK-IN CARD

  Widget buildCheckInCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: kCoral,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 8,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: openCheckIn,
                  child: Container(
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
                ),

                const SizedBox(height: 16),

                Text(
                  wellnessTitle(),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),

          // DYNAMIC MOOD SCORE RING
          SizedBox(
            width: 92,
            height: 92,
            child: CustomPaint(
              painter: WellnessRingPainter(
                progress: (wellnessScore ?? 0) / 100,
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      wellnessScore?.toString() ?? '--',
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
    );
  }

  // MOOD CARD

  Widget buildMoodCard() {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          // TODO: Open mood details screen.
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              SizedBox(
                width: 58,
                height: 58,
                child: CustomPaint(
                  painter: MoodFacePainter(
                    mood: mood ?? 'OKAY',
                    color: moodColor(mood),
                  ),
                ),
              ),

              const SizedBox(width: 14),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Your Mood Today',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),

                    const SizedBox(height: 2),

                    Text(
                      mood ?? 'NO CHECK-IN YET',
                      style: TextStyle(
                        fontSize: mood == null ? 16 : 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),

                    Text(
                      moodNoteFor(mood),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),

              // ACTUAL DAILY MOOD HISTORY
              buildMoodHistory(),
            ],
          ),
        ),
      ),
    );
  }

  // DYNAMIC MOOD HISTORY BARS

  Widget buildMoodHistory() {
    final visibleMoods = todayMoods.length > 6
        ? todayMoods.sublist(todayMoods.length - 6)
        : todayMoods;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(6, (index) {
        if (index >= visibleMoods.length) {
          return buildMoodBar(16, const Color(0xFFDADADA));
        }

        final selectedMood = visibleMoods[index];

        final score = moodScores[selectedMood] ?? 0;

        final height = 16.0 + (score / 100) * 24.0;

        return Tooltip(
          message:
              'Check-in ${index + 1}: '
              '$selectedMood',
          child: buildMoodBar(height, moodColor(selectedMood)),
        );
      }),
    );
  }

  Widget buildMoodBar(double height, Color color) {
    return Container(
      width: 11,
      height: height,
      margin: const EdgeInsets.only(left: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }

  // VITALS

  Widget buildVitalsRow() {
    return Row(
      children: [
        Expanded(
          child: buildVitalCard(
            title: 'Heart Rate',
            icon: Icons.favorite_border,
            iconColor: const Color(0xFFD9606A),
            value: heartRate ?? '--',
            unit: 'bpm',
            color: kHeartCard,
            onTap: () {
              // TODO: Heart Rate details.
            },
          ),
        ),

        const SizedBox(width: 10),

        Expanded(
          child: buildVitalCard(
            title: 'Steps',
            icon: Icons.directions_walk,
            iconColor: const Color(0xFF6B5B95),
            value: steps ?? '--',
            unit: 'Today',
            color: kStepsCard,
            onTap: () {
              // TODO: Steps details.
            },
          ),
        ),

        const SizedBox(width: 10),

        Expanded(
          child: buildVitalCard(
            title: 'Sleep',
            icon: Icons.nightlight_outlined,
            iconColor: const Color(0xFFB59B5E),
            value: sleep ?? '--',
            unit: 'Last night',
            color: kSleepCard,
            onTap: () {
              // TODO: Sleep details.
            },
          ),
        ),
      ],
    );
  }

  // INDIVIDUAL VITAL CARD

  Widget buildVitalCard({
    required String title,
    required IconData icon,
    required Color iconColor,
    required String value,
    required String unit,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 10, color: Colors.black54),
              ),

              const SizedBox(height: 6),

              Center(child: Icon(icon, size: 36, color: iconColor)),

              const SizedBox(height: 8),

              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
              ),

              Text(
                unit,
                style: const TextStyle(fontSize: 10, color: Colors.black54),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================
// WELLNESS RING PAINTER
// =====================================================

class WellnessRingPainter extends CustomPainter {
  final double progress;

  const WellnessRingPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    const double stroke = 10;

    final safeProgress = progress.clamp(0.0, 1.0).toDouble();

    final Rect rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );

    final Paint track = Paint()
      ..color = const Color(0xFFF2A3A6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    canvas.drawArc(rect, 0, 2 * pi, false, track);

    final Paint bar = Paint()
      ..color = kStarYellow
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    if (safeProgress > 0) {
      canvas.drawArc(rect, -pi / 2, 2 * pi * safeProgress, false, bar);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! WellnessRingPainter ||
        oldDelegate.progress != progress;
  }
}

// =====================================================
// MOOD FACE PAINTER
// =====================================================

class MoodFacePainter extends CustomPainter {
  final String mood;
  final Color color;

  const MoodFacePainter({required this.mood, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;

    final Paint face = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(w / 2, h / 2), w / 2, face);

    final Paint pen = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    switch (mood.toUpperCase()) {
      case 'CALM':
        drawCalm(canvas, w, h, pen);
        break;

      case 'OKAY':
        drawOkay(canvas, w, h, pen);
        break;

      case 'ANXIOUS':
        drawAnxious(canvas, w, h, pen);
        break;

      case 'SAD':
        drawSad(canvas, w, h, pen);
        break;

      case 'STRESSED':
        drawStressed(canvas, w, h, pen);
        break;

      default:
        drawOkay(canvas, w, h, pen);
    }
  }

  // CALM FACE

  void drawCalm(Canvas canvas, double w, double h, Paint pen) {
    final Rect leftEye = Rect.fromCenter(
      center: Offset(w * 0.33, h * 0.46),
      width: w * 0.20,
      height: h * 0.14,
    );

    final Rect rightEye = Rect.fromCenter(
      center: Offset(w * 0.67, h * 0.46),
      width: w * 0.20,
      height: h * 0.14,
    );

    canvas.drawArc(leftEye, pi, pi, false, pen);

    canvas.drawArc(rightEye, pi, pi, false, pen);

    final Rect mouth = Rect.fromCenter(
      center: Offset(w * 0.5, h * 0.62),
      width: w * 0.36,
      height: h * 0.20,
    );

    canvas.drawArc(mouth, 0, pi, false, pen);
  }

  // OKAY FACE

  void drawOkay(Canvas canvas, double w, double h, Paint pen) {
    final Paint dot = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(w * 0.33, h * 0.42), w * 0.06, dot);

    canvas.drawCircle(Offset(w * 0.67, h * 0.42), w * 0.06, dot);

    canvas.drawLine(
      Offset(w * 0.36, h * 0.66),
      Offset(w * 0.64, h * 0.66),
      pen,
    );
  }

  // ANXIOUS FACE

  void drawAnxious(Canvas canvas, double w, double h, Paint pen) {
    canvas.drawLine(
      Offset(w * 0.22, h * 0.34),
      Offset(w * 0.42, h * 0.26),
      pen,
    );

    canvas.drawLine(
      Offset(w * 0.78, h * 0.34),
      Offset(w * 0.58, h * 0.26),
      pen,
    );

    final Paint white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final Paint black = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final List<Offset> eyes = [
      Offset(w * 0.33, h * 0.48),
      Offset(w * 0.67, h * 0.48),
    ];

    for (final Offset e in eyes) {
      canvas.drawCircle(e, w * 0.09, white);

      canvas.drawCircle(e, w * 0.035, black);
    }

    canvas.drawCircle(Offset(w * 0.5, h * 0.74), w * 0.06, pen);
  }

  // SAD FACE

  void drawSad(Canvas canvas, double w, double h, Paint pen) {
    canvas.drawLine(
      Offset(w * 0.20, h * 0.38),
      Offset(w * 0.40, h * 0.30),
      pen,
    );

    canvas.drawLine(
      Offset(w * 0.80, h * 0.38),
      Offset(w * 0.60, h * 0.30),
      pen,
    );

    final Paint dot = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(w * 0.33, h * 0.48), w * 0.05, dot);

    canvas.drawCircle(Offset(w * 0.67, h * 0.48), w * 0.05, dot);

    final Paint tear = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    canvas.drawCircle(Offset(w * 0.30, h * 0.62), w * 0.035, tear);

    final Rect mouth = Rect.fromCenter(
      center: Offset(w * 0.5, h * 0.80),
      width: w * 0.30,
      height: h * 0.16,
    );

    canvas.drawArc(mouth, pi, pi, false, pen);
  }

  // STRESSED FACE

  void drawStressed(Canvas canvas, double w, double h, Paint pen) {
    canvas.drawLine(
      Offset(w * 0.20, h * 0.28),
      Offset(w * 0.44, h * 0.42),
      pen,
    );

    canvas.drawLine(
      Offset(w * 0.80, h * 0.28),
      Offset(w * 0.56, h * 0.42),
      pen,
    );

    final Paint white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final Paint black = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final List<Offset> eyes = [
      Offset(w * 0.33, h * 0.53),
      Offset(w * 0.67, h * 0.53),
    ];

    for (final Offset e in eyes) {
      canvas.drawCircle(e, w * 0.09, white);

      canvas.drawCircle(e, w * 0.045, black);
    }

    final Rect mouth = Rect.fromCenter(
      center: Offset(w * 0.5, h * 0.82),
      width: w * 0.36,
      height: h * 0.20,
    );

    canvas.drawArc(mouth, pi, pi, false, pen);
  }

  @override
  bool shouldRepaint(covariant MoodFacePainter oldDelegate) {
    return oldDelegate.mood != mood || oldDelegate.color != color;
  }
}
