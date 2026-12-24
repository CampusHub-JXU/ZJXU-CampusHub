part of 'physical_test_page.dart';

/// 从体测成绩记录 [PhysicalTestRecord] 提取出的计算器预填快照。
class _PhysicalTestPrefill {
  const _PhysicalTestPrefill({
    this.gender,
    this.heightText,
    this.height,
    this.weightText,
    this.weight,
    this.lungText,
    this.lungCapacity,
    this.sprintText,
    this.sprint,
    this.reachText,
    this.reach,
    this.jumpText,
    this.longJump,
    this.strengthText,
    this.strength,
    this.enduranceText,
    this.endurance,
  });

  final PhysicalTestGender? gender;
  final String? heightText;
  final double? height;
  final String? weightText;
  final double? weight;
  final String? lungText;
  final double? lungCapacity;
  final String? sprintText;
  final double? sprint;
  final String? reachText;
  final double? reach;
  final String? jumpText;
  final double? longJump;
  final String? strengthText;
  final int? strength;
  final String? enduranceText;
  final double? endurance;

  bool get isEmpty =>
      gender == null &&
      heightText == null &&
      weightText == null &&
      lungText == null &&
      sprintText == null &&
      reachText == null &&
      jumpText == null &&
      strengthText == null &&
      enduranceText == null;

  static final _numberPattern = RegExp(r'-?\d+(?:\.\d+)?');
  static final _minuteSecondPattern = RegExp(
    r"(\d+)\s*(?:分|′|\'|:)\s*(\d+(?:\.\d+)?)",
  );
  static final _decimalMinutePattern = RegExp(r'^(\d+)\.([0-5]\d)$');

  static _PhysicalTestPrefill fromRecord(
    PhysicalTestRecord record, {
    PhysicalTestGender? fallbackGender,
  }) {
    PhysicalTestGender? inferredGender;
    for (final item in record.items) {
      final norm = item.name.replaceAll(RegExp(r'\s+'), '');
      if (norm.contains('引体向上') || norm.contains('1000米')) {
        inferredGender = PhysicalTestGender.male;
        break;
      }
      if (norm.contains('仰卧起坐') || norm.contains('800米')) {
        inferredGender = PhysicalTestGender.female;
        break;
      }
    }

    final effectiveGender = inferredGender ?? fallbackGender;

    String? heightText;
    double? height;
    String? weightText;
    double? weight;
    String? lungText;
    double? lungCapacity;
    String? sprintText;
    double? sprint;
    String? reachText;
    double? reach;
    String? jumpText;
    double? longJump;
    String? strengthText;
    int? strength;
    String? enduranceText;
    double? endurance;

    for (final item in record.items) {
      final norm = item.name.replaceAll(RegExp(r'\s+'), '');
      final raw = item.result.trim();
      if (raw.isEmpty) continue;

      if (norm.contains('身高')) {
        final parsed = _parseLengthCm(raw, positiveOnly: true);
        if (parsed != null) {
          heightText = parsed.$1;
          height = parsed.$2;
        }
      } else if (norm.contains('体重') &&
          !norm.contains('指数') &&
          !norm.toLowerCase().contains('bmi')) {
        final token = _firstNumberToken(raw);
        final val = token == null
            ? null
            : parsePhysicalTestPositiveNumber(token);
        if (val != null) {
          weightText = token;
          weight = val;
        }
      } else if (norm.contains('肺活量')) {
        final token = _firstNumberToken(raw);
        final val = token == null
            ? null
            : parsePhysicalTestNonNegativeNumber(token);
        if (val != null) {
          lungText = token;
          lungCapacity = val;
        }
      } else if (norm.contains('50米')) {
        final token = _firstNumberToken(raw);
        final val = token == null
            ? null
            : parsePhysicalTestPositiveNumber(token);
        if (val != null) {
          sprintText = token;
          sprint = val;
        }
      } else if (norm.contains('体前屈')) {
        final token = _firstNumberToken(raw);
        final val = token == null ? null : parsePhysicalTestNumber(token);
        if (val != null) {
          reachText = token;
          reach = val;
        }
      } else if (norm.contains('立定跳远') || norm.contains('跳远')) {
        final parsed = _parseLengthCm(raw, positiveOnly: false);
        if (parsed != null) {
          jumpText = parsed.$1;
          longJump = parsed.$2;
        }
      } else if (norm.contains('引体向上') || norm.contains('仰卧起坐')) {
        final token = _firstNumberToken(raw);
        if (token != null) {
          var reps = parsePhysicalTestRepetitions(token);
          String? formatted = token;
          if (reps == null) {
            final asDouble = parsePhysicalTestNonNegativeNumber(token);
            if (asDouble != null &&
                (asDouble - asDouble.roundToDouble()).abs() < 1e-9) {
              reps = asDouble.round();
              formatted = reps.toString();
            }
          }
          if (reps != null) {
            strengthText = formatted;
            strength = reps;
          }
        }
      } else if (norm.contains('1000米') || norm.contains('800米')) {
        final targetGender = norm.contains('1000米')
            ? PhysicalTestGender.male
            : PhysicalTestGender.female;
        final parsed = _parseEndurance(raw, targetGender);
        if (parsed != null &&
            (effectiveGender == null || effectiveGender == targetGender)) {
          enduranceText = parsed.$1;
          endurance = parsed.$2;
        }
      }
    }

    return _PhysicalTestPrefill(
      gender: inferredGender,
      heightText: heightText,
      height: height,
      weightText: weightText,
      weight: weight,
      lungText: lungText,
      lungCapacity: lungCapacity,
      sprintText: sprintText,
      sprint: sprint,
      reachText: reachText,
      reach: reach,
      jumpText: jumpText,
      longJump: longJump,
      strengthText: strengthText,
      strength: strength,
      enduranceText: enduranceText,
      endurance: endurance,
    );
  }

