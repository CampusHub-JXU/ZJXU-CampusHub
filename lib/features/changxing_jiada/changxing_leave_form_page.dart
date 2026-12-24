import 'package:prism_ui/campus.dart';
import 'package:material_ui/material_ui.dart';

import 'changxing_form_support.dart';
import 'changxing_jiada_form_validator.dart';
import 'changxing_jiada_model.dart';
import 'changxing_jiada_service.dart';
import 'changxing_jiada_widgets.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';

class ChangxingLeaveFormPage extends StatefulWidget {
  const ChangxingLeaveFormPage({
    super.key,
    required this.formType,
    this.applicationId,
    this.service,
  });

  final ChangxingFormType formType;
  final int? applicationId;

  /// 测试注入点；默认走 [ChangxingJiadaService.instance]。
  final ChangxingJiadaService? service;

  @override
  State<ChangxingLeaveFormPage> createState() => _ChangxingLeaveFormPageState();
}

class _ChangxingLeaveFormPageState extends State<ChangxingLeaveFormPage> {
  final _reasonController = TextEditingController();
  final _detailAddressController = TextEditingController();
  final _userPhoneController = TextEditingController();
  final _emergencyContactController = TextEditingController();
  final _emergencyPhoneController = TextEditingController();

  final List<String> _trafficOptions = <String>[
    '公交车',
    '自驾',
    '飞机',
    '高铁',
    '火车',
    '轮船',
    '其他',
  ];

  bool _loading = true;
  bool _submitting = false;
  bool _uploadingAttachment = false;

  DateTime? _startTime;
  DateTime? _endTime;
  ChangxingAreaSelection? _areaSelection;
  final Set<String> _selectedTraffic = <String>{};

  String _imageMd5 = '';
  String _attachmentMd5 = '';
  String _attachmentLabel = '';

  ChangxingJiadaService get _service =>
      widget.service ?? ChangxingJiadaService.instance;

  bool get _isEdit => (widget.applicationId ?? 0) > 0;

