import 'package:flutter/widgets.dart';

import '../../core/auth/zhengfang_auth.dart';

/// 弹层是独立路由，底页清空数据时它仍可能持有上个账号的明细。
WidgetBuilder academicSheetBuilder(WidgetBuilder builder) {
  final auth = ZhengfangAuth.instance;
  final owner = auth.verifiedStudentId;
  return (context) => ListenableBuilder(
    listenable: auth,
    builder: (context, _) {
      if (owner == auth.verifiedStudentId) return builder(context);
      final route = ModalRoute.of(context)!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator!.removeRoute(route);
      });
      return const SizedBox.shrink();
    },
  );
}