  static String? _firstNumberToken(String raw) =>
      _numberPattern.firstMatch(raw)?.group(0);

  static String _formatNumber(double value) {
    if ((value - value.roundToDouble()).abs() < 1e-9) {
      return value.round().toString();
    }
    return value
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  static (String, double)? _parseLengthCm(
    String raw, {
    required bool positiveOnly,
  }) {
    final token = _firstNumberToken(raw);
    if (token == null) return null;
    final val = positiveOnly
        ? parsePhysicalTestPositiveNumber(token)
        : parsePhysicalTestNonNegativeNumber(token);
    if (val == null) return null;
    // 兼容部分记录以「米」为单位（如 `2.35 米`），换算为计算器所需的厘米。
    final isMetersOnly =
        raw.contains('米') && !raw.contains('厘米') && !raw.contains('毫米');
    if (isMetersOnly && val < 10) {
      final cm = val * 100;
      return (_formatNumber(cm), cm);
    }
    return (token, val);
  }

  static (String, double)? _parseEndurance(
    String raw,
    PhysicalTestGender gender,
  ) {
    final msMatch = _minuteSecondPattern.firstMatch(raw);
    if (msMatch != null) {
      final minutes = int.tryParse(msMatch.group(1)!);
      final secVal = double.tryParse(msMatch.group(2)!);
      if (minutes != null && secVal != null && secVal >= 0 && secVal < 60) {
        final secs = secVal.round().clamp(0, 59);
        final formatted = gender == PhysicalTestGender.male
            ? '$minutes.${secs.toString().padLeft(2, '0')}'
            : '$minutes:${secs.toString().padLeft(2, '0')}';
        final parsed = parsePhysicalTestEndurance(formatted, gender);
        if (parsed != null) return (formatted, parsed);
      }
    }

    final token = _firstNumberToken(raw);
    if (token == null) return null;

    if (gender == PhysicalTestGender.male) {
      if (raw.contains('秒') && !raw.contains('分')) {
        final totalSecs = parsePhysicalTestPositiveNumber(token);
        if (totalSecs != null) {
          final rounded = totalSecs.round();
          final m = rounded ~/ 60;
          final s = rounded % 60;
          final formatted = '$m.${s.toString().padLeft(2, '0')}';
          final parsed = parsePhysicalTestEndurance(formatted, gender);
          if (parsed != null) return (formatted, parsed);
        }
      }
      final parsed = parsePhysicalTestEndurance(token, gender);
      if (parsed != null) return (token, parsed);
    } else {
      // 女生 800 米跑在学校系统常表示为 `3.56 分钟`（即 3 分 56 秒）；
      // 计算器女生解析器把带小数点的单串当作总秒数，需转为 `3:56`。
      final dmMatch = _decimalMinutePattern.firstMatch(token);
      if (dmMatch != null && (raw.contains('分') || !raw.contains('秒'))) {
        final formatted = '${dmMatch.group(1)}:${dmMatch.group(2)}';
        final parsed = parsePhysicalTestEndurance(formatted, gender);
        if (parsed != null) return (formatted, parsed);
      }
      final parsed = parsePhysicalTestEndurance(token, gender);
      if (parsed != null) return (token, parsed);
    }
    return null;
  }
}

extension _PhysicalTestCalculatorState on _PhysicalTestPageState {
  bool get _hasAnyCalculatorInput =>
      _grade != null ||
      _gender != null ||
      _heightCtrl.text.trim().isNotEmpty ||
      _weightCtrl.text.trim().isNotEmpty ||
      _lungCtrl.text.trim().isNotEmpty ||
      _sprintCtrl.text.trim().isNotEmpty ||
      _reachCtrl.text.trim().isNotEmpty ||
      _jumpCtrl.text.trim().isNotEmpty ||
      _strengthCtrl.text.trim().isNotEmpty ||
      _enduranceCtrl.text.trim().isNotEmpty;

