import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/system_surface/domain_event_bus.dart';

void main() {
  final bus = DomainEventBus.instance;

  setUp(() => bus.debugReset());

  test('publishing a single domain only bumps that domain', () {
    bus.publish(CampusDomain.campusCard);

    expect(bus.revision(CampusDomain.campusCard).value, 1);
    for (final domain in CampusDomain.values.where(
      (d) => d != CampusDomain.campusCard,
    )) {
      expect(bus.revision(domain).value, 0, reason: domain.name);
    }
  });

  test('card and electricity changes never wake schedule-only subscribers', () {
    var calendar = 0;
    var reminder = 0;
    var widget = 0;
    var home = 0;
    var dormPage = 0;
    void onCalendar() => calendar++;
    void onReminder() => reminder++;
    void onWidget() => widget++;
    void onHome() => home++;
    void onDormPage() => dormPage++;
    bus.revision(CampusDomain.schedule).addListener(onCalendar);
    bus.revision(CampusDomain.schedule).addListener(onReminder);
    bus.addListener(CampusDomain.values, onWidget);
    bus.addListener(CampusDomain.values, onHome);
    bus.revision(CampusDomain.dormElectricity).addListener(onDormPage);
    addTearDown(() {
      bus.revision(CampusDomain.schedule).removeListener(onCalendar);
      bus.revision(CampusDomain.schedule).removeListener(onReminder);
      bus.removeListener(CampusDomain.values, onWidget);
      bus.removeListener(CampusDomain.values, onHome);
      bus.revision(CampusDomain.dormElectricity).removeListener(onDormPage);
    });

    bus.publish(CampusDomain.campusCard);
    bus.publish(CampusDomain.dormElectricity);

    expect(calendar, 0);
    expect(reminder, 0);
    expect(widget, 2);
    expect(home, 2);
    expect(dormPage, 1);
  });

  test('schedule change wakes only its consumers', () {
    var calendar = 0;
    var reminder = 0;
    var widget = 0;
    var dormPage = 0;
    var exam = 0;
    void onCalendar() => calendar++;
    void onReminder() => reminder++;
    void onWidget() => widget++;
    void onDormPage() => dormPage++;
    void onExam() => exam++;
    bus.revision(CampusDomain.schedule).addListener(onCalendar);
    bus.revision(CampusDomain.schedule).addListener(onReminder);
    bus.addListener(CampusDomain.values, onWidget);
    bus.revision(CampusDomain.dormElectricity).addListener(onDormPage);
    bus.revision(CampusDomain.exam).addListener(onExam);
    addTearDown(() {
      bus.revision(CampusDomain.schedule).removeListener(onCalendar);
      bus.revision(CampusDomain.schedule).removeListener(onReminder);
      bus.removeListener(CampusDomain.values, onWidget);
      bus.revision(CampusDomain.dormElectricity).removeListener(onDormPage);
      bus.revision(CampusDomain.exam).removeListener(onExam);
    });

    bus.publish(CampusDomain.schedule);

    expect(calendar, 1);
    expect(reminder, 1);
    expect(widget, 1);
    expect(dormPage, 0);
    expect(exam, 0);
    expect(bus.revision(CampusDomain.exam).value, 0);
  });

  test('removing a listener detaches it', () {
    var calls = 0;
    void listener() => calls++;
    bus.revision(CampusDomain.grades).addListener(listener);
    bus.publish(CampusDomain.grades);
    bus.revision(CampusDomain.grades).removeListener(listener);
    bus.publish(CampusDomain.grades);

    expect(calls, 1);
  });
}
