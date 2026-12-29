import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/features/menu/application/menu_controller.dart';
import 'package:vcloud/features/menu/data/menu_item_model.dart';
import 'package:vcloud/features/menu/presentation/odoo_webview_screen.dart';
import 'package:vcloud/shared/widgets/app_scaffold.dart';

void main() {
  group('WebView Safe Optimizations (Batch 1)', () {
    test('01_isOdooAuthBridgeUrl recognizes both canonical and /vmobile alias', () {
      expect(
        isOdooAuthBridgeUrl('https://vuahethong.net/api/v1/mobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooAuthBridgeUrl('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooAuthBridgeUrl('https://vuahethong.net/VMOBILE/WEB/AUTH?token=xyz'),
        isTrue,
      );
      expect(isOdooAuthBridgeUrl('https://vuahethong.net/odoo/discuss'), isFalse);
      expect(isOdooAuthBridgeUrl(''), isFalse);
    });

    test('02_isOdooLoginRedirectUrl excludes /vmobile/web/auth alias', () {
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isFalse,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/api/v1/mobile/web/auth?handoff=abc'),
        isFalse,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/web/login?db=vuahethong_1212'),
        isTrue,
      );
      expect(
        isOdooLoginRedirectUrl('http://192.168.1.100:1910/web/database/selector'),
        isTrue,
      );
    });

    test('03_isOdooTechnicalRedirectForPop detects /vmobile/web/auth alias', () {
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/api/v1/mobile/web/auth?handoff=abc'),
        isTrue,
      );
      expect(
        isOdooTechnicalRedirectForPop('http://192.168.1.100:1910/odoo/project.task/42'),
        isFalse,
      );
    });

    test('04_isMainOdooClientUrl excludes /vmobile/web/auth alias', () {
      expect(
        isMainOdooClientUrl(
          'http://192.168.1.100:1910/vmobile/web/auth?handoff=abc',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        isFalse,
      );
      expect(
        isMainOdooClientUrl(
          'http://192.168.1.100:1910/odoo/discuss',
          baseUrl: 'http://192.168.1.100:1910',
        ),
        isTrue,
      );
    });

    test('05_standalone controller never clears shared cookie store', () {
      final authUri = Uri.parse('http://192.168.1.100:1910/api/v1/mobile/web/auth?token=abc');
      final webUri = Uri.parse('http://192.168.1.100:1910/odoo');

      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: false,
          targetUri: authUri,
          isSsoAuthenticated: false,
        ),
        isFalse,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: false,
          targetUri: webUri,
          isSsoAuthenticated: true,
        ),
        isFalse,
      );
    });

    test('06_pool controller clears cookies only for auth bridge or unauthenticated SSO', () {
      final authUri = Uri.parse('http://192.168.1.100:1910/api/v1/mobile/web/auth?token=abc');
      final aliasAuthUri = Uri.parse('http://192.168.1.100:1910/vmobile/web/auth?handoff=abc');
      final webUri = Uri.parse('http://192.168.1.100:1910/odoo');

      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: authUri,
          isSsoAuthenticated: true,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: aliasAuthUri,
          isSsoAuthenticated: true,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: webUri,
          isSsoAuthenticated: false,
        ),
        isTrue,
      );
      expect(
        shouldClearCookiesOnControllerInit(
          bindToPoolCallbacks: true,
          targetUri: webUri,
          isSsoAuthenticated: true,
        ),
        isFalse,
      );
    });

    test('07_isStrictSameOdooOrigin normalizes default ports 80 and 443', () {
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('https://vuahethong.net:443/odoo'),
          'https://vuahethong.net',
        ),
        isTrue,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('http://example.com:80/web'),
          'http://example.com',
        ),
        isTrue,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('http://192.168.1.100:1912/websocket'),
          'http://192.168.1.100:1910',
        ),
        isFalse,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('https://vuahethong.net/odoo'),
          'http://vuahethong.net',
        ),
        isFalse,
      );
      expect(
        isStrictSameOdooOrigin(
          Uri.parse('ftp://vuahethong.net/odoo'),
          'https://vuahethong.net',
        ),
        isFalse,
      );
    });

    test('08_buildOdooNativeOptimizationCss removes ineffective font-display rule on wildcard', () {
      expect(buildOdooNativeOptimizationCss(isDark: false), isNot(contains('font-display')));
      expect(buildOdooNativeOptimizationCss(isDark: true), isNot(contains('font-display')));
    });

    test('09_getMinifiedOdooNativeOptimizationCss strips CSS comments and stays valid', () {
      final minLight = getMinifiedOdooNativeOptimizationCss(isDark: false);
      final minDark = getMinifiedOdooNativeOptimizationCss(isDark: true);

      expect(minLight, isNot(contains('/*')));
      expect(minLight, isNot(contains('*/')));
      expect(minDark, isNot(contains('/*')));
      expect(minDark, isNot(contains('*/')));
      expect(minLight, contains('body::before'));
      expect(minDark, contains('--body-bg: #0F1729 !important;'));
      expect(minLight.startsWith(' '), isFalse);
      expect(minLight.endsWith(' '), isFalse);
    });

    test('10_getMinifiedOdooNativeOptimizationCss shrinks payload versus raw CSS', () {
      final rawLight = buildOdooNativeOptimizationCss(isDark: false);
      final minLight = getMinifiedOdooNativeOptimizationCss(isDark: false);
      final rawDark = buildOdooNativeOptimizationCss(isDark: true);
      final minDark = getMinifiedOdooNativeOptimizationCss(isDark: true);

      expect(minLight.length, lessThan(rawLight.length * 0.85));
      expect(minDark.length, lessThan(rawDark.length * 0.90));
    });

    test('11_extractUrlOriginKey normalizes scheme, host, and default ports', () {
      expect(
        extractUrlOriginKey('https://VuaHeThong.net/odoo/discuss'),
        equals('https://vuahethong.net:443'),
      );
      expect(
        extractUrlOriginKey('http://192.168.1.100:1910/web/login'),
        equals('http://192.168.1.100:1910'),
      );
      expect(
        extractUrlOriginKey('http://example.com:80/web'),
        equals('http://example.com:80'),
      );
      expect(extractUrlOriginKey('about:blank'), isNull);
      expect(extractUrlOriginKey('javascript:void(0)'), isNull);
    });

    test('12_serverCssErrorOrigins tracks persistent server CSS failures per origin', () {
      OdooWebViewScreen.resetServerCssErrorOrigins();
      const lanOrigin = 'http://192.168.1.100:1910';
      const prodOrigin = 'https://vuahethong.net:443';

      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isFalse);
      OdooWebViewScreen.markServerCssErrorOrigin(lanOrigin);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isTrue);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(prodOrigin), isFalse);

      OdooWebViewScreen.clearServerCssErrorOrigin(lanOrigin);
      expect(OdooWebViewScreen.isServerCssErrorOrigin(lanOrigin), isFalse);
    });

    test('13_resolveLightweightPrewarmUrl prioritizes project_todo over Discuss and native apps', () {
      const apps = [
        AppMenuItem(id: 87, name: 'Thảo luận', xmlid: 'mail.menu_root_discuss', actionId: 110, isNative: true, nativeRoute: '/chat'),
        AppMenuItem(id: 95, name: 'Lịch', xmlid: 'calendar.mail_menu_calendar', actionId: 133, webUrl: '/web#action=133&menu_id=95'),
        AppMenuItem(id: 379, name: 'Bảng chấm công', xmlid: 'hr_timesheet.timesheet_menu_root', actionId: 582, isNative: true, nativeRoute: '/timesheet'),
        AppMenuItem(id: 307, name: 'Hỗ trợ', xmlid: 'helpdesk.menu_helpdesk_root', actionId: 491, isNative: true, nativeRoute: '/tickets'),
        AppMenuItem(id: 1447, name: 'Việc cần làm', xmlid: 'project_todo.menu_todo_todos', actionId: 1938, webUrl: '/web#action=1938&menu_id=1447'),
      ];
      expect(
        resolveLightweightPrewarmUrl(apps: apps, bookmarkedIds: {95}),
        equals('/web#action=1938&menu_id=1447'),
      );
    });

    test('14_resolveLightweightPrewarmUrl picks bookmarked non-native app when project_todo absent', () {
      const apps = [
        AppMenuItem(id: 87, name: 'Thảo luận', xmlid: 'mail.menu_root_discuss', actionId: 110),
        AppMenuItem(id: 95, name: 'Lịch', xmlid: 'calendar.mail_menu_calendar', actionId: 133, webUrl: '/web#action=133&menu_id=95'),
        AppMenuItem(id: 286, name: 'CRM', xmlid: 'crm.crm_menu_root', actionId: 441, webUrl: '/web#action=441&menu_id=286'),
      ];
      expect(
        resolveLightweightPrewarmUrl(apps: apps, bookmarkedIds: {286}),
        equals('/web#action=441&menu_id=286'),
      );
    });

    test('15_resolveLightweightPrewarmUrl skips Discuss/Timesheet/Ticket/CircleProfile even if not marked native', () {
      const apps = [
        AppMenuItem(id: 87, name: 'Thảo luận', xmlid: 'mail.menu_root_discuss', actionId: 110),
        AppMenuItem(id: 379, name: 'Bảng chấm công', xmlid: 'hr_timesheet.timesheet_menu_root', actionId: 582),
        AppMenuItem(id: 307, name: 'Hỗ trợ', xmlid: 'helpdesk.menu_helpdesk_root', actionId: 491),
        AppMenuItem(id: 1553, name: 'Circle Leadership', xmlid: 'circle_leadership_profile.menu_circle_root', actionId: 2681),
        AppMenuItem(id: 95, name: 'Lịch', xmlid: 'calendar.mail_menu_calendar', actionId: 133),
      ];
      expect(
        resolveLightweightPrewarmUrl(apps: apps),
        equals('/web#action=133&menu_id=95'),
      );
    });

    test('16_resolveLightweightPrewarmUrl falls back to /web when no webview apps exist', () {
      expect(resolveLightweightPrewarmUrl(apps: const []), equals('/web'));
      const nativeOnly = [
        AppMenuItem(id: 87, name: 'Thảo luận', xmlid: 'mail.menu_root_discuss', isNative: true, nativeRoute: '/chat'),
      ];
      expect(resolveLightweightPrewarmUrl(apps: nativeOnly), equals('/web'));
    });

    test('17_buildOdooNativeOptimizationCss hides Odoo navbar cleanly so Native Flutter sub-menu bar replaces it', () {
      final light = buildOdooNativeOptimizationCss(isDark: false);
      final dark = buildOdooNativeOptimizationCss(isDark: true);

      for (final css in [light, dark]) {
        expect(css, contains('.o_main_navbar'));
        expect(css, contains('header.o_navbar'));
        expect(css, contains('.o_menu_systray'));
        expect(css, contains('display: none !important;'));
        expect(css, contains('flex: 1 1 auto !important;'));
      }
    });

    test('18_parseOdooSubMenuJson parses direct list and double-encoded JSON from Android WebView', () {
      const sample = '[{"id":211,"name":"Tổng quan","actionId":284,"children":[]},{"id":206,"name":"Sản phẩm","actionId":null,"children":[{"id":208,"name":"Sản phẩm","actionId":316,"children":[]}]}]';
      final parsed1 = parseOdooSubMenuJson(sample);
      expect(parsed1.length, equals(2));
      expect(parsed1[0].name, equals('Tổng quan'));
      expect(parsed1[0].hasChildren, isFalse);
      expect(parsed1[1].name, equals('Sản phẩm'));
      expect(parsed1[1].hasChildren, isTrue);
      expect(parsed1[1].children.first.actionId, equals(316));

      final doubleEncoded = '"${sample.replaceAll('"', '\\"')}"';
      final parsed2 = parseOdooSubMenuJson(doubleEncoded);
      expect(parsed2.length, equals(2));
      expect(parsed2[1].children.first.id, equals(208));
    });

    test('19_parseOdooSubMenuJson safely ignores malformed or empty payloads', () {
      expect(parseOdooSubMenuJson(null), isEmpty);
      expect(parseOdooSubMenuJson(''), isEmpty);
      expect(parseOdooSubMenuJson('null'), isEmpty);
      expect(parseOdooSubMenuJson('{bad json'), isEmpty);
      expect(parseOdooSubMenuJson('[{"id":0,"name":"Invalid"},{"id":12,"name":""}]'), isEmpty);
    });

    test('20_buildOdooNativeOptimizationCss prevents stock overview label/count overlap', () {
      final css = buildOdooNativeOptimizationCss(isDark: false);
      expect(css, contains('flex-direction: column !important;'));
      expect(css, contains('.stock-overview-links > .row > a'));
      expect(css, contains('justify-content: space-between !important;'));
      expect(css, contains('margin-left: 0 !important;'));
      expect(css, contains('margin-left: auto !important;'));
      expect(css, contains('text-overflow: ellipsis !important;'));
      expect(css, contains('white-space: nowrap !important;'));
      expect(css, contains('flex: 1 1 0% !important;'));
    });

    test('21_OdooWebViewScreen.shouldShowStepBack matches _handlePop semantics', () {
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: false,
          hasController: true,
          initialTargetSettled: true,
          userInSessionNavSteps: 1,
          canWebViewGoBack: true,
        ),
        isTrue,
      );
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: false,
          hasController: true,
          initialTargetSettled: true,
          userInSessionNavSteps: 1,
          canWebViewGoBack: false,
        ),
        isFalse,
      );
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: false,
          hasController: true,
          initialTargetSettled: true,
          userInSessionNavSteps: 0,
          canWebViewGoBack: true,
        ),
        isFalse,
      );
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: false,
          hasController: true,
          initialTargetSettled: false,
          userInSessionNavSteps: 2,
          canWebViewGoBack: true,
        ),
        isFalse,
      );
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: true,
          hasController: true,
          initialTargetSettled: true,
          userInSessionNavSteps: 2,
          canWebViewGoBack: true,
        ),
        isFalse,
      );
      expect(
        OdooWebViewScreen.shouldShowStepBack(
          isWeb: false,
          hasController: false,
          initialTargetSettled: true,
          userInSessionNavSteps: 2,
          canWebViewGoBack: true,
        ),
        isFalse,
      );
    });

    test('22_AppScaffold.resolveActionIconSize keeps leading and action icons symmetric', () {
      expect(AppScaffold.resolveActionIconSize(320), equals(16.0));
      expect(AppScaffold.resolveActionIconSize(390), equals(18.0));
      expect(AppScaffold.resolveActionIconSize(600), equals(20.0));
      expect(AppScaffold.resolveActionIconSize(900), equals(20.0));
    });

    test('23_buildOdooNativeOptimizationCss fixes mobile bottom sheet clipping and toolbar wrapping', () {
      final css = buildOdooNativeOptimizationCss(isDark: false);
      expect(css, contains('.o_bottom_sheet .o_bottom_sheet_spacer'));
      expect(css, contains('height: calc(100% - var(--sheet-height, 50%)) !important;'));
      expect(css, contains('--dropdown-item-padding-y: 11px !important;'));
      expect(css, contains('.o_control_panel_main_buttons .btn'));
      expect(css, contains('min-height: 32px !important;'));
      expect(css, contains('.o_office_mail_dashboard .o_dashboard_provider_tabs'));
      expect(css, contains('overflow-x: auto !important;'));
      expect(css, contains('min-width: 520px !important;'));
    });

    test('24_buildOdooNativeOptimizationCss handles list scroll, monetary wrap, ribbon/⋮ clearance, and nocontent padding', () {
      final css = buildOdooNativeOptimizationCss(isDark: false);
      expect(css, contains('.o_list_renderer .o_list_table'));
      expect(css, contains('width: max-content !important;'));
      expect(css, contains('.o_kanban_record .d-flex:has(.o_field_monetary)'));
      expect(css, contains('.o_kanban_record:has(.ribbon) .o_dropdown_kanban'));
      expect(css, contains('.o_view_nocontent .o_nocontent_help'));
    });

    test('25_buildOdooCompatibilityPolyfillJs provides Object.groupBy and Array.prototype.toSorted', () {
      final js = buildOdooCompatibilityPolyfillJs();
      expect(js, contains("typeof Object.groupBy !== 'function'"));
      expect(js, contains("Object.defineProperty(Object, 'groupBy'"));
      expect(js, contains('Object.create(null)'));
      expect(js, contains("typeof Array.prototype.toSorted !== 'function'"));
      expect(js, contains("Object.defineProperty(Array.prototype, 'toSorted'"));
    });
  });
}