  void _selectGender(PhysicalTestGender? gender) {
    if (_gender == gender) return;
    final oldStrength = _strengthCtrl;
    final oldEndurance = _enduranceCtrl;
    // ignore: invalid_use_of_protected_member
    setState(() {
      _gender = gender;
      _strength = null;
      _endurance = null;
      _strengthTouched = false;
      _enduranceTouched = false;
      _strengthCtrl = TextEditingController();
      _enduranceCtrl = TextEditingController();
      _hasAutoPrefilledOnSwitch = true;
    });
    oldStrength.dispose();
    oldEndurance.dispose();
  }

  void _resetCalculator() {
    FocusScope.of(context).unfocus();
    // ignore: invalid_use_of_protected_member
    setState(() {
      _heightCtrl.clear();
      _weightCtrl.clear();
      _lungCtrl.clear();
      _sprintCtrl.clear();
      _reachCtrl.clear();
      _jumpCtrl.clear();
      _strengthCtrl.clear();
      _enduranceCtrl.clear();
      _height = null;
      _weight = null;
      _lungCapacity = null;
      _sprint = null;
      _reach = null;
      _longJump = null;
      _strength = null;
      _endurance = null;
      _heightTouched = false;
      _weightTouched = false;
      _lungTouched = false;
      _sprintTouched = false;
      _reachTouched = false;
      _jumpTouched = false;
      _strengthTouched = false;
      _enduranceTouched = false;
      _hasAutoPrefilledOnSwitch = true;
    });
  }

