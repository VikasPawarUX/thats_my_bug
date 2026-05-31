import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_svg/flutter_svg.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const ThatsMyBugApp());
}

class ThatsMyBugApp extends StatelessWidget {
  const ThatsMyBugApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: "That's My Bug!",
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF29B5F7)),
        fontFamily: 'LilitaOne',
        useMaterial3: true,
      ),
      home: const GameHost(),
    );
  }
}

enum AppScreen { splash, home, gameplay, gameOver }

enum CreatureState { idle, focus, tongue, recoil, catchSuccess, licking, upset }

enum FlyingKind { normal, fat, small, bee }

enum FlyingResolution { none, eaten, escaped, stung }

enum EyeBehavior { tracking, front, glance, blink }

class GameHost extends StatefulWidget {
  const GameHost({super.key});

  @override
  State<GameHost> createState() => _GameHostState();
}

class _GameHostState extends State<GameHost>
    with SingleTickerProviderStateMixin {
  static const Color backgroundColor = Color(0xFF29B5F7);
  static const Size portraitReference = Size(640, 1136);
  static const Size landscapeReference = Size(1136, 640);
  static const double maxGameplayScale = 1.22;
  static const double tongueFps = 63;
  static const double recoilDuration = 0.28;
  static const double tongueLeanY = 2;

  final math.Random _random = math.Random();
  final _AssetBank _assets = _AssetBank();

  late final Ticker _ticker;
  Timer? _splashTimer;
  Duration _lastTick = Duration.zero;
  AppScreen _screen = AppScreen.splash;
  CreatureState _creatureState = CreatureState.idle;
  FlyingObject? _target;
  int _score = 0;
  double _stateTime = 0;
  double _elapsed = 0;
  double _idleAnimTime = 0;
  double _idleSpeed = 1;
  double _idlePauseTime = 0;
  double _nextIdlePauseDelay = 1.8;
  double _nextIdleLickDelay = 4.0;
  double _spawnDelay = 0;
  Offset _smoothedLook = Offset.zero;
  Offset _glanceLook = Offset.zero;
  Offset _lockedAttackLook = Offset.zero;
  EyeBehavior _eyeBehavior = EyeBehavior.tracking;
  double _eyeBehaviorTime = 0;
  double _eyeBehaviorDuration = 0;
  double _nextEyeBehaviorDelay = 2.4;
  bool _tongueCaughtBug = false;
  bool _lickQueuedFromTaps = false;
  int _tapsUntilLick = 3;
  bool _tapLocked = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    _loadAssets();
    _splashTimer = Timer(const Duration(milliseconds: 1050), () {
      if (mounted && _screen == AppScreen.splash) {
        setState(() => _screen = AppScreen.home);
      }
    });
  }

  Future<void> _loadAssets() async {
    await _assets.load();
    if (mounted) {
      setState(() => _loaded = true);
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final double dt = _lastTick == Duration.zero
        ? 0
        : (elapsed - _lastTick).inMicroseconds / Duration.microsecondsPerSecond;
    _lastTick = elapsed;
    if (!_loaded || dt <= 0) {
      return;
    }

    setState(() {
      final double frameDt = dt.clamp(0, 1 / 20);
      _elapsed += frameDt;
      _stateTime += frameDt;
      _updateIdleAnimation(frameDt);
      _updateEyeBehavior(frameDt);
      _updateSmoothedLook(frameDt);

      if (_screen != AppScreen.gameplay) {
        return;
      }

      _updateTarget(frameDt);
      _updateCreatureState();
      _maybeStartIdleLick(frameDt);
      _maybeSpawnTarget(frameDt);
    });
  }

  void _updateIdleAnimation(double dt) {
    if (_creatureState != CreatureState.idle) {
      _idlePauseTime = 0;
      return;
    }

    if (_idlePauseTime > 0) {
      _idlePauseTime = math.max(0, _idlePauseTime - dt);
      return;
    }

    _idleAnimTime += dt * _idleSpeed;
    _nextIdlePauseDelay -= dt;
    if (_nextIdlePauseDelay <= 0) {
      _idlePauseTime = 0.3 + _random.nextDouble() * 0.9;
      _nextIdlePauseDelay = 1.6 + _random.nextDouble() * 3.2;
      _idleSpeed = 0.9 + _random.nextDouble() * 0.2;
    }
  }

  void _updateEyeBehavior(double dt) {
    if (_creatureState == CreatureState.focus ||
        _creatureState == CreatureState.tongue) {
      _eyeBehavior = EyeBehavior.tracking;
      _eyeBehaviorTime = 0;
      _nextEyeBehaviorDelay = 1.6;
      return;
    }

    _eyeBehaviorTime += dt;
    switch (_eyeBehavior) {
      case EyeBehavior.blink:
        if (_eyeBehaviorTime >= _eyeBehaviorDuration) {
          _returnEyesToTracking();
        }
      case EyeBehavior.front:
        if (_eyeBehaviorTime >= _eyeBehaviorDuration) {
          _returnEyesToTracking();
        }
      case EyeBehavior.glance:
        if (_eyeBehaviorTime >= _eyeBehaviorDuration) {
          _returnEyesToTracking();
        }
      case EyeBehavior.tracking:
        _nextEyeBehaviorDelay -= dt;
        if (_nextEyeBehaviorDelay <= 0) {
          _startRandomEyeBehavior();
        }
    }
  }

  void _startRandomEyeBehavior() {
    final double roll = _random.nextDouble();
    _eyeBehaviorTime = 0;
    if (roll < 0.14) {
      _eyeBehavior = EyeBehavior.blink;
      _eyeBehaviorDuration = 0.26 + _random.nextDouble() * 0.08;
    } else if (roll < 0.38) {
      _eyeBehavior = EyeBehavior.front;
      _eyeBehaviorDuration = 0.55 + _random.nextDouble() * 0.2;
    } else if (roll < 0.68) {
      _eyeBehavior = EyeBehavior.glance;
      _eyeBehaviorDuration = 0.48 + _random.nextDouble() * 0.18;
      final double side = _random.nextBool() ? -1 : 1;
      _glanceLook = Offset(side * (0.28 + _random.nextDouble() * 0.08), 0.24);
    } else {
      _eyeBehavior = EyeBehavior.glance;
      _eyeBehaviorDuration = 0.42 + _random.nextDouble() * 0.16;
      _glanceLook = Offset(
        _random.nextDouble() * 0.58 - 0.29,
        _random.nextDouble() * 0.24 - 0.1,
      );
    }
  }

  void _returnEyesToTracking() {
    _eyeBehavior = EyeBehavior.tracking;
    _eyeBehaviorTime = 0;
    _eyeBehaviorDuration = 0;
    _nextEyeBehaviorDelay = 2.2 + _random.nextDouble() * 3.4;
  }

  void _updateSmoothedLook(double dt) {
    final Offset desired = _desiredEyeLook(_referenceSize);
    final double smoothing = 1 - math.exp(-dt * 9);
    _smoothedLook = Offset.lerp(_smoothedLook, desired, smoothing)!;
  }

  Offset _desiredEyeLook(Size referenceSize) {
    if (_creatureState == CreatureState.focus ||
        _creatureState == CreatureState.tongue) {
      return _lockedAttackLook;
    }
    if (_creatureState == CreatureState.catchSuccess) {
      return Offset.zero;
    }
    switch (_eyeBehavior) {
      case EyeBehavior.front:
      case EyeBehavior.blink:
        return Offset.zero;
      case EyeBehavior.glance:
        return _glanceLook;
      case EyeBehavior.tracking:
        return _targetLook(referenceSize);
    }
  }

  Offset _targetLook(Size referenceSize) {
    final Rect characterRect = Rect.fromCenter(
      center: Offset(referenceSize.width / 2, _characterCenterY),
      width: _characterSize,
      height: _characterSize,
    );
    final Offset faceCenter = Offset(
      characterRect.center.dx,
      characterRect.top + _characterSize * 0.48,
    );
    if (_target == null) {
      return Offset.zero;
    }
    final Offset targetPoint = Offset(_target!.x, _target!.y);
    final Offset look = targetPoint - faceCenter;
    final double distance = math.max(1, look.distance);
    return Offset(look.dx / distance, look.dy / distance);
  }

  double get _blinkAmount {
    if (_eyeBehavior != EyeBehavior.blink) {
      return 0;
    }
    if (_eyeBehaviorTime < 0.07) {
      return Curves.easeOutCubic.transform(
        (_eyeBehaviorTime / 0.07).clamp(0, 1),
      );
    }
    return 1 -
        Curves.easeInCubic.transform(
          ((_eyeBehaviorTime - 0.07) /
                  math.max(0.01, _eyeBehaviorDuration - 0.07))
              .clamp(0, 1),
        );
  }

  double get _attackEyeScale {
    if (_creatureState == CreatureState.focus) {
      return 1 +
          Curves.easeInOutCubic.transform((_stateTime / 0.12).clamp(0, 1)) *
              0.03;
    }
    if (_creatureState == CreatureState.tongue) {
      final double grow = Curves.easeInOutCubic.transform(
        (_stateTime / 0.18).clamp(0, 1),
      );
      final double shrink = Curves.easeInOutCubic.transform(
        ((_stateTime - (_tongueAnimationDuration - 0.28)) / 0.28).clamp(0, 1),
      );
      return 1 + (0.03 + 0.035 * grow) * (1 - shrink);
    }
    if (_creatureState == CreatureState.catchSuccess) {
      return 1 +
          0.025 *
              (1 -
                  Curves.easeOutCubic.transform(
                    (_stateTime / 0.18).clamp(0, 1),
                  ));
    }
    return 1;
  }

  double get _attackEyeLift {
    if (_creatureState == CreatureState.focus) {
      return -3 *
          Curves.easeInOutCubic.transform((_stateTime / 0.12).clamp(0, 1));
    }
    if (_creatureState == CreatureState.tongue) {
      final double lift = Curves.easeInOutCubic.transform(
        (_stateTime / 0.18).clamp(0, 1),
      );
      final double settle = Curves.easeInOutCubic.transform(
        ((_stateTime - (_tongueAnimationDuration - 0.28)) / 0.28).clamp(0, 1),
      );
      return (-3 - 2 * lift) * (1 - settle);
    }
    return 0;
  }

  double get _attackExpressionAmount {
    if (_creatureState == CreatureState.focus) {
      return Curves.easeInOutCubic.transform((_stateTime / 0.12).clamp(0, 1)) *
          0.45;
    }
    if (_creatureState == CreatureState.tongue) {
      final double grow = Curves.easeInOutCubic.transform(
        (_stateTime / 0.18).clamp(0, 1),
      );
      final double settle = Curves.easeInOutCubic.transform(
        ((_stateTime - (_tongueAnimationDuration - 0.28)) / 0.28).clamp(0, 1),
      );
      return (0.45 + 0.55 * grow) * (1 - settle);
    }
    return 0;
  }

  void _updateTarget(double dt) {
    final target = _target;
    if (target == null || target.resolution != FlyingResolution.none) {
      return;
    }

    target.life += dt;
    target.x += target.speed * dt;
    target.y =
        target.baseY +
        math.sin(target.life * target.waveSpeed + target.phase) *
            target.amplitude +
        math.sin(target.life * target.flutterSpeed + target.flutterPhase) *
            target.flutterAmplitude;

    if (target.x - target.radius > _referenceSize.width + 120) {
      _resolveTarget(FlyingResolution.escaped);
    }

    if (_creatureState == CreatureState.tongue) {
      _checkTongueCollision();
    }
  }

  void _updateCreatureState() {
    switch (_creatureState) {
      case CreatureState.focus:
        if (_stateTime >= 0.12) {
          _setCreatureState(CreatureState.tongue);
        }
      case CreatureState.tongue:
        if (_stateTime >= _tongueAnimationDuration) {
          _setCreatureState(CreatureState.recoil);
        }
      case CreatureState.recoil:
        if (_stateTime >= recoilDuration) {
          if (_tongueCaughtBug) {
            _setCreatureState(CreatureState.catchSuccess);
          } else {
            _setCreatureState(CreatureState.idle);
            _tapLocked = false;
          }
        }
      case CreatureState.catchSuccess:
        if (_stateTime >= 0.28) {
          _setCreatureState(CreatureState.idle);
          _tapLocked = false;
          _tongueCaughtBug = false;
        }
      case CreatureState.licking:
        if (_stateTime >= _lickingAnimationDuration) {
          _setCreatureState(CreatureState.idle);
          _spawnDelay = 0.18;
          _tapLocked = false;
        }
      case CreatureState.upset:
      case CreatureState.idle:
        break;
    }
  }

  void _maybeStartIdleLick(double dt) {
    if (_creatureState != CreatureState.idle) {
      return;
    }
    _nextIdleLickDelay -= dt;
    if (_target != null || (!_lickQueuedFromTaps && _nextIdleLickDelay > 0)) {
      return;
    }
    _setCreatureState(CreatureState.licking);
    _tapLocked = true;
    _lickQueuedFromTaps = false;
    _nextIdleLickDelay = 1.1 + _random.nextDouble() * 1.7;
  }

  void _maybeSpawnTarget(double dt) {
    if (_target != null ||
        _creatureState == CreatureState.licking ||
        _creatureState == CreatureState.focus ||
        _creatureState == CreatureState.recoil ||
        _creatureState == CreatureState.catchSuccess ||
        _creatureState == CreatureState.tongue) {
      return;
    }
    _spawnDelay -= dt;
    if (_spawnDelay <= 0) {
      if (_lickQueuedFromTaps || _nextIdleLickDelay <= 0) {
        _maybeStartIdleLick(0);
      } else {
        _spawnTarget();
      }
    }
  }

  void _spawnTarget() {
    final double roll = _random.nextDouble();
    final FlyingKind kind = roll > 0.86
        ? FlyingKind.bee
        : roll > 0.64
        ? FlyingKind.small
        : roll > 0.42
        ? FlyingKind.fat
        : FlyingKind.normal;

    final profile = _profileFor(kind);
    final double catchY =
        _tongueBaseY - _maxTongueReach * (0.52 + _random.nextDouble() * 0.3);
    final double phase = _random.nextDouble() * math.pi * 2;
    final double flutterPhase = _random.nextDouble() * math.pi * 2;
    final double timeAtCharacter =
        (_referenceSize.width / 2 + 90) / profile.speed;

    final double fairBaseY =
        catchY -
        math.sin(timeAtCharacter * profile.waveSpeed + phase) *
            profile.amplitude -
        math.sin(timeAtCharacter * profile.flutterSpeed + flutterPhase) *
            profile.flutterAmplitude;

    _target = FlyingObject(
      kind: kind,
      x: -90,
      y: fairBaseY,
      baseY: fairBaseY,
      speed: profile.speed,
      amplitude: profile.amplitude,
      waveSpeed: profile.waveSpeed,
      flutterAmplitude: profile.flutterAmplitude,
      flutterSpeed: profile.flutterSpeed,
      phase: phase,
      flutterPhase: flutterPhase,
      scale: profile.scale,
      radius: 256 * profile.scale * 0.54,
    );
  }

  _FlyingProfile _profileFor(FlyingKind kind) {
    final double level = math.min(_score * 2.6, 70);
    switch (kind) {
      case FlyingKind.normal:
        return _FlyingProfile(
          speed: 185 + level + _random.nextDouble() * 22,
          amplitude: 24,
          waveSpeed: 2.3,
          flutterAmplitude: 7,
          flutterSpeed: 7.5,
          scale: 0.15,
        );
      case FlyingKind.fat:
        return _FlyingProfile(
          speed: 142 + level * 0.75 + _random.nextDouble() * 16,
          amplitude: 18,
          waveSpeed: 1.65,
          flutterAmplitude: 4,
          flutterSpeed: 4.6,
          scale: 0.18,
        );
      case FlyingKind.small:
        return _FlyingProfile(
          speed: 238 + level + _random.nextDouble() * 32,
          amplitude: 32,
          waveSpeed: 3.15,
          flutterAmplitude: 10,
          flutterSpeed: 10.5,
          scale: 0.12,
        );
      case FlyingKind.bee:
        return _FlyingProfile(
          speed: 196 + level * 0.85 + _random.nextDouble() * 26,
          amplitude: 26,
          waveSpeed: 2.55,
          flutterAmplitude: 8,
          flutterSpeed: 8.6,
          scale: 0.15,
        );
    }
  }

  void _handleTap() {
    if (!_loaded) {
      return;
    }
    switch (_screen) {
      case AppScreen.splash:
        setState(() => _screen = AppScreen.home);
      case AppScreen.home:
        _startGame();
      case AppScreen.gameplay:
        if (!_tapLocked && _creatureState == CreatureState.idle) {
          setState(() {
            _tapLocked = true;
            _recordTongueTapForLick();
            _tongueCaughtBug = false;
            _lockedAttackLook = _target == null
                ? _smoothedLook
                : _targetLook(_referenceSize);
            _setCreatureState(CreatureState.focus);
          });
        }
      case AppScreen.gameOver:
        _startGame();
    }
  }

  void _startGame() {
    setState(() {
      _screen = AppScreen.gameplay;
      _score = 0;
      _target = null;
      _spawnDelay = 0.24;
      _nextIdleLickDelay = 0.9 + _random.nextDouble() * 1.5;
      _lickQueuedFromTaps = false;
      _tapsUntilLick = 2 + _random.nextInt(3);
      _tongueCaughtBug = false;
      _tapLocked = false;
      _setCreatureState(CreatureState.idle);
    });
  }

  void _recordTongueTapForLick() {
    _tapsUntilLick -= 1;
    if (_tapsUntilLick <= 0) {
      _lickQueuedFromTaps = true;
      _tapsUntilLick = 2 + _random.nextInt(3);
    }
  }

  void _checkTongueCollision() {
    final target = _target;
    if (target == null || target.resolution != FlyingResolution.none) {
      return;
    }
    final double reach = _currentTongueReach;
    final double top = _tongueBaseY - reach;
    final bool horizontalHit =
        (target.x - _referenceSize.width / 2).abs() <=
        _catchHalfWidth + target.radius;
    final bool verticalHit =
        target.y + target.radius >= top &&
        target.y - target.radius <= _tongueBaseY;

    if (!horizontalHit || !verticalHit) {
      return;
    }
    if (target.kind == FlyingKind.bee) {
      _resolveTarget(FlyingResolution.stung);
      return;
    }
    _score += 1;
    _tongueCaughtBug = true;
    _resolveTarget(FlyingResolution.eaten);
    _tapLocked = true;
  }

  void _resolveTarget(FlyingResolution resolution) {
    _target?.resolution = resolution;
    _target = null;
    _spawnDelay = 0.35;
  }

  void _setCreatureState(CreatureState state) {
    _creatureState = state;
    _stateTime = 0;
  }

  Size get _referenceSize =>
      WidgetsBinding
              .instance
              .platformDispatcher
              .views
              .first
              .physicalSize
              .aspectRatio >=
          1
      ? landscapeReference
      : portraitReference;

  bool get _isLandscapeReference =>
      _referenceSize.width > _referenceSize.height;

  double get _characterSize => 862;
  double get _characterCenterY {
    final double base =
        _referenceSize.height * 0.6 + math.sin(_elapsed * 2.4) * 8;
    if (_creatureState == CreatureState.tongue) {
      return base - 2;
    }
    if (_creatureState == CreatureState.recoil) {
      final double raw = (_stateTime / recoilDuration).clamp(0, 1);
      final double settle = Curves.easeInOutCubic.transform(raw);
      final double bounce = math.sin(raw * math.pi);
      final double envelope = raw * (1 - raw) * 4;
      return (base - tongueLeanY) * (1 - settle) +
          base * settle +
          bounce * 11 * envelope;
    }
    if (_creatureState == CreatureState.catchSuccess) {
      final double t = (_stateTime / 0.28).clamp(0, 1);
      return base + math.sin(t * math.pi) * 8;
    }
    return base;
  }

  double get _tongueBaseY => _characterCenterY - _characterSize * 0.27;
  double get _maxTongueReach =>
      _referenceSize.height * (_isLandscapeReference ? 0.55 : 0.5);
  double get _catchHalfWidth => 28;
  double get _tongueAnimationDuration =>
      _assets.tongue.isEmpty ? 0.48 : _assets.tongue.length / tongueFps;
  double get _lickingAnimationDuration =>
      _assets.licking.isEmpty ? 0.9 : _assets.licking.length / 34;

  double get _currentTongueReach {
    if (_creatureState != CreatureState.tongue) {
      return 0;
    }
    final double t = (_stateTime / 0.34).clamp(0, 1);
    final double extend = Curves.easeOutCubic.transform(t);
    return _maxTongueReach * extend;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bool landscape = media.size.width > media.size.height;
    final Size reference = landscape ? landscapeReference : portraitReference;
    final EdgeInsets safe = media.padding;
    final Size safeSize = Size(
      math.max(1, media.size.width - safe.horizontal),
      math.max(1, media.size.height - safe.vertical),
    );
    final double rawScale = math.min(
      safeSize.width / reference.width,
      safeSize.height / reference.height,
    );
    final double scale = math.min(rawScale, maxGameplayScale);
    final Size worldSize = reference * scale;
    final Offset worldOrigin = Offset(
      safe.left + (safeSize.width - worldSize.width) / 2,
      safe.top + (safeSize.height - worldSize.height) / 2,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _handleTap,
      child: Scaffold(
        backgroundColor: backgroundColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              size: Size.infinite,
              painter: _GamePainter(
                assets: _assets,
                loaded: _loaded,
                screen: _screen,
                creatureState: _creatureState,
                target: _target,
                score: _score,
                elapsed: _elapsed,
                stateTime: _stateTime,
                idleAnimTime: _idleAnimTime,
                referenceSize: reference,
                worldOrigin: worldOrigin,
                scale: scale,
                rawScale: rawScale,
                characterSize: _characterSize,
                characterCenterY: _characterCenterY,
                tongueBaseY: _tongueBaseY,
                currentTongueReach: _currentTongueReach,
                maxTongueReach: _maxTongueReach,
                eyeLook: _smoothedLook,
                blinkAmount: _blinkAmount,
                attackEyeScale: _attackEyeScale,
                attackEyeLift: _attackEyeLift,
                drawCharacterImage: _creatureState != CreatureState.tongue,
              ),
            ),
            if (_loaded)
              ..._buildEyebrowOverlays(
                referenceSize: reference,
                worldOrigin: worldOrigin,
                scale: scale,
              ),
            if (_loaded && _creatureState == CreatureState.tongue)
              CustomPaint(
                size: Size.infinite,
                painter: _TongueTopPainter(
                  assets: _assets,
                  stateTime: _stateTime,
                  referenceSize: reference,
                  worldOrigin: worldOrigin,
                  scale: scale,
                  characterSize: _characterSize,
                  characterCenterY: _characterCenterY,
                  eyeLook: _smoothedLook,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildEyebrowOverlays({
    required Size referenceSize,
    required Offset worldOrigin,
    required double scale,
  }) {
    final Rect characterRect = Rect.fromCenter(
      center: Offset(referenceSize.width / 2, _characterCenterY),
      width: _characterSize,
      height: _characterSize,
    );
    final Offset faceCenter = Offset(
      characterRect.center.dx,
      characterRect.top + _characterSize * 0.48,
    );
    final Offset look = _smoothedLook;

    final double eyeRadius = _characterSize * 0.072;
    final double eyeGap = _characterSize * 0.12;
    final Offset leftEye = faceCenter + Offset(-eyeGap, 0);
    final Offset rightEye = faceCenter + Offset(eyeGap, -2);

    return [
      _buildEyebrowSvg(
        asset: 'assets/art/eyebrowsleft.svg',
        referenceCenter:
            leftEye + Offset(-8 + look.dx * 8, -eyeRadius * 1.54 + look.dy * 3),
        left: true,
        look: look,
        worldOrigin: worldOrigin,
        scale: scale,
      ),
      _buildEyebrowSvg(
        asset: 'assets/art/eyebrowsright.svg',
        referenceCenter:
            rightEye + Offset(8 + look.dx * 8, -eyeRadius * 1.57 + look.dy * 3),
        left: false,
        look: look,
        worldOrigin: worldOrigin,
        scale: scale,
      ),
    ];
  }

  Widget _buildEyebrowSvg({
    required String asset,
    required Offset referenceCenter,
    required bool left,
    required Offset look,
    required Offset worldOrigin,
    required double scale,
  }) {
    final bool happy =
        _creatureState == CreatureState.licking ||
        _creatureState == CreatureState.catchSuccess;
    final bool upset = _creatureState == CreatureState.upset;
    final double attackTilt = (left ? -0.2 : 0.2) * _attackExpressionAmount;
    final double idleTilt = look.dx * 0.16 + (left ? -0.08 : 0.08);
    final double tilt = happy
        ? 0
        : _attackExpressionAmount > 0
        ? ui.lerpDouble(idleTilt, attackTilt, _attackExpressionAmount)!
        : upset
        ? (left ? -0.35 : 0.35)
        : idleTilt;
    final double width = _characterSize * 0.0598 * scale;
    final double height = width * 34 / 50;
    final Offset center =
        worldOrigin + (referenceCenter + Offset(0, _attackEyeLift)) * scale;

    return Positioned(
      left: center.dx - width / 2,
      top: center.dy - height / 2,
      width: width,
      height: height,
      child: IgnorePointer(
        child: Transform.rotate(
          angle: tilt,
          child: SvgPicture.asset(
            asset,
            width: width,
            height: height,
            colorFilter: ColorFilter.mode(
              Colors.black.withValues(alpha: 0.15),
              BlendMode.srcIn,
            ),
          ),
        ),
      ),
    );
  }
}

class _GamePainter extends CustomPainter {
  const _GamePainter({
    required this.assets,
    required this.loaded,
    required this.screen,
    required this.creatureState,
    required this.target,
    required this.score,
    required this.elapsed,
    required this.stateTime,
    required this.idleAnimTime,
    required this.referenceSize,
    required this.worldOrigin,
    required this.scale,
    required this.rawScale,
    required this.characterSize,
    required this.characterCenterY,
    required this.tongueBaseY,
    required this.currentTongueReach,
    required this.maxTongueReach,
    required this.eyeLook,
    required this.blinkAmount,
    required this.attackEyeScale,
    required this.attackEyeLift,
    required this.drawCharacterImage,
  });

  final _AssetBank assets;
  final bool loaded;
  final AppScreen screen;
  final CreatureState creatureState;
  final FlyingObject? target;
  final int score;
  final double elapsed;
  final double stateTime;
  final double idleAnimTime;
  final Size referenceSize;
  final Offset worldOrigin;
  final double scale;
  final double rawScale;
  final double characterSize;
  final double characterCenterY;
  final double tongueBaseY;
  final double currentTongueReach;
  final double maxTongueReach;
  final Offset eyeLook;
  final double blinkAmount;
  final double attackEyeScale;
  final double attackEyeLift;
  final bool drawCharacterImage;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(_GameHostState.backgroundColor, BlendMode.src);

    canvas.save();
    canvas.translate(worldOrigin.dx, worldOrigin.dy);
    canvas.scale(scale);

    if (!loaded) {
      _drawCenteredText(canvas, 'Loading', referenceSize.height * 0.46, 46);
      canvas.restore();
      return;
    }

    _drawTarget(canvas);
    _drawCharacter(canvas);
    _drawHud(canvas);
    _drawScreenText(canvas);

    canvas.restore();
  }

  void _drawTarget(Canvas canvas) {
    final flying = target;
    if (flying == null || screen != AppScreen.gameplay) {
      return;
    }
    final frames = flying.kind == FlyingKind.bee ? assets.bee : assets.bug;
    final int frameIndex =
        ((elapsed * (flying.kind == FlyingKind.fat ? 11 : 16)).floor()) %
        frames.length;
    final ui.Image image = frames[frameIndex];
    final double size = image.width * flying.scale;
    final Rect dst = Rect.fromCenter(
      center: Offset(flying.x, flying.y),
      width: size,
      height: size,
    );
    canvas.save();
    canvas.translate(flying.x, flying.y);
    canvas.rotate(
      math.sin(flying.life * flying.waveSpeed + flying.phase) * 0.12,
    );
    canvas.translate(-flying.x, -flying.y);
    _drawImage(canvas, image, dst);
    canvas.restore();
  }

  void _drawCharacter(Canvas canvas) {
    final List<ui.Image> frames = switch (creatureState) {
      CreatureState.focus => assets.idle,
      CreatureState.tongue => assets.tongue,
      CreatureState.recoil => assets.idle,
      CreatureState.catchSuccess => assets.idle,
      CreatureState.licking => assets.licking,
      CreatureState.upset => assets.upset,
      CreatureState.idle => assets.idle,
    };
    final double fps = switch (creatureState) {
      CreatureState.focus => 27,
      CreatureState.tongue => _GameHostState.tongueFps,
      CreatureState.recoil => 27,
      CreatureState.catchSuccess => 27,
      CreatureState.licking => 34,
      CreatureState.upset => 18,
      CreatureState.idle => 27,
    };
    final int frame = creatureState == CreatureState.idle
        ? ((idleAnimTime * fps).floor() % frames.length)
        : math.min(frames.length - 1, (stateTime * fps).floor());
    final ui.Image image = frames[frame];
    final Rect characterRect = Rect.fromCenter(
      center: Offset(referenceSize.width / 2, characterCenterY),
      width: characterSize,
      height: characterSize,
    );
    if (drawCharacterImage) {
      _drawImage(
        canvas,
        image,
        characterRect.shift(_mouthFollowThroughOffset()),
      );
    }
    _drawFace(canvas, characterRect);
  }

  Offset _mouthFollowThroughOffset() {
    final double horizontal = eyeLook.dx * 4;
    final double upwardTracking = eyeLook.dy < 0
        ? eyeLook.dy * 4
        : eyeLook.dy * 1.5;
    final double breathing = creatureState == CreatureState.idle
        ? math.sin(elapsed * 2.1) * 2
        : 0;
    return Offset(horizontal, upwardTracking + breathing);
  }

  void _drawFace(Canvas canvas, Rect characterRect) {
    final Offset faceCenter = Offset(
      characterRect.center.dx,
      characterRect.top + characterSize * 0.48,
    );

    final bool focused =
        creatureState == CreatureState.focus ||
        creatureState == CreatureState.tongue;
    final bool happy = creatureState == CreatureState.catchSuccess;
    final double eyeRadius = characterSize * 0.072 * attackEyeScale;
    final double eyeGap = characterSize * 0.12;

    final Offset leftEye = faceCenter + Offset(-eyeGap, attackEyeLift);
    final Offset rightEye = faceCenter + Offset(eyeGap, -2 + attackEyeLift);

    for (final Offset eye in [leftEye, rightEye]) {
      _drawEye(canvas, eye, eyeRadius, eyeLook, focused, blinkAmount, happy);
    }
  }

  void _drawEye(
    Canvas canvas,
    Offset center,
    double radius,
    Offset look,
    bool focused,
    double blink,
    bool happy,
  ) {
    final Paint eyePaint = Paint()..color = Colors.white;
    final Paint pupilPaint = Paint()..color = const Color(0xFF2D2E2F);
    final Rect eyeBounds = Rect.fromCircle(center: center, radius: radius);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1, ui.lerpDouble(1, 0.12, blink)!);
    canvas.translate(-center.dx, -center.dy);

    canvas.drawCircle(center, radius, eyePaint);

    canvas.save();
    canvas.clipPath(Path()..addOval(eyeBounds));
    final Paint innerShadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.05)
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.28;
    canvas.drawCircle(
      center + Offset(0, radius * 0.17),
      radius,
      innerShadowPaint,
    );
    canvas.restore();

    final Offset pupil =
        center +
        Offset(
          look.dx * radius * 0.23,
          (look.dy + (happy ? 0.12 : 0)) * radius * 0.2,
        );
    if (blink < 0.65) {
      canvas.drawCircle(
        pupil,
        radius *
            (happy
                ? 0.34
                : focused
                ? 0.35
                : 0.37),
        pupilPaint,
      );
    }
    canvas.restore();
  }

  void _drawHud(Canvas canvas) {
    if (screen != AppScreen.gameplay && screen != AppScreen.gameOver) {
      return;
    }
    final TextPainter scoreText = _textPainter(
      '$score',
      fontSize: 76,
      color: Colors.white,
      shadows: const [
        Shadow(offset: Offset(0, 5), blurRadius: 0, color: Color(0x33000000)),
      ],
    );
    scoreText.layout(maxWidth: referenceSize.width * 0.9);
    scoreText.paint(
      canvas,
      Offset((referenceSize.width - scoreText.width) / 2, 34),
    );
  }

  void _drawScreenText(Canvas canvas) {
    final bool landscape = referenceSize.width > referenceSize.height;
    switch (screen) {
      case AppScreen.splash:
        _drawCenteredText(
          canvas,
          "That's My Bug!",
          landscape ? 74 : referenceSize.height * 0.34,
          landscape ? 58 : 62,
        );
        _drawCenteredText(
          canvas,
          'Vikas Pawar',
          landscape ? 140 : referenceSize.height * 0.43,
          28,
        );
      case AppScreen.home:
        _drawCenteredText(
          canvas,
          "That's My Bug!",
          landscape ? 66 : referenceSize.height * 0.28,
          landscape ? 58 : 58,
        );
        _drawCenteredText(
          canvas,
          'Tap to Start',
          landscape ? 158 : referenceSize.height * 0.55,
          landscape ? 40 : 42,
        );
      case AppScreen.gameOver:
        _drawCenteredText(
          canvas,
          'Game Over',
          landscape ? 72 : referenceSize.height * 0.28,
          62,
        );
        _drawCenteredText(
          canvas,
          'Score $score',
          landscape ? 144 : referenceSize.height * 0.37,
          38,
        );
        _drawCenteredText(
          canvas,
          'Tap to Retry',
          landscape ? 210 : referenceSize.height * 0.62,
          38,
        );
      case AppScreen.gameplay:
        break;
    }
  }

  void _drawCenteredText(
    Canvas canvas,
    String text,
    double y,
    double fontSize,
  ) {
    final TextPainter painter = _textPainter(
      text,
      fontSize: fontSize,
      color: Colors.white,
    );
    painter.layout(maxWidth: referenceSize.width * 0.92);
    painter.paint(canvas, Offset((referenceSize.width - painter.width) / 2, y));
  }

  TextPainter _textPainter(
    String text, {
    required double fontSize,
    required Color color,
    List<Shadow>? shadows,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontFamily: 'LilitaOne',
          fontSize: fontSize,
          height: 0.95,
          shadows:
              shadows ??
              const [
                Shadow(
                  offset: Offset(0, 4),
                  blurRadius: 0,
                  color: Color(0x2A000000),
                ),
              ],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    );
  }

  void _drawImage(Canvas canvas, ui.Image image, Rect dst) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      dst,
      Paint()..filterQuality = FilterQuality.high,
    );
  }

  @override
  bool shouldRepaint(covariant _GamePainter oldDelegate) => true;
}

