import 'package:coad_customer_calls/features/business_cards/business_card_list_screen.dart';
import 'package:coad_customer_calls/features/business_licenses/business_license_list_screen.dart';
import 'package:flutter/material.dart';

/// 명함 수첩: [명함 | 사업자등록증] 탭
class BusinessBookScreen extends StatelessWidget {
  const BusinessBookScreen({super.key, this.initialTab = 0});

  /// 0 = 명함, 1 = 사업자등록증
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            '명함 수첩',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          centerTitle: true,
          backgroundColor: scheme.primary,
          foregroundColor: Colors.white,
          titleTextStyle: Theme.of(
            context,
          ).appBarTheme.titleTextStyle?.copyWith(color: Colors.white),
          iconTheme: const IconThemeData(color: Colors.white),
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            tabs: [
              Tab(text: '명함'),
              Tab(text: '사업자등록증'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _KeepAlive(child: BusinessCardListScreen(showAppBar: false)),
            _KeepAlive(child: BusinessLicenseListScreen()),
          ],
        ),
      ),
    );
  }
}

/// 탭을 오가도 목록·검색어가 남게 한다
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