  void _applyPrefill(_PhysicalTestPrefill prefill) {
    if (prefill.gender != null && _gender != prefill.gender) {
      final oldStrength = _strengthCtrl;
      final oldEndurance = _enduranceCtrl;
      _gender = prefill.gender;
      _strength = null;
      _endurance = null;
      _strengthTouched = false;
      _enduranceTouched = false;
      _strengthCtrl = TextEditingController();
      _enduranceCtrl = TextEditingController();
      oldStrength.dispose();
      oldEndurance.dispose();
    }

    void setField(TextEditingController ctrl, String? text) {
      final next = text ?? '';
      ctrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }

    if (prefill.heightText != null) {
      setField(_heightCtrl, prefill.heightText);
      _height = prefill.height;
      _heightTouched = false;
    }
    if (prefill.weightText != null) {
      setField(_weightCtrl, prefill.weightText);
      _weight = prefill.weight;
      _weightTouched = false;
    }
    if (prefill.lungText != null) {
      setField(_lungCtrl, prefill.lungText);
      _lungCapacity = prefill.lungCapacity;
      _lungTouched = false;
    }
    if (prefill.sprintText != null) {
      setField(_sprintCtrl, prefill.sprintText);
      _sprint = prefill.sprint;
      _sprintTouched = false;
    }
    if (prefill.reachText != null) {
      setField(_reachCtrl, prefill.reachText);
      _reach = prefill.reach;
      _reachTouched = false;
    }
    if (prefill.jumpText != null) {
      setField(_jumpCtrl, prefill.jumpText);
      _longJump = prefill.longJump;
      _jumpTouched = false;
    }
    if (prefill.strengthText != null) {
      setField(_strengthCtrl, prefill.strengthText);
      _strength = prefill.strength;
      _strengthTouched = false;
    }
    if (prefill.enduranceText != null) {
      setField(_enduranceCtrl, prefill.enduranceText);
      _endurance = prefill.endurance;
      _enduranceTouched = false;
    }
  }

  void _importFromSelectedRecord() {
    final record = _selectedRecordOrNull();
    if (record == null) return;
    final prefill = _PhysicalTestPrefill.fromRecord(
      record,
      fallbackGender: _gender,
    );
    if (prefill.isEmpty) return;
    FocusScope.of(context).unfocus();
    // ignore: invalid_use_of_protected_member
    setState(() {
      _applyPrefill(prefill);
      _hasAutoPrefilledOnSwitch = true;
    });
  }

  bool _canImportSelectedRecord() {
    final record = _selectedRecordOrNull();
    if (record == null) return false;
    final prefill = _PhysicalTestPrefill.fromRecord(
      record,
      fallbackGender: _gender,
    );
    if (prefill.isEmpty) return false;

    bool differs(String? expected, TextEditingController ctrl) =>
        expected != null && ctrl.text.trim() != expected;

    return (prefill.gender != null && prefill.gender != _gender) ||
        differs(prefill.heightText, _heightCtrl) ||
        differs(prefill.weightText, _weightCtrl) ||
        differs(prefill.lungText, _lungCtrl) ||
        differs(prefill.sprintText, _sprintCtrl) ||
        differs(prefill.reachText, _reachCtrl) ||
        differs(prefill.jumpText, _jumpCtrl) ||
        differs(prefill.strengthText, _strengthCtrl) ||
        differs(prefill.enduranceText, _enduranceCtrl);
  }

  PhysicalTestCalculation? _computeIfReady() {
    final grade = _grade;
    final gender = _gender;
    if (grade == null ||
        gender == null ||
        _height == null ||
        _weight == null ||
        _lungCapacity == null ||
        _sprint == null ||
        _reach == null ||
        _longJump == null ||
        _strength == null ||
        _endurance == null) {
      return null;
    }
    return calculatePhysicalTest(
      grade: grade,
      gender: gender,
      heightCm: _height!,
      weightKg: _weight!,
      lungCapacityMl: _lungCapacity!,
      sprintSeconds: _sprint!,
      sitAndReachCm: _reach!,
      standingLongJumpCm: _longJump!,
      strengthReps: _strength!,
      enduranceSeconds: _endurance!,
    );
  }