class _TongueTopPainter extends CustomPainter {
  const _TongueTopPainter({
    required this.assets,
    required this.stateTime,
    required this.referenceSize,
    required this.worldOrigin,
    required this.scale,
    required this.characterSize,
    required this.characterCenterY,
    required this.eyeLook,
  });

  final _AssetBank assets;
  final double stateTime;
  final Size referenceSize;
  final Offset worldOrigin;
  final double scale;
  final double characterSize;
  final double characterCenterY;
  final Offset eyeLook;

  @override
  void paint(Canvas canvas, Size size) {
    if (assets.tongue.isEmpty) {
      return;
    }

    canvas.save();
    canvas.translate(worldOrigin.dx, worldOrigin.dy);
    canvas.scale(scale);

    final int frame = math.min(
      assets.tongue.length - 1,
      (stateTime * _GameHostState.tongueFps).floor(),
    );
    final ui.Image image = assets.tongue[frame];
    final Rect characterRect = Rect.fromCenter(
      center: Offset(referenceSize.width / 2, characterCenterY),
      width: characterSize,
      height: characterSize,
    );
    final Offset mouthOffset = Offset(
      eyeLook.dx * 4,
      eyeLook.dy < 0 ? eyeLook.dy * 4 : eyeLook.dy * 1.5,
    );

    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      characterRect.shift(mouthOffset),
      Paint()..filterQuality = FilterQuality.high,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TongueTopPainter oldDelegate) => true;
}

