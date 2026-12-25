import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/qzxy_bath/qzxy_bath_bills.dart';

void main() {
  group('账单列表解析', () {
    test('同时解析消费、充值 DTO 并按下账时间倒序', () {
      final bills = QzxyBathBill.listFromData({
        'records': [
          {
            'consumeBillDTO': {
              'orderId': '20261225220324',
              'consumeDate': '2026-12-25 22:03:24',
              'description': '热水-学生公寓HX6-1层-111房',
              'consumeMoney': '1.950',
              'preDeductMoney': '5.000',
              'consumeSceneType': 0,
              'tradeSettlement': 1,
              'runStatus': 1,
              'canComplain': 1,
            },
          },
          {
            'rechargeBillDTO': {
              'orderId': 'R20261220',
              'dealDate': '2026-12-20 10:00:00',
              'dealMoney': '15.00',
              'description': '微信充值',
            },
          },
        ],
      });
      expect(bills, hasLength(2));
      final consume = bills.first;
      expect(consume.kind, QzxyBathBillKind.consume);
      expect(consume.kindLabel, '消费');
      expect(consume.orderId, '20261225220324');
      expect(consume.amountText, '1.95');
      expect(consume.statusText, '已支付,已完成');
      expect(consume.consumeTypeText, '手机消费');
      expect(consume.titleText, '热水-学生公寓HX6-1层-111房');
      expect(consume.timeText, '2026-12-25 22:03:24');
      expect(consume.canAppeal, isTrue);

      final recharge = bills.last;
      expect(recharge.kind, QzxyBathBillKind.recharge);
      expect(recharge.kindLabel, '充值');
      expect(recharge.isConsume, isFalse);
      expect(recharge.amountText, '15.00');
      expect(recharge.statusText, '已入账');
      expect(recharge.titleText, '微信充值');
      expect(recharge.timeText, '2026-12-20 10:00:00');
      expect(recharge.canAppeal, isFalse);
    });

    test('数字金额按厘换算为元，字符串金额按元展示', () {
      final numeric = QzxyBathBill.fromEntry({
        'consumeBillDTO': {
          'orderId': 'N1',
          'consumeDate': '2026-12-25 22:03:24',
          'consumeMoney': 1950,
          'preDeductMoney': 5000,
          'upState': '1',
        },
      })!;
      expect(numeric.amountText, '1.95');
      expect(numeric.preDeductMoney, '5.00');
      expect(numeric.statusText, '已支付,已完成');
      expect(numeric.consumeTypeText, '手机消费');

      final text = QzxyBathBill.fromEntry({
        'orderId': 'T1',
        'consumeDate': '2026-12-25 22:03:24',
        'consumeMoney': '2.5',
      })!;
      expect(text.amountText, '2.50');
    });

    test('空 DTO、空对象和不含账单的列表不会生成幽灵账单', () {
      expect(QzxyBathBill.listFromData(null), isEmpty);
      expect(QzxyBathBill.listFromData({}), isEmpty);
      expect(QzxyBathBill.listFromData({'records': []}), isEmpty);
      expect(
        QzxyBathBill.listFromData({
          'list': [
            {'consumeBillDTO': {}},
            {},
            {'rechargeBillDTO': {}},
          ],
        }),
        isEmpty,
      );
      expect(
        QzxyBathBill.fromEntry({
          'consumeBillDTO': {},
          'rechargeBillDTO': {
            'orderId': 'R2',
            'dealDate': '2026-12-21 09:00:00',
            'dealMoney': '10.00',
          },
        })!.kind,
        QzxyBathBillKind.recharge,
      );
    });
  });

  group('账单详情解析', () {
    test('合并详情字段并格式化预扣、钱包支付和状态', () {
      final base = QzxyBathBill.fromEntry({
        'consumeBillDTO': {
          'orderId': '20261225220324',
          'consumeDate': '2026-12-25 22:03:24',
          'description': '热水-学生公寓HX6-1层-111房',
          'consumeMoney': '1.95',
        },
      })!;
      final detail = QzxyBathBillDetail.fromData({
        'consumeBillDTO': {
          'orderNo': '20261225220324',
          'description': '热水-学生公寓HX6-1层-111房',
          'consumeMoney': 1950,
          'originalConsumeMoney': 1950,
          'consumeMoneyReal': 1950,
          'consumeMoneyGiven': 0,
          'walletConsumeMoney': 1950,
          'preDeductMoney': 5000,
          'consumeDate': '2026-12-25 22:03:24',
          'uploadDate': '2026-12-25 22:13:00',
          'consumeSceneType': 0,
          'tradeSettlement': 1,
          'runStatus': 1,
          'canComplain': 1,
          'deviceSnCode': 'SN123',
        },
      }, base: base);
      expect(detail.orderNoText, '20261225220324');
      expect(detail.deviceText, '热水-学生公寓HX6-1层-111房');
      expect(detail.amountText, '1.95');
      expect(detail.orderAmountText, '1.95');
      expect(detail.payAmountText, '1.95');
      expect(detail.statusText, '已支付,已完成');
      expect(detail.consumeTypeText, '手机消费');
      expect(detail.consumeDateText, '2026-12-25 22:03:24');
      expect(detail.uploadDateText, '2026-12-25 22:13:00');
      expect(detail.hasPreDeduct, isTrue);
      expect(detail.preDeductText, '5.00元（已结算）');
      expect(detail.walletPayText, '1.95元（现金余额支付:1.95元，赠送余额支付:0.00元）');
      expect(detail.canAppeal, isTrue);
    });

    test('详情缺字段时回退到列表信息，canComplain 为 0 时不可申诉', () {
      final base = QzxyBathBill.fromEntry({
        'consumeBillDTO': {
          'orderId': 'O1',
          'consumeDate': '2026-12-20 20:00:00',
          'deviceDescription': '热水-测试房间',
          'consumeMoney': '1.20',
          'consumeMoneyReal': '1.20',
        },
      })!;
      final detail = QzxyBathBillDetail.fromData({
        'canComplain': 0,
      }, base: base);
      expect(detail.orderNoText, 'O1');
      expect(detail.deviceText, '热水-测试房间');
      expect(detail.amountText, '1.20');
      expect(detail.consumeDateText, '2026-12-20 20:00:00');
      expect(detail.hasPreDeduct, isFalse);
      expect(detail.canAppeal, isFalse);
      expect(detail.statusText, '已完成');
    });
  });

  group('申诉资格解析', () {
    test('errorCode 48 表示超过期限或已申诉', () {
      final check = qzxyBathParseAppealCheck(
        null,
        errorCode: 48,
        message: '已申诉',
      );
      expect(check.canAppeal, isFalse);
      expect(check.reason, contains('无法再次申诉'));
    });

    test('errorCode 0 且带数据表示可申诉', () {
      final check = qzxyBathParseAppealCheck([
        {'orderId': 'O1'},
      ], errorCode: 0);
      expect(check.canAppeal, isTrue);
      expect(check.records, hasLength(1));
    });

    test('无记录或其他错误均返回不可申诉原因', () {
      final empty = qzxyBathParseAppealCheck([], errorCode: 0);
      expect(empty.canAppeal, isFalse);
      expect(empty.reason, contains('没有找到'));

      final failed = qzxyBathParseAppealCheck(
        null,
        errorCode: 500,
        message: '服务繁忙',
      );
      expect(failed.canAppeal, isFalse);
      expect(failed.reason, '服务繁忙');
    });
  });
}