  bool get _isLeaveRequest => widget.formType == ChangxingFormType.leaveRequest;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _detailAddressController.dispose();
    _userPhoneController.dispose();
    _emergencyContactController.dispose();
    _emergencyPhoneController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _loading = true);
    final loaded = await loadChangxingForm(this, () async {
      if (_isEdit) {
        final detail = await _service.fetchApplicationDetail(
          widget.applicationId!,
        );
        _startTime = detail.startTime;
        _endTime = detail.endTime;
        _reasonController.text = detail.descr;
        _detailAddressController.text = detail.toAddr;
        _userPhoneController.text = detail.userPhone;
        _emergencyContactController.text = detail.emergencyContact;
        _emergencyPhoneController.text = detail.emergencyPhone;
        _imageMd5 = detail.img;
        _attachmentMd5 = detail.annex;
        _attachmentLabel = _attachmentMd5.isEmpty
            ? ''
            : '已上传附件（${_attachmentMd5.substring(0, 8)}...）';

        final rawTraffic = detail.trafficTool
            .split(',')
            .map((it) => it.trim())
            .where((it) => it.isNotEmpty)
            .toSet();
        _selectedTraffic
          ..clear()
          ..addAll(rawTraffic);

        if (detail.toAreaCode > 0) {
          _areaSelection = await buildChangxingAreaSelection(
            _service,
            detail.toAreaCode,
          );
        }
      } else {
        final profile = await _service.fetchUserProfile();
        _userPhoneController.text = profile.phone;
        _emergencyContactController.text = profile.emergencyContact;
        _emergencyPhoneController.text = profile.emergencyPhone;
      }
    });
    if (!loaded) return;
    setState(() => _loading = false);
  }

  Future<void> _pickDateTime({required bool isStart}) async {
    final initial = isStart
        ? (_startTime ?? DateTime.now())
        : (_endTime ?? _startTime ?? DateTime.now());

    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(2100, 12, 31),
    );
    if (date == null) return;
    if (!mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return;

    final merged = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );

    if (!mounted) return;
    setState(() {
      if (isStart) {
        _startTime = merged;
      } else {
        _endTime = merged;
      }
    });
  }

  Future<void> _pickArea() async {
    final selection = await pickChangxingArea(
      this,
      _service,
      initialAreaId: _areaSelection?.id,
    );
    if (selection == null) return;
    setState(() => _areaSelection = selection);
  }

  Future<void> _pickAttachment() => uploadChangxingAttachmentWithFeedback(
    this,
    _service,
    setUploading: (value) => setState(() => _uploadingAttachment = value),
    onUploaded: (attachment) => setState(() {
      _attachmentMd5 = attachment.md5;
      _attachmentLabel = attachment.label;
    }),
  );

  Future<void> _submit() async {
    final startTime = _startTime;
    final endTime = _endTime;
    if (startTime == null || endTime == null) {
      changxingToast(this, '请选择开始和结束时间');
      return;
    }

    final dateMessage = ChangxingFormValidator.validateDateOrder(
      startTime,
      endTime,
    );
    if (dateMessage != null) {
      changxingToast(this, dateMessage);
      return;
    }

    final reasonMessage = ChangxingFormValidator.validateReason(
      _reasonController.text,
      emptyMessage: _isLeaveRequest ? '请假理由为空' : '离校事由为空',
      tooLongMessage: _isLeaveRequest ? '请假事由过长，最多200字' : '离校事由过长，最多200字',
    );
    if (reasonMessage != null) {
      changxingToast(this, reasonMessage);
      return;
    }

    final contactMessage = ChangxingFormValidator.validateContactName(
      _emergencyContactController.text,
    );
    if (contactMessage != null) {
      changxingToast(this, contactMessage);
      return;
    }

    if (!ChangxingFormValidator.isPhone(_userPhoneController.text)) {
      changxingToast(this, '请输入正确的本人联系方式');
      return;
    }

    if (!ChangxingFormValidator.isPhone(_emergencyPhoneController.text)) {
      changxingToast(this, '请输入正确的紧急联系人手机号');
      return;
    }

    if (_selectedTraffic.isEmpty) {
      changxingToast(this, '请选择出行交通方式');
      return;
    }

    if (_areaSelection == null) {
      changxingToast(this, '请选择目的地');
      return;
    }

    if (ChangxingFormValidator.isBlank(_detailAddressController.text)) {
      changxingToast(this, '请填写详细地址');
      return;
    }

    await submitChangxingForm(
      this,
      isEdit: _isEdit,
      setSubmitting: (value) => setState(() => _submitting = value),
      submit: () async {
        if (_isLeaveRequest) {
          await _service.submitLeaveRequest(
            id: widget.applicationId,
            startTime: startTime,
            endTime: endTime,
            descr: _reasonController.text.trim(),
            toAreaCode: _areaSelection!.id,
            toAddr: _detailAddressController.text.trim(),
            emergencyContact: _emergencyContactController.text.trim(),
            emergencyPhone: _emergencyPhoneController.text.trim(),
            userPhone: _userPhoneController.text.trim(),
            trafficTools: _selectedTraffic.toList(),
            img: _imageMd5,
            annex: _attachmentMd5,
          );
        } else {
          await _service.submitLeaveSchool(
            id: widget.applicationId,
            startTime: startTime,
            endTime: endTime,
            descr: _reasonController.text.trim(),
            toAreaCode: _areaSelection!.id,
            toAddr: _detailAddressController.text.trim(),
            emergencyContact: _emergencyContactController.text.trim(),
            emergencyPhone: _emergencyPhoneController.text.trim(),
            userPhone: _userPhoneController.text.trim(),
            trafficTools: _selectedTraffic.toList(),
          );
        }

        return true;
      },
    );
  }

  String _fmtDateTime(DateTime? value) {
    if (value == null) return '请选择';
    String two(int n) => n.toString().padLeft(2, '0');
    final local = value.toLocal();
    return '${local.year}/${two(local.month)}/${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final title = _isLeaveRequest ? '请假申请' : '离校登记';

    return Scaffold(
      appBar: GlassTopBar(title: Text(_isEdit ? '编辑$title' : title)),
      body: _loading
          ? const Center(child: CampusSpinner())
          : ListView(
              padding: const EdgeInsets.all(AppSpacing.pageMargin),
              children: [
                const PlainSectionHeader('时间'),
                PlainListGroup(
                  children: [
                    PlainListRow(
                      title: '开始时间',
                      value: _fmtDateTime(_startTime),
                      onTap: () => _pickDateTime(isStart: true),
                    ),
                    PlainListRow(
                      title: '结束时间',
                      value: _fmtDateTime(_endTime),
                      onTap: () => _pickDateTime(isStart: false),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.listGroupGap),
                const PlainSectionHeader('联系方式'),
                TextField(
                  controller: _userPhoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: '本人联系方式',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _emergencyContactController,
                  decoration: const InputDecoration(
                    labelText: '紧急联系人',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _emergencyPhoneController,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: '联系人电话',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: AppSpacing.listGroupGap),
                const PlainSectionHeader('出行交通方式'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _trafficOptions
                      .map(
                        (option) => CampusChip(
                          option,

                          selected: _selectedTraffic.contains(option),
                          onSelected: (selected) {
                            setState(() {
                              if (selected) {
                                _selectedTraffic.add(option);
                              } else {
                                _selectedTraffic.remove(option);
                              }
                            });
                          },
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: AppSpacing.listGroupGap),
                PlainSectionHeader(_isLeaveRequest ? '请假事由' : '离校事由'),
                TextField(
                  controller: _reasonController,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 200,
                  decoration: InputDecoration(
                    labelText: _isLeaveRequest ? '请假事由' : '离校事由',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: AppSpacing.listGroupGap),
                const PlainSectionHeader('目的地'),
                PlainListGroup(
                  children: [
                    changxingAreaRow(
                      title: '省份 / 市 / 区',
                      selection: _areaSelection,
                      onTap: _pickArea,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _detailAddressController,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '详细地址',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_isLeaveRequest) ...[
                  const SizedBox(height: AppSpacing.listGroupGap),
                  PlainListGroup(
                    children: [
                      changxingAttachmentRow(
                        label: _attachmentLabel,
                        uploading: _uploadingAttachment,
                        onTap: _pickAttachment,
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                CampusButton(
                  onPressed: _submitting ? null : _submit,
                  child: Text(
                    _submitting ? '提交中...' : (_isEdit ? '确认修改' : '提交'),
                  ),
                ),
              ],
            ),
    );
  }
}