  /// 实时计算当前已有效填报的单项得分（需先选定年级与性别）。
  Map<String, int> _computeItemScores() {
    final grade = _grade;
    final gender = _gender;
    if (grade == null || gender == null) return const <String, int>{};

    final sample = calculatePhysicalTest(
      grade: grade,
      gender: gender,
      heightCm: _height ?? 170,
      weightKg: _weight ?? 60,
      lungCapacityMl: _lungCapacity ?? 3000,
      sprintSeconds: _sprint ?? 8.0,
      sitAndReachCm: _reach ?? 10.0,
      standingLongJumpCm: _longJump ?? 200,
      strengthReps: _strength ?? 10,
      enduranceSeconds: _endurance ?? 240,
    );

    final scores = <String, int>{};
    for (final item in sample.items) {
      final hasInput = switch (item.name) {
        '体重指数（BMI）' => _height != null && _weight != null,
        '肺活量' => _lungCapacity != null,
        '50 米跑' => _sprint != null,
        '坐位体前屈' => _reach != null,
        '立定跳远' => _longJump != null,
        _ when item.name == gender.strengthEvent => _strength != null,
        _ when item.name == gender.enduranceEvent => _endurance != null,
        _ => false,
      };
      if (hasInput) {
        scores[item.name] = item.score;
      }
    }
    return scores;
  }

  (String, AppStatusTone) _levelTag(double score) {
    if (score >= 90) return ('优秀', AppStatusTone.positive);
    if (score >= 80) return ('良好', AppStatusTone.positive);
    if (score >= 60) return ('及格', AppStatusTone.attention);
    return ('不及格', AppStatusTone.danger);
  }

