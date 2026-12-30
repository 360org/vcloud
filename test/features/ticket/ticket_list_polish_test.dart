import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vcloud/features/ticket/application/ticket_controller.dart';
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
    expect(tester.takeException(), isNull);
  });
}