class FlyingObject {
  FlyingObject({
    required this.kind,
    required this.x,
    required this.y,
    required this.baseY,
    required this.speed,
    required this.amplitude,
    required this.waveSpeed,
    required this.flutterAmplitude,
    required this.flutterSpeed,
    required this.phase,
    required this.flutterPhase,
    required this.scale,
    required this.radius,
  });

  final FlyingKind kind;
  double x;
  double y;
  final double baseY;
  final double speed;
  final double amplitude;
  final double waveSpeed;
  final double flutterAmplitude;
  final double flutterSpeed;
  final double phase;
  final double flutterPhase;
  final double scale;
  final double radius;
  double life = 0;
  FlyingResolution resolution = FlyingResolution.none;
}

class _FlyingProfile {
  const _FlyingProfile({
    required this.speed,
    required this.amplitude,
    required this.waveSpeed,
    required this.flutterAmplitude,
    required this.flutterSpeed,
    required this.scale,
  });

  final double speed;
  final double amplitude;
  final double waveSpeed;
  final double flutterAmplitude;
  final double flutterSpeed;
  final double scale;
}

class _AssetBank {
  final List<ui.Image> idle = [];
  final List<ui.Image> tongue = [];
  final List<ui.Image> licking = [];
  final List<ui.Image> upset = [];
  final List<ui.Image> bug = [];
  final List<ui.Image> bee = [];

  Future<void> load() async {
    await Future.wait([
      _loadSequence(idle, 'assets/art/idle/idle_', 1, 30),
      _loadSequence(tongue, 'assets/art/tongue/tongue_', 0, 29),
      _loadSequence(licking, 'assets/art/licking/licking_', 0, 29),
      _loadSequence(upset, 'assets/art/upset/upset_', 1, 30),
      _loadSequence(bug, 'assets/art/bug/bug_', 8, 15),
      _loadSequence(bee, 'assets/art/bee/bee_', 8, 15),
    ]);
  }

  Future<void> _loadSequence(
    List<ui.Image> destination,
    String prefix,
    int start,
    int end,
  ) async {
    for (int i = start; i <= end; i++) {
      destination.add(
        await _loadImage('$prefix${i.toString().padLeft(2, '0')}.png'),
      );
    }
  }

  Future<ui.Image> _loadImage(String path) async {
    final ByteData data = await rootBundle.load(path);
    final ui.Codec codec = await ui.instantiateImageCodec(
      data.buffer.asUint8List(),
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    return frame.image;
  }
}