  Widget _buildCalculatorBody() {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final gender = _gender;
    final result = _computeIfReady();
    final itemScores = _computeItemScores();
    final canImport = _canImportSelectedRecord();

    final bmiValue = _height != null && _weight != null && _height! > 0
        ? _weight! / ((_height! / 100) * (_height! / 100))
        : null;

    final (levelLabel, levelTone) = result == null
        ? ('待完善', AppStatusTone.neutral)
        : _levelTag(result.totalScore);

    final bmiScore = itemScores['体重指数（BMI）'];
    final filledCount = [
      _height != null,
      _weight != null,
      _lungCapacity != null,
      _sprint != null,
      _reach != null,
      _longJump != null,
      _strength != null,
      _endurance != null,
    ].where((filled) => filled).length;
    final totalScore = result?.totalScore;
    final gapHint = totalScore != null
        ? _scoreGapHint(totalScore)
        : '已填 $filledCount / 8 项';
    final barColor = totalScore != null && totalScore < 60
        ? cs.error
        : cs.primary;

    final fitnessCards = <Widget>[
      _CalcMetricCard(
        fieldKey: const Key('physical_test_input_lung'),
        controller: _lungCtrl,
        label: '肺活量',
        weightText: '15%',
        unit: '毫升',
        hint: '4650',
        score: itemScores['肺活量'],
        errorText: _lungTouched && _lungCapacity == null ? '请输入有效数值' : null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        // ignore: invalid_use_of_protected_member
        onChanged: (raw) => setState(() {
          _hasAutoPrefilledOnSwitch = true;
          _lungTouched = raw.trim().isNotEmpty;
          _lungCapacity = parsePhysicalTestNonNegativeNumber(raw.trim());
        }),
      ),
      _CalcMetricCard(
        fieldKey: const Key('physical_test_input_sprint'),
        controller: _sprintCtrl,
        label: '50 米跑',
        weightText: '20%',
        unit: '秒',
        hint: '7.1',
        score: itemScores['50 米跑'],
        errorText: _sprintTouched && _sprint == null ? '请输入大于 0 的秒数' : null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        // ignore: invalid_use_of_protected_member
        onChanged: (raw) => setState(() {
          _hasAutoPrefilledOnSwitch = true;
          _sprintTouched = raw.trim().isNotEmpty;
          _sprint = parsePhysicalTestPositiveNumber(raw.trim());
        }),
      ),
      _CalcMetricCard(
        fieldKey: const Key('physical_test_input_reach'),
        controller: _reachCtrl,
        label: '坐位体前屈',
        weightText: '10%',
        unit: '厘米',
        hint: '15.5',
        score: itemScores['坐位体前屈'],
        errorText: _reachTouched && _reach == null ? '请输入有效数值' : null,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        // ignore: invalid_use_of_protected_member
        onChanged: (raw) => setState(() {
          _hasAutoPrefilledOnSwitch = true;
          _reachTouched = raw.trim().isNotEmpty;
          _reach = parsePhysicalTestNumber(raw.trim());
        }),
      ),
      _CalcMetricCard(
        fieldKey: const Key('physical_test_input_jump'),
        controller: _jumpCtrl,
        label: '立定跳远',
        weightText: '10%',
        unit: '厘米',
        hint: '248',
        score: itemScores['立定跳远'],
        errorText: _jumpTouched && _longJump == null ? '请输入有效数值' : null,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        // ignore: invalid_use_of_protected_member
        onChanged: (raw) => setState(() {
          _hasAutoPrefilledOnSwitch = true;
          _jumpTouched = raw.trim().isNotEmpty;
          _longJump = parsePhysicalTestNonNegativeNumber(raw.trim());
        }),
      ),
      if (gender != null) ...[
        _CalcMetricCard(
          fieldKey: const Key('physical_test_input_strength'),
          controller: _strengthCtrl,
          label: gender.strengthEvent,
          weightText: '10%',
          unit: '次',
          hint: gender == PhysicalTestGender.male ? '12' : '42',
          score: itemScores[gender.strengthEvent],
          errorText: _strengthTouched && _strength == null ? '请输入非负整数' : null,
          keyboardType: TextInputType.number,
          // ignore: invalid_use_of_protected_member
          onChanged: (raw) => setState(() {
            _hasAutoPrefilledOnSwitch = true;
            _strengthTouched = raw.trim().isNotEmpty;
            _strength = parsePhysicalTestRepetitions(raw.trim());
          }),
        ),
        _CalcMetricCard(
          fieldKey: const Key('physical_test_input_endurance'),
          controller: _enduranceCtrl,
          label: gender.enduranceEvent,
          weightText: '20%',
          unit: gender == PhysicalTestGender.male ? '分.秒' : '分:秒',
          hint: gender == PhysicalTestGender.male ? '4.30' : '4:10',
          score: itemScores[gender.enduranceEvent],
          errorText: _enduranceTouched && _endurance == null
              ? (gender == PhysicalTestGender.male
                    ? '请输入两位秒数，如 4.30，或一位分钟数，如 4'
                    : '请输入有效的分:秒或总秒数')
              : null,
          keyboardType: gender == PhysicalTestGender.male
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.datetime,
          textInputAction: TextInputAction.done,
          // ignore: invalid_use_of_protected_member
          onChanged: (raw) => setState(() {
            _hasAutoPrefilledOnSwitch = true;
            _enduranceTouched = raw.trim().isNotEmpty;
            _endurance = parsePhysicalTestEndurance(raw.trim(), gender);
          }),
        ),
      ],
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth:
              _PhysicalTestPageState._maxContentWidth +
              2 * AppSpacing.pageMargin,
        ),
        child: SingleChildScrollView(
          key: const PageStorageKey('physical_test_calc_scroll'),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageMargin,
            AppSpacing.md,
            AppSpacing.pageMargin,
            AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部预估总分卡片：与「我的成绩」总分卡视觉完全同构。
              AppCard(
                key: const Key('physical_test_calculator_readout'),
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text('预估总分', style: text.meta),
                        const Spacer(),
                        AppStatusTag(levelLabel, tone: levelTone),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                totalScore == null
                                    ? '--'
                                    : totalScore.toStringAsFixed(2),
                                style:
                                    (totalScore == null
                                            ? text.numStat.copyWith(
                                                color: cs.outline,
                                              )
                                            : text.numStat.copyWith(
                                                color: cs.primary,
                                              ))
                                        .copyWith(fontSize: 38, height: 1.05),
                              ),
                              if (totalScore != null) ...[
                                const SizedBox(width: 4),
                                Text(
                                  '分',
                                  style: text.secondary.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (gapHint != null)
                          Text(
                            gapHint,
                            style: text.meta.copyWith(
                              color: totalScore != null && totalScore < 60
                                  ? cs.error
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: LinearProgressIndicator(
                        value: totalScore == null
                            ? (filledCount / 8).clamp(0.0, 1.0)
                            : (totalScore / 100).clamp(0.0, 1.0),
                        minHeight: 7,
                        backgroundColor: cs.surfaceContainerHighest,
                        valueColor: AlwaysStoppedAnimation(
                          totalScore == null ? cs.outlineVariant : barColor,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: AppDropdown<PhysicalTestGrade>(
                            expanded: true,
                            value: _grade,
                            hint: '请选择年级',
                            items: PhysicalTestGrade.values
                                .map(
                                  (g) =>
                                      AppDropdownItem(value: g, label: g.label),
                                )
                                .toList(),
                            // ignore: invalid_use_of_protected_member
                            onChanged: (value) => setState(() {
                              _grade = value;
                              _hasAutoPrefilledOnSwitch = true;
                            }),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: AppDropdown<PhysicalTestGender>(
                            expanded: true,
                            value: gender,
                            hint: '请选择性别',
                            items: PhysicalTestGender.values
                                .map(
                                  (g) =>
                                      AppDropdownItem(value: g, label: g.label),
                                )
                                .toList(),
                            onChanged: _selectGender,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text('基础体格 · 权重 15%', style: text.label),
                    ),
                  ),
                  if (canImport)
                    InkWell(
                      borderRadius: AppRadius.chipBorder,
                      onTap: _importFromSelectedRecord,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Text(
                          '带入成绩',
                          style: text.secondary.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              AppCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _CompactCalcField(
                            fieldKey: const Key('physical_test_input_height'),
                            controller: _heightCtrl,
                            label: '身高',
                            unit: '厘米',
                            hint: '176',
                            errorText: _heightTouched && _height == null
                                ? '需 > 0'
                                : null,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            // ignore: invalid_use_of_protected_member
                            onChanged: (raw) => setState(() {
                              _hasAutoPrefilledOnSwitch = true;
                              _heightTouched = raw.trim().isNotEmpty;
                              _height = parsePhysicalTestPositiveNumber(
                                raw.trim(),
                              );
                            }),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: _CompactCalcField(
                            fieldKey: const Key('physical_test_input_weight'),
                            controller: _weightCtrl,
                            label: '体重',
                            unit: '公斤',
                            hint: '66',
                            errorText: _weightTouched && _weight == null
                                ? '需 > 0'
                                : null,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            // ignore: invalid_use_of_protected_member
                            onChanged: (raw) => setState(() {
                              _hasAutoPrefilledOnSwitch = true;
                              _weightTouched = raw.trim().isNotEmpty;
                              _weight = parsePhysicalTestPositiveNumber(
                                raw.trim(),
                              );
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            bmiValue == null
                                ? 'BMI：填入身高体重后自动计算'
                                : 'BMI ${bmiValue.toStringAsFixed(1)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.meta,
                          ),
                        ),
                        if (bmiScore != null) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            '$bmiScore 分',
                            style: text.meta.copyWith(
                              color: bmiScore < 60 ? cs.error : cs.primary,
                              fontWeight: FontWeight.w700,
                              fontFeatures: text.numValue.fontFeatures,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Semantics(header: true, child: Text('体能项目', style: text.label)),
              const SizedBox(height: AppSpacing.sm),
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = AppSpacing.sm;
                  final singleColumn =
                      MediaQuery.textScalerOf(context).scale(14) > 20;
                  final cardWidth = singleColumn
                      ? constraints.maxWidth
                      : (constraints.maxWidth - gap) / 2;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final card in fitnessCards)
                        SizedBox(width: cardWidth, child: card),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppSpacing.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                child: Text(
                  gender == null
                      ? '选择年级与性别后即可显示力量、耐力跑项目及各单项得分。'
                      : (_grade == null
                            ? '请选择年级以实时计算各单项得分与预估总分。'
                            : '依据《国家学生体质健康标准》标准分权重实时测算，不含加分项。'),
                  style: text.meta,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactCalcField extends StatelessWidget {
  const _CompactCalcField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.unit,
    required this.hint,
    required this.keyboardType,
    required this.onChanged,
    this.errorText,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final String unit;
  final String hint;
  final TextInputType keyboardType;
  final ValueChanged<String> onChanged;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: text.meta),
        const SizedBox(height: 4),
        TextField(
          key: fieldKey,
          controller: controller,
          keyboardType: keyboardType,
          textInputAction: TextInputAction.next,
          onChanged: onChanged,
          style: text.numValue.copyWith(fontSize: 16),
          decoration: InputDecoration(
            hintText: hint,
            suffixText: unit,
            suffixStyle: text.meta,
            isDense: true,
            filled: true,
            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
            border: OutlineInputBorder(
              borderRadius: AppRadius.inputBorder,
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: AppRadius.inputBorder,
              borderSide: BorderSide(color: cs.primary, width: 1.2),
            ),
          ),
        ),
        if (errorText != null) ...[
          const SizedBox(height: 3),
          Text(
            errorText!,
            style: text.meta.copyWith(color: cs.error, fontSize: 11),
          ),
        ],
      ],
    );
  }
}

class _CalcMetricCard extends StatelessWidget {
  const _CalcMetricCard({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.weightText,
    required this.unit,
    required this.hint,
    required this.keyboardType,
    required this.onChanged,
    this.score,
    this.errorText,
    this.textInputAction = TextInputAction.next,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final String weightText;
  final String unit;
  final String hint;
  final TextInputType keyboardType;
  final ValueChanged<String> onChanged;
  final int? score;
  final String? errorText;
  final TextInputAction textInputAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = context.appText;
    final isFail = score != null && score! < 60;
    final isExcellent = score != null && score! >= 90;
    final scoreColor = isFail
        ? cs.error
        : isExcellent
        ? cs.primary
        : cs.onSurfaceVariant;

    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.secondary.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                score != null ? '$score 分' : weightText,
                style: text.meta.copyWith(
                  color: score != null ? scoreColor : cs.onSurfaceVariant,
                  fontWeight: score != null ? FontWeight.w700 : FontWeight.w500,
                  fontFeatures: text.numValue.fontFeatures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: fieldKey,
            controller: controller,
            keyboardType: keyboardType,
            textInputAction: textInputAction,
            onChanged: onChanged,
            style: text.numValue.copyWith(fontSize: 16),
            decoration: InputDecoration(
              hintText: hint,
              suffixText: unit,
              suffixStyle: text.meta,
              isDense: true,
              filled: true,
              fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 9,
              ),
              border: OutlineInputBorder(
                borderRadius: AppRadius.inputBorder,
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: AppRadius.inputBorder,
                borderSide: BorderSide(color: cs.primary, width: 1.2),
              ),
            ),
          ),
          if (errorText != null) ...[
            const SizedBox(height: 4),
            Text(
              errorText!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.meta.copyWith(color: cs.error, fontSize: 11),
            ),
          ] else if (score != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.control),
              child: LinearProgressIndicator(
                value: (score! / 100).clamp(0.0, 1.0),
                minHeight: 3.5,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(
                  isFail ? cs.error : cs.primary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
