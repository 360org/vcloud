import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vcloud/core/api/odoo_api_client.dart';
import 'package:vcloud/core/theme/app_theme.dart';
import 'package:vcloud/features/activity/data/models/activity_item.dart';
import 'package:vcloud/features/activity/data/models/activity_type.dart';
import 'package:vcloud/features/activity/data/repositories/activity_repository.dart';
import 'package:vcloud/features/activity/presentation/screens/activity_center_screen.dart';
import 'package:vcloud/features/auth/presentation/login_screen.dart';
import 'package:vcloud/shared/widgets/ui_kit.dart';

class _FakeActivityRepository extends ActivityRepository {
  _FakeActivityRepository() : super(OdooApiClient());

  @override
  Future<List<ActivityType>> getActivityTypes() async => const <ActivityType>[];

  @override
  Future<List<ActivityItem>> getActivities({
    String filter = 'all',
    int? typeId,
    int limit = 50,
    int offset = 0,
  }) async =>
      const <ActivityItem>[];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Unslop UI/UX Polish Verification', () {
    test('AppColors & AppTextStyles enforce neutral surfaces and clean weights', () {
      expect(AppColors.bg, const Color(0xFFF6F7F8));
      expect(AppColors.darkBg, const Color(0xFF111315));
      expect(AppColors.darkSurface, const Color(0xFF181A1D));

      expect(AppTextStyles.tabularFigures, const [FontFeature.tabularFigures()]);
      expect(AppTextStyles.display.fontWeight, FontWeight.w600);
      expect(AppTextStyles.headline.fontWeight, FontWeight.w600);
      expect(AppTextStyles.title.fontWeight, FontWeight.w600);
      expect(AppTextStyles.subtitle.fontWeight, FontWeight.w500);

      expect(AppTextStyles.headline.letterSpacing, 0);
      expect(AppTextStyles.title.letterSpacing, 0);
      expect(AppTextStyles.subtitle.letterSpacing, 0);
      expect(AppTextStyles.label.letterSpacing, 0);
      expect(AppTextStyles.caption.letterSpacing, 0);
    });

    test('Light and dark themes use InkRipple instead of InkSparkle', () {
      final light = buildLightTheme();
      final dark = buildDarkTheme();
      expect(light.splashFactory, InkRipple.splashFactory);
      expect(dark.splashFactory, InkRipple.splashFactory);
    });

    testWidgets('GradientButton renders solid accent without colored neon glow', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: GradientButton(
              label: 'Lưu',
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Lưu'), findsOneWidget);
      final container = tester.widget<Container>(find.byType(Container).first);
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isNull);
      expect(decoration.color, AppColors.primary);
    });

    testWidgets('LoginScreen displays contextual title without waving emoji', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildLightTheme(),
            home: const LoginScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Đăng nhập'), findsWidgets);
      expect(find.text('Chào mừng trở lại 👋'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('ActivityCenterScreen uses status dots instead of colored dot emojis', (tester) async {
      final router = GoRouter(
        initialLocation: '/activities',
        routes: [
          GoRoute(
            path: '/activities',
            builder: (_, _) => const ActivityCenterScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(_FakeActivityRepository()),
          ],
          child: MaterialApp.router(
            theme: buildLightTheme(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tất cả'), findsOneWidget);
      expect(find.text('Quá hạn'), findsOneWidget);
      expect(find.text('Hôm nay'), findsOneWidget);
      expect(find.text('Sắp tới'), findsOneWidget);
      expect(find.text('🔴 Quá hạn'), findsNothing);
      expect(find.text('🟢 Hôm nay'), findsNothing);
      expect(find.text('🟡 Sắp tới'), findsNothing);
    });
  });
}
