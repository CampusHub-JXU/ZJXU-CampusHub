import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/auth/academic_evaluation.dart';

void main() {
  group('AcademicEvaluation', () {
    test('识别强制评教入口路径与跳转 Location', () {
      const entry = 'https://jwzx.zjxu.edu.cn/jwglxt/xtgl/index_initMenu.html';
      expect(
        AcademicEvaluation.isEvaluationUrl(
          Uri.parse(
            'https://jwzx.zjxu.edu.cn/jwglxt/xspjgl/xspj_cxXspjIndex.html',
          ),
        ),
        isTrue,
      );
      expect(
        AcademicEvaluation.isEvaluationLocation(
          requestUri: Uri.parse(entry),
          location: '/jwglxt/xspjgl/xspj_cxXspjIndex.html?gnmkdm=index',
        ),
        isTrue,
      );
      expect(
        AcademicEvaluation.isEvaluationLocation(
          requestUri: Uri.parse(entry),
          location:
              'https://evil.example.com/jwglxt/xspjgl/xspj_cxXspjIndex.html',
        ),
        isFalse,
      );
    });

    test('wp=0 表示全部已提交，不把入口重定向当作未完成', () {
      expect(
        AcademicEvaluation.isEvaluationCompleted(
          pendingCount: 0,
          hasPendingRows: false,
        ),
        isTrue,
      );
      expect(
        AcademicEvaluation.isEvaluationCompleted(
          pendingCount: 3,
          hasPendingRows: true,
        ),
        isFalse,
      );
      expect(
        AcademicEvaluation.isEvaluationCompleted(hasPendingRows: true),
        isFalse,
      );
      expect(
        AcademicEvaluation.isEvaluationCompleted(allRowsSubmitted: true),
        isTrue,
      );
      expect(AcademicEvaluation.isEvaluationCompleted(), isNull);
    });

    test('正常学生菜单含评教链接不会被误判为评教拦截页', () {
      const menuHtml =
          '<html><a href="/jwglxt/xtgl/index_initMenu.html?jsdm=xs">首页</a>'
          '<a href="/jwglxt/xspjgl/xspj_cxXspjIndex.html">学生评教</a></html>';
      expect(AcademicEvaluation.looksLikeEvaluationHtml(menuHtml), isFalse);
    });
  });
}
