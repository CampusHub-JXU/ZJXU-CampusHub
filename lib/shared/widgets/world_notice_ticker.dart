import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/maintenance_window.dart';

const _nightNotice =
    '校园夜间时段（$maintenanceWindowLabel）：校外直连教务将自动切换至 WebVPN 访问，请保持一卡通已登录';

/// Optional shell content retains its navigation state and consumes the top inset once.
class WorldNoticeTicker extends StatefulWidget {
  const WorldNoticeTicker({
    super.key,
    this.child,
    this.message = _nightNotice,
    this.nowProvider,
    this.initiallyDismissed = false,
    this.onDismissed,
  });

  final Widget? child;
  final String message;

  /// Beijing wall-clock time, matching [currentChinaTime].
  final DateTime Function()? nowProvider;
  final bool initiallyDismissed;
  final VoidCallback? onDismissed;

  @override
  State<WorldNoticeTicker> createState() => _WorldNoticeTickerState();
}

class _WorldNoticeTickerState extends State<WorldNoticeTicker>
    with WidgetsBindingObserver {
  Timer? _boundary;
  bool _visible = false;
  late bool _dismissed = widget.initiallyDismissed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncClock();
  }

  void _syncClock() {
    _boundary?.cancel();
    if (_dismissed) return;
    final now = (widget.nowProvider ?? currentChinaTime)();
    _visible = isInMaintenanceWindow(now);
    final elapsed = Duration(
      hours: now.hour,
      minutes: now.minute,
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );
    var delay =
        Duration(
          hours: _visible ? maintenanceEndHour : maintenanceStartHour,
          minutes: _visible ? maintenanceEndMinute : maintenanceStartMinute,
        ) -
        elapsed;
    if (delay.isNegative) delay += const Duration(days: 1);
    _boundary = Timer(delay, () => setState(_syncClock));
  }

  @override
  void didUpdateWidget(WorldNoticeTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nowProvider != widget.nowProvider) _syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(_syncClock);
  }

  @override
  void dispose() {
    _boundary?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _dismiss() {
    _boundary?.cancel();
    setState(() => _dismissed = true);
    widget.onDismissed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final show = _visible && !_dismissed;
    final bar = show
        ? SafeArea(
            bottom: false,
            child: Material(
              color: colors.inverseSurface,
              child: SizedBox(
                height: 30,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.inversePrimary,
                      ),
                      child: const SizedBox.square(dimension: 5),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DefaultTextStyle(
                        style: TextStyle(
                          color: colors.onInverseSurface,
                          fontSize: 12,
                        ),
                        child: MediaQuery.disableAnimationsOf(context)
                            ? Text(
                                widget.message,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : _Marquee(message: widget.message),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭公告',
                      onPressed: _dismiss,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 30,
                      ),
                      icon: Icon(
                        Icons.close,
                        size: 16,
                        color: colors.onInverseSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        : const SizedBox.shrink();
    final child = widget.child;
    if (child == null) return bar;
    return Column(
      children: [
        bar,
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: show,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Marquee extends StatefulWidget {
  const _Marquee({required this.message});
  final String message;

  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = Padding(
      padding: const EdgeInsets.only(right: AppSpacing.xxl),
      child: Text(widget.message, maxLines: 1, softWrap: false),
    );
    return Semantics(
      label: widget.message,
      excludeSemantics: true,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          child: AnimatedBuilder(
            animation: _controller,
            child: Row(mainAxisSize: MainAxisSize.min, children: [copy, copy]),
            builder: (context, child) => FractionalTranslation(
              translation: Offset(-_controller.value / 2, 0),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
