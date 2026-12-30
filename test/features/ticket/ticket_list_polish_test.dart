import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vcloud/features/ticket/application/ticket_controller.dart';
import 'package:vcloud/features/ticket/data/ticket_repository.dart';
import 'package:vcloud/features/ticket/presentation/ticket_list_screen.dart';
import 'package:vcloud/shared/models/ticket.dart';

void main() {
  test('sanitizeTicketDisplayText strips raw markdown emphasis markers', () {
    expect(
      sanitizeTicketDisplayText('Hiển thị tên trong phần *Cài đặt & Hồ sơ*'),
      'Hiển thị tên trong phần Cài đặt & Hồ sơ',
    );
    expect(sanitizeTicketDisplayText('**Khẩn**   `v1.0`'), 'Khẩn v1.0');
    expect(sanitizeTicketDisplayText('  Ticket thường  '), 'Ticket thường');
  });

  testWidgets('TicketListScreen renders compact emerald header and stripped markdown at 360x640', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime(2026, 12, 30);
    final mockTickets = [
      Ticket(
        id: '101',
        title: 'Hiển thị tên GenOffice trong phần *Cài đặt & Hồ sơ*',
        description: 'MetadataIP : 171.243.63.84',
        priority: TicketPriority.p1,
        status: TicketStatus.doing,
        createdBy: '1',
        assignedTo: '2',
        createdAt: now,
        updatedAt: now,
        partnerName: 'Trịnh Xuân Đạt',
        assignedUserName: 'Chau, Le Ba',
      ),
      Ticket(
        id: '102',
        title: 'Kiểm tra đồng bộ email',
        priority: TicketPriority.p3,
        status: TicketStatus.doing,
        createdBy: '1',
        assignedTo: '3',
        createdAt: now,
        updatedAt: now,
        partnerName: 'CÔNG TY ABC',
        assignedUserName: 'Ngô Tiến Tới',
      ),
    ];

    final router = GoRouter(
      initialLocation: '/tickets',
      routes: [
        GoRoute(
          path: '/tickets',
          builder: (_, _) => const TicketListScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ticketsProvider.overrideWith((ref) => Stream.value(mockTickets)),
          effectiveTicketsProvider.overrideWithValue(mockTickets),
          ticketSummaryProvider.overrideWith(
            (ref) async => const TicketSummary(
              openCount: 42,
              doneCount: 18,
              urgentCount: 5,
              totalCount: 60,
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hiển thị tên GenOffice trong phần Cài đặt & Hồ sơ'), findsOneWidget);
    expect(find.textContaining('*Cài đặt & Hồ sơ*'), findsNothing);
    expect(find.text('Chau, Le Ba'), findsOneWidget);
    expect(find.text('Ngô Tiến Tới'), findsOneWidget);
    expect(find.text('Tạo ticket'), findsOneWidget);
    // Shows exact server totals instead of loaded page count (2).
    expect(find.text('42 đang xử lý'), findsOneWidget);
    expect(find.text('5 khẩn cấp'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TicketListScreen hides partial counts when summary API is unavailable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime(2026, 12, 30);
    final mockTickets = [
      Ticket(
        id: '101',
        title: 'Ticket test fallback',
        priority: TicketPriority.p1,
        status: TicketStatus.doing,
        createdBy: '1',
        assignedTo: '2',
        createdAt: now,
        updatedAt: now,
      ),
    ];

    final router = GoRouter(
      initialLocation: '/tickets',
      routes: [
        GoRoute(
          path: '/tickets',
          builder: (_, _) => const TicketListScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ticketsProvider.overrideWith((ref) => Stream.value(mockTickets)),
          effectiveTicketsProvider.overrideWithValue(mockTickets),
          ticketSummaryProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ticket test fallback'), findsOneWidget);
    expect(find.text('Đang xử lý'), findsOneWidget); // Tab label only
    expect(find.text('1 đang xử lý'), findsNothing);
    expect(find.text('1 khẩn cấp'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('TicketSummary.fromMap parses numeric and string counts safely', () {
    final s = TicketSummary.fromMap({
      'open_count': 28,
      'done_count': '12',
      'urgent_count': 11,
      'total_count': 40,
    });
    expect(s.openCount, 28);
    expect(s.doneCount, 12);
    expect(s.urgentCount, 11);
    expect(s.totalCount, 40);
  });
}
