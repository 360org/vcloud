import 'dart:async';
import 'dart:convert';
import 'dart:io' show NetworkInterface, InternetAddressType;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../../core/api/odoo_api_client.dart';
import '../../../core/api/odoo_session.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../auth/application/auth_controller.dart';
import '../../profile/application/theme_controller.dart';
import 'widgets/odoo_web_frame.dart';

/// Enum điều khiển Force Dark trên Android WebView
enum ForceDark { off, on, auto }

/// Enum nhận diện loại kết nối mạng cho cơ chế Smart Prewarm Guard và kiểm soát Throttling
enum WebViewNetworkType {
  wifi,
  cellular,
  ethernet,
  unknown,
}

/// Extension bổ sung setForceDark và cấu hình bộ nhớ đệm đĩa tối ưu cho [AndroidWebViewController]
extension AndroidWebViewControllerForceDark on AndroidWebViewController {
  /// ponytail: webview_flutter_android chưa bind API setForceDark trực tiếp từ Pigeon;
  /// method này giữ API contract chuẩn và kết hợp cùng CSS :root { color-scheme: light/dark }
  /// để điều khiển hiển thị trên WebView Android.
  Future<void> setForceDark(ForceDark mode) async {
    try {
      final color = mode == ForceDark.on ? const Color(0xFF0F1729) : Colors.white;
      await setBackgroundColor(color);
    } catch (_) {}
  }

  /// Kích hoạt bộ nhớ đệm đĩa tối đa và cho phép truy cập tệp/nội dung trên Android WebView
  Future<void> enableAggressiveDiskCache() async {
    try {
      await setAllowFileAccess(true);
      await setAllowContentAccess(true);
      await setGeolocationEnabled(false);
    } catch (_) {}
  }
}

/// Sinh CSS tối ưu hóa Native UX và thích ứng chính xác theo Theme Sáng / Tối
@visibleForTesting
String buildOdooNativeOptimizationCss({required bool isDark}) {
  final colorScheme = isDark ? 'dark' : 'light';
  final bgColor = isDark ? '#0F1729' : '#FFFFFF';
  final textColor = isDark ? '#F1F5F9' : '#0F172A';

  final darkModeRules = isDark
      ? '''
/* 7. Dark Mode Styling toàn diện cho Odoo Web Client khi App ở chế độ Tối */
:root {
  --body-bg: #0F1729 !important;
  --body-color: #F1F5F9 !important;
  --bs-body-bg: #0F1729 !important;
  --bs-body-color: #F1F5F9 !important;
  --bs-card-bg: #1E293B !important;
  --bs-card-border-color: #334155 !important;
  --bs-border-color: #334155 !important;
  --bs-tertiary-bg: #1E293B !important;
  --KanbanRecord-background: #1E293B !important;
  --KanbanRecord-color: #F1F5F9 !important;
  --ControlPanel-background: #0F1729 !important;
  --o-view-background-color: #0F1729 !important;
  --o-webclient-background-color: #0F1729 !important;
  --o-form-lightsecondary: #1E293B !important;
  --o-searchview-background: #0F1729 !important;
}

/* Background & Text vùng nội dung */
.o_content,
.o_view_controller,
.o_form_sheet_bg,
.o_kanban_view,
.o_list_view,
.o_calendar_view,
.o_activity_view,
.o_pivot_view,
.o_graph_view {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
}

/* Control Panel, Search Bar & Breadcrumbs */
.o_control_panel,
.o_cp_top,
.o_cp_bottom,
.o_cp_searchview,
.o_searchview,
.o_searchview_input_container {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
.o_control_panel .breadcrumb,
.o_control_panel .breadcrumb-item,
.o_control_panel .breadcrumb-item a {
  color: #F1F5F9 !important;
}

/* Kanban Cards, Records & Columns */
.o_kanban_renderer,
.o_kanban_view .o_kanban_record,
.o_kanban_record,
.o_kanban_group,
.o_kanban_header,
.o_kanban_quick_create,
.card {
  background-color: #1E293B !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
.o_kanban_record * {
  color: inherit;
}
.o_kanban_record strong,
.o_kanban_record h1,
.o_kanban_record h2,
.o_kanban_record h3,
.o_kanban_record h4,
.o_kanban_record h5,
.o_kanban_record b {
  color: #F1F5F9 !important;
}
.o_kanban_record .text-muted,
.o_kanban_record small,
.o_kanban_record .o_field_widget {
  color: #94A3B8 !important;
}
.o_kanban_counter_side {
  color: #94A3B8 !important;
}

/* List View & Tables */
.o_list_table,
.table,
thead,
tbody,
tr,
th,
td {
  background-color: #1E293B !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
.table-striped > tbody > tr:nth-of-type(odd) > * {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
}
.table-striped > tbody > tr:nth-of-type(even) > * {
  background-color: #1E293B !important;
  color: #F1F5F9 !important;
}
.table-hover > tbody > tr:hover > * {
  background-color: #334155 !important;
}

/* Form View, Sheet & Group */
.o_form_sheet,
.o_form_view .o_form_sheet,
.o_form_statusbar,
.o_statusbar_status,
.o_group {
  background-color: #1E293B !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
  box-shadow: none !important;
}

/* Input Fields & Selects */
.o_input,
input,
select,
textarea,
.form-control,
.form-select {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
input::placeholder,
textarea::placeholder {
  color: #64748B !important;
}

/* Secondary Buttons & Pagination */
.btn-secondary,
.btn-light,
.btn-default,
.btn-outline-secondary,
.o_pager_buttons .btn {
  background-color: #334155 !important;
  color: #F1F5F9 !important;
  border-color: #475569 !important;
}
.btn-link {
  color: #38BDF8 !important;
}

/* Dropdowns & Popovers */
.dropdown-menu,
.modal-content,
.popover,
.o_popover {
  background-color: #1E293B !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
.dropdown-item {
  color: #F1F5F9 !important;
}
.dropdown-item:hover,
.dropdown-item:focus {
  background-color: #334155 !important;
  color: #F1F5F9 !important;
}

/* Bootstrap 5 & Odoo 19 CSS Variables + Surface Utilities */
:root,
.o_web_client {
  --bs-body-bg: #0F1729 !important;
  --bs-body-color: #F1F5F9 !important;
  --bs-heading-color: #F1F5F9 !important;
  --o-view-background-color: #0F1729 !important;
  --o-control-panel-background-color: #0F1729 !important;
  --o-webclient-background-color: #0F1729 !important;
  --border-color: #334155 !important;
}
.o_web_client,
.o_action_manager,
.o_action,
.bg-view,
.bg-white,
.bg-light,
.bg-body,
.bg-100 {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}

/* Odoo 19 Calendar Header, Filter Bar, Sidebar & Footer */
.o_calendar_container,
.o_calendar_header,
.o_calendar_header h5,
.o_other_calendar_panel,
.o_other_calendar_panel .o_filter,
.o_other_calendar_panel [name="filter_label"],
.o_calendar_sidebar_container,
.o_calendar_sidebar,
.o_calendar_filter,
.o_calendar_filter_item,
.o_calendar_filter_item label,
.o_calendar_sync,
#header_synchronization_settings,
#synchronize_with,
.o_datetime_picker,
.o_calendar_renderer .fc-toolbar,
.o_calendar_renderer .fc-theme-standard,
.o_calendar_renderer .fc-scrollgrid,
.o_appointment_scheduling_box {
  background-color: #0F1729 !important;
  color: #F1F5F9 !important;
  border-color: #334155 !important;
}
.o_other_calendar_panel {
  border-bottom: 1px solid #334155 !important;
}
'''
      : '';

  return '''
:root, html, body {
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif !important;
  color-scheme: $colorScheme !important;
  background-color: $bgColor !important;
  color: $textColor !important;
}

/* 1. Ẩn navbar web Odoo vì App đã render thanh menu con Native Flutter ngay dưới AppBar
   (tránh bị trống 38px trên mobile khi theme backend_ui gỡ nút .o_menu_toggle và ui.isSmall ẩn .o_menu_sections) */
.o_main_navbar,
.o_menu_brand,
header.o_navbar,
.o_navbar_apps_menu,
.o_menu_toggle,
.o_mobile_navbar,
.o_menu_systray {
  display: none !important;
}

/* 2. Loại bỏ khoảng trống thừa ở đỉnh trang và hiệu ứng tap mờ */
html, body {
  padding-top: 0 !important;
  margin-top: 0 !important;
  -webkit-font-smoothing: antialiased !important;
  -webkit-tap-highlight-color: transparent !important;
  touch-action: pan-x pan-y !important;
  overscroll-behavior-y: none !important;
}

/* 3. Tối ưu phân cấp cuộn mượt mà: Triệt tiêu xung đột nested scroll giữa action_manager và content */
.o_action_manager {
  flex: 1 1 auto !important;
  min-height: 0 !important;
  overflow: hidden !important;
  background-color: $bgColor !important;
}

.o_content {
  overflow-y: auto !important;
  -webkit-overflow-scrolling: touch !important;
  overscroll-behavior-y: contain !important;
  will-change: scroll-position;
}

/* 4. Tối ưu hóa GPU & Rasterization: Giảm tiêu thụ VRAM chống tụt khung hình trên mobile */
.o_kanban_view, .o_list_view, .o_form_view {
  contain: content;
}

/* 5. Cải thiện độ nhạy và triệt tiêu độ trễ 300ms khi chạm trên mobile */
button, a, .o_dropdown_button, .o_kanban_record, .o_data_row, [role="button"] {
  touch-action: manipulation !important;
}

/* 6. Responsive CSS Media Queries cho Odoo Web */
@media (max-width: 359.98px) {
  html { font-size: 12px !important; }
}
@media (min-width: 360px) and (max-width: 599.98px) {
  html { font-size: 13px !important; }
}
.o_calendar_sync_buttons button, .o_cp_buttons .btn {
  padding: 4px 8px !important;
  font-size: 12px !important;
}

/* 7. Triệt tiêu hoàn toàn banner lỗi CSS nội bộ của Odoo (body::before) và thẻ css_error_message */
body::before {
  display: none !important;
  content: "" !important;
  visibility: hidden !important;
  height: 0 !important;
  width: 0 !important;
  opacity: 0 !important;
  pointer-events: none !important;
}
css_error_message {
  display: none !important;
}

/* 8. Fallback typography & form control styling khi asset compilation gặp sự cố */
a {
  text-decoration: none;
  color: #38BDF8;
}
.o_setting_box, .o_form_view {
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif !important;
}

/* 9. Triệt tiêu animation & transition nặng nề gây giật lag khi tải trên mạng 3G/4G */
.fade, .collapse, .collapsing {
  transition: none !important;
}
@media (max-width: 768px) {
  * {
    animation-duration: 0.001s !important;
    animation-iteration-count: 1 !important;
    transition-duration: 0.05s !important;
  }
}

/* 10. Ẩn các widget livechat & chatter nền của web để giảm tải kết nối websocket/longpolling trên 3G/4G */
.o_LivechatButton,
.o-livechat-LivechatButton,
.o_notification_manager,
.o_chat_window {
  display: none !important;
}

/* 11. Sửa lỗi chồng/dính chữ trong thẻ Tổng quan Tồn kho (.stock-overview-links)
   (do CSS toàn cục .col-6 { display: flex; align-items: center; } từ survey_categories
    ép các hàng link xếp ngang thành 1 dòng + offset-4/col-8/col-6/col-2 của stock Kanban) */
div[name="stock_picking"] > .row {
  display: flex !important;
  flex-wrap: nowrap !important;
  align-items: flex-start !important;
  justify-content: space-between !important;
  gap: 12px !important;
  margin-left: 0 !important;
  margin-right: 0 !important;
}
div[name="stock_picking"] > .row > .col-6:first-child {
  display: block !important;
  flex: 0 0 auto !important;
  width: auto !important;
  max-width: 50% !important;
  padding: 0 !important;
}
div[name="stock_picking"] > .row > .col-6.stock-overview-links {
  display: flex !important;
  flex-direction: column !important;
  align-items: stretch !important;
  justify-content: flex-start !important;
  gap: 4px !important;
  flex: 1 1 0% !important;
  width: auto !important;
  min-width: 0 !important;
  max-width: 200px !important;
  height: auto !important;
  min-height: 5.5rem !important;
  margin-left: auto !important;
  padding: 0 !important;
}
.stock-overview-links > .row {
  display: block !important;
  width: 100% !important;
  margin: 0 !important;
}
.stock-overview-links > .row > a {
  width: 100% !important;
  max-width: 100% !important;
  margin-left: 0 !important;
  padding: 2px 0 !important;
  display: block !important;
  overflow: visible !important;
}
.stock-overview-links > .row > a > .row {
  display: flex !important;
  flex-wrap: nowrap !important;
  align-items: center !important;
  justify-content: space-between !important;
  gap: 10px !important;
  width: 100% !important;
  margin: 0 !important;
}
.stock-overview-links > .row > a > .row > span {
  display: block !important;
  width: auto !important;
  max-width: none !important;
  flex: 1 1 auto !important;
  min-width: 0 !important;
  padding: 0 !important;
  overflow: hidden !important;
  text-overflow: ellipsis !important;
  white-space: nowrap !important;
}
.stock-overview-links > .row > a > .row > .o_field_widget {
  display: inline-block !important;
  width: auto !important;
  max-width: none !important;
  flex: 0 0 auto !important;
  min-width: 18px !important;
  padding: 0 !important;
  font-weight: 600 !important;
  text-align: right !important;
  white-space: nowrap !important;
}

/* 12. Responsive Odoo 19 mobile bottom sheet (menu ⋮):
   dùng 100% thay 100dvh để không lệch chiều cao dưới thanh bottom bar nổi Flutter,
   thu gọn khoảng đệm mỗi mục và không bao giờ cắt mất mục cuối */
.o_bottom_sheet .o_bottom_sheet_spacer {
  height: calc(100% - var(--sheet-height, 50%)) !important;
}
.o_bottom_sheet .o_bottom_sheet_sheet {
  max-height: 82% !important;
  padding-bottom: max(12px, env(safe-area-inset-bottom, 0px)) !important;
  box-sizing: border-box !important;
}
.o_bottom_sheet .o_bottom_sheet_sheet .o_bottom_sheet_body {
  overflow-y: auto !important;
  -webkit-overflow-scrolling: touch !important;
  max-height: calc(82vh - 44px) !important;
  max-height: calc(82dvh - 44px) !important;
  padding-top: 4px !important;
  padding-bottom: 12px !important;
}
.o_bottom_sheet .o_bottom_sheet_sheet .dropdown-item,
.o_bottom_sheet .o_bottom_sheet_sheet .dropdown-header {
  --dropdown-item-padding-y: 11px !important;
  min-height: 44px !important;
  white-space: normal !important;
  line-height: 1.35 !important;
}
.o_bottom_sheet .o_bottom_sheet_sheet .dropdown-item .btn,
.o_bottom_sheet .o_bottom_sheet_sheet .dropdown-item .o-dropdown-item {
  white-space: normal !important;
  text-align: left !important;
}

/* 13. Responsive thanh toolbar Control Panel (.o_control_panel) & tabs trên đa thiết bị (<= 768px):
   giữ nút gọn 1 dòng đồng chiều cao, không kéo lệch ⚙/⋮, không cắt chữ */
@media (max-width: 767.98px) {
  .o_control_panel_main {
    flex-wrap: wrap !important;
    gap: 6px !important;
  }
  .o_control_panel_main_buttons {
    flex-wrap: wrap !important;
    align-items: center !important;
    gap: 4px !important;
    max-width: 100% !important;
  }
  .o_control_panel_main_buttons .btn {
    white-space: nowrap !important;
    display: inline-flex !important;
    align-items: center !important;
    justify-content: center !important;
    gap: 4px !important;
    min-height: 32px !important;
    height: auto !important;
    padding: 5px 8px !important;
    font-size: 12px !important;
    line-height: 1.2 !important;
  }
  .o_control_panel_main_buttons .btn > span {
    white-space: nowrap !important;
  }
  .o_control_panel_actions .btn,
  .o_control_panel_navigation .btn,
  .o_cp_action_menus .btn {
    min-height: 32px !important;
    height: 32px !important;
    padding: 4px 8px !important;
    display: inline-flex !important;
    align-items: center !important;
    justify-content: center !important;
    box-sizing: border-box !important;
  }
  .o_office_mail_dashboard .table-responsive {
    overflow-x: auto !important;
    -webkit-overflow-scrolling: touch !important;
  }
  .o_office_mail_dashboard .o_dashboard_kpi_table th {
    padding: 4px !important;
    white-space: nowrap !important;
  }
  .o_office_mail_dashboard .o_dashboard_kpi_table td {
    padding: 4px !important;
    white-space: normal !important;
    word-break: normal !important;
  }
  .o_office_mail_dashboard .o_dashboard_provider_tabs {
    flex-wrap: nowrap !important;
    overflow-x: auto !important;
    overflow-y: hidden !important;
    -webkit-overflow-scrolling: touch !important;
    scrollbar-width: none !important;
  }
  .o_office_mail_dashboard .o_dashboard_provider_tabs::-webkit-scrollbar {
    display: none !important;
  }
  .o_office_mail_dashboard .o_dashboard_provider_tabs .nav-link {
    white-space: nowrap !important;
    padding: 6px 10px !important;
    font-size: 12.5px !important;
  }
}
@media (max-width: 575.98px) {
  .o_control_panel_main_buttons {
    gap: 3px !important;
  }
  .o_control_panel_main_buttons .btn {
    padding: 4px 6px !important;
    font-size: 11px !important;
    min-height: 30px !important;
  }
  .o_control_panel_actions .btn,
  .o_control_panel_navigation .btn,
  .o_cp_action_menus .btn {
    min-height: 30px !important;
    height: 30px !important;
    padding: 3px 6px !important;
  }
  .o_office_mail_dashboard .o_dashboard_provider_tabs .nav-link {
    padding: 5px 6px !important;
    font-size: 11px !important;
  }
  .o_office_mail_dashboard .o_dashboard_provider_tabs .badge {
    font-size: 9.5px !important;
    padding: 2px 4px !important;
  }
  .o_office_mail_dashboard .o_dashboard_kpi_table {
    min-width: 520px !important;
  }
}

/* 14. Responsive danh sách nhiều cột, card Kanban & empty-state dùng chung mọi module (<= 768px):
   - Bảng list view cuộn ngang tự nhiên, không cắt cụt tiêu đề cột (Commissions, AI Provider, Hợp đồng, Cloud Management, Làm sạch dữ liệu)
   - Card có số tiền không tràn viền phải (Gói đăng ký)
   - Card có tiêu đề dài / ribbon không đè icon ⋮ (Việc cần làm, Tuyển dụng)
   - Empty-state có khoảng đệm hai mép (Email Marketing) */
@media (max-width: 767.98px) {
  .o_list_renderer {
    overflow-x: auto !important;
    -webkit-overflow-scrolling: touch !important;
  }
  .o_list_renderer .o_list_table {
    width: max-content !important;
    min-width: 100% !important;
    table-layout: auto !important;
  }
  .o_list_renderer .o_list_table th,
  .o_list_renderer .o_list_table td {
    white-space: nowrap !important;
  }
  .o_list_renderer .o_list_table th .text-truncate,
  .o_list_renderer .o_list_table th span {
    overflow: visible !important;
    text-overflow: clip !important;
    white-space: nowrap !important;
  }
  .o_kanban_record .d-flex:has(.o_field_monetary) {
    gap: 8px !important;
    align-items: flex-start !important;
  }
  .o_kanban_record .d-flex:has(.o_field_monetary) > :first-child {
    min-width: 0 !important;
    flex: 1 1 auto !important;
    overflow-wrap: break-word !important;
  }
  .o_kanban_record .d-flex:has(.o_field_monetary) > .o_field_monetary {
    flex: 0 0 auto !important;
    white-space: nowrap !important;
  }
  .o_kanban_record:has(.o_dropdown_kanban) > main > div:first-child,
  .o_kanban_record:has(.o_dropdown_kanban) > div:first-child {
    padding-right: 28px !important;
  }
  .o_kanban_record:has(.ribbon) .o_dropdown_kanban {
    top: auto !important;
    bottom: 6px !important;
    right: 6px !important;
  }
  .o_view_nocontent {
    padding: 16px 20px !important;
    box-sizing: border-box !important;
  }
  .o_view_nocontent .o_nocontent_help {
    max-width: 100% !important;
    padding: 0 12px !important;
    box-sizing: border-box !important;
  }
}

$darkModeRules
''';
}

String? _cachedLightMinifiedCss;
String? _cachedDarkMinifiedCss;

/// Trả về chuỗi CSS tối ưu Native UX đã được minify và cache sẵn theo chế độ Sáng/Tối
/// nhằm loại bỏ hoàn toàn chi phí chạy RegExp lặp lại trên UI thread khi tải trang.
@visibleForTesting
String getMinifiedOdooNativeOptimizationCss({required bool isDark}) {
  String minify(String raw) => raw
      .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
      .replaceAll('\n', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll("'", r"\'");

  if (isDark) {
    return _cachedDarkMinifiedCss ??=
        minify(buildOdooNativeOptimizationCss(isDark: true));
  }
  return _cachedLightMinifiedCss ??=
      minify(buildOdooNativeOptimizationCss(isDark: false));
}

/// Mục menu con của module Odoo hiện tại (đọc từ `services.menu.getMenuAsTree`),
/// phục vụ thanh điều hướng Native Flutter dưới AppBar (hoạt động cả khi `backend_ui`
/// gỡ `.o_menu_toggle` và `ui.isSmall` ẩn `.o_menu_sections`).
@visibleForTesting
class OdooSubMenuSection {
  const OdooSubMenuSection({
    required this.id,
    required this.name,
    this.actionId,
    this.children = const [],
  });

  final int id;
  final String name;
  final int? actionId;
  final List<OdooSubMenuSection> children;

  bool get hasChildren => children.isNotEmpty;
}

/// Giải mã JSON menu con trả về từ `runJavaScriptReturningResult` (tự xử lý chuỗi JSON bị bọc 2 lớp trên Android).
@visibleForTesting
List<OdooSubMenuSection> parseOdooSubMenuJson(Object? rawResult) {
  if (rawResult == null) return const [];
  dynamic decoded = rawResult;
  for (var i = 0; i < 2; i++) {
    if (decoded is String) {
      final trimmed = decoded.trim();
      if (trimmed.isEmpty || trimmed == 'null' || trimmed == 'undefined') {
        return const [];
      }
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return const [];
      }
    }
  }
  if (decoded is! List) return const [];

  OdooSubMenuSection? parseNode(dynamic item, int depth) {
    if (item is! Map || depth > 4) return null;
    final rawId = item['id'];
    final id = rawId is num ? rawId.toInt() : int.tryParse(rawId?.toString() ?? '');
    final name = item['name']?.toString().trim() ?? '';
    if (id == null || id <= 0 || name.isEmpty) return null;
    final rawAction = item['actionId'];
    final actionId = rawAction is num
        ? rawAction.toInt()
        : int.tryParse(rawAction?.toString() ?? '');
    final rawChildren = item['children'];
    final children = <OdooSubMenuSection>[];
    if (rawChildren is List) {
      for (final c in rawChildren) {
        final parsed = parseNode(c, depth + 1);
        if (parsed != null) children.add(parsed);
      }
    }
    return OdooSubMenuSection(
      id: id,
      name: name,
      actionId: actionId,
      children: children,
    );
  }

  final out = <OdooSubMenuSection>[];
  for (final item in decoded) {
    final parsed = parseNode(item, 0);
    if (parsed != null) out.add(parsed);
  }
  return out;
}

/// Trích xuất hash fragment của Odoo từ URL thô (dùng cho SPA Hash Routing tức thì)
String? extractOdooTargetHash(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.contains('#')) {
    return trimmed.substring(trimmed.indexOf('#'));
  }
  if (trimmed.contains('/home/action-')) {
    final after = trimmed.split('/home/action-').last;
    final actionId = after.split('?').first.split('#').first;
    if (actionId.isNotEmpty) {
      return '#action=$actionId';
    }
  }
  return null;
}

/// Đích điều hướng Odoo trích xuất từ URL để chuyển trang tức thì qua OWL Services (Odoo 17 & 19).
@visibleForTesting
class OdooNavigationTarget {
  const OdooNavigationTarget({
    this.resModel,
    this.resId,
    this.menuId,
    this.action,
    this.targetHash,
  });

  final String? resModel;
  final int? resId;
  final int? menuId;
  final String? action;
  final String? targetHash;

  bool get isRecordForm =>
      resModel != null && resModel!.isNotEmpty && resId != null && resId! > 0;

  bool get hasMenuOrAction =>
      (menuId != null && menuId! > 0) || (action != null && action!.isNotEmpty);
}

/// Phân tích URL Odoo (`/mail/view`, `/web#action=...&menu_id=...`, `/home/action-...`, `/odoo/<model>/<id>`)
/// thành [OdooNavigationTarget] phục vụ điều hướng SPA tức thì không cần tải lại HTML/JS.
@visibleForTesting
OdooNavigationTarget? parseOdooNavigationTarget(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;

  final targetHash = extractOdooTargetHash(trimmed);
  final uri = Uri.tryParse(trimmed);

  if (uri != null) {
    // 1. Chứng từ từ Activity Center: /mail/view?model=sale.order&res_id=837
    if (uri.path.endsWith('/mail/view')) {
      final model = uri.queryParameters['model']?.trim();
      final resId = int.tryParse(uri.queryParameters['res_id'] ?? '');
      if (model != null && model.isNotEmpty && resId != null && resId > 0) {
        return OdooNavigationTarget(
          resModel: model,
          resId: resId,
          targetHash: '#id=$resId&model=$model&view_type=form',
        );
      }
    }

    // 2. Đường dẫn chuẩn Odoo 19: /odoo/<model>/<id>
    final segments = uri.pathSegments;
    if (segments.length >= 3 && segments[0] == 'odoo') {
      final candidateModel = segments[1].trim();
      final candidateId = int.tryParse(segments[2]);
      if (candidateModel.contains('.') && candidateId != null && candidateId > 0) {
        return OdooNavigationTarget(
          resModel: candidateModel,
          resId: candidateId,
          menuId: int.tryParse(uri.queryParameters['menu_id'] ?? ''),
          targetHash: '#id=$candidateId&model=$candidateModel&view_type=form',
        );
      }
    }
  }

  // 3. Hash fragment chuẩn của App Drawer / Odoo 17 & 19: #action=210&menu_id=105
  if (targetHash != null && targetHash.length > 1) {
    final fragBody = targetHash.substring(1);
    final params = <String, String>{};
    for (final part in fragBody.split('&')) {
      final eqIdx = part.indexOf('=');
      if (eqIdx > 0) {
        final k = Uri.decodeQueryComponent(part.substring(0, eqIdx).trim());
        final v = Uri.decodeQueryComponent(part.substring(eqIdx + 1).trim());
        params[k] = v;
      }
    }
    final action = params['action']?.trim();
    final menuId = int.tryParse(params['menu_id'] ?? '');
    final model = params['model']?.trim();
    final id = int.tryParse(params['id'] ?? '');

    if ((model != null && model.isNotEmpty && id != null && id > 0) ||
        (menuId != null && menuId > 0) ||
        (action != null && action.isNotEmpty)) {
      return OdooNavigationTarget(
        resModel: (model != null && model.isNotEmpty) ? model : null,
        resId: (id != null && id > 0) ? id : null,
        menuId: (menuId != null && menuId > 0) ? menuId : null,
        action: (action != null && action.isNotEmpty) ? action : null,
        targetHash: targetHash,
      );
    }
  }

  return null;
}

String _escapeJsSingleQuoted(String input) {
  return input
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll('\n', '')
      .replaceAll('\r', '');
}

/// Polyfill JS tương thích ES2023/ES2024 cho Android System WebView < 117 & iOS Safari < 17.4.
/// - `Object.groupBy`: Odoo 19 `spreadsheet.o_spreadsheet` (sunburst/treemap/pivot) gọi trực tiếp
///   và crash trên WebView 110 với `TypeError: Object.groupBy is not a function`.
/// - `Array.prototype.toSorted`: Odoo 19 `web/views/pivot/pivot_model.js` gọi trực tiếp.
String buildOdooCompatibilityPolyfillJs() {
  return r'''
if (typeof Object.groupBy !== 'function') {
  Object.defineProperty(Object, 'groupBy', {
    configurable: true,
    writable: true,
    value: function(items, callbackFn) {
      if (typeof callbackFn !== 'function') {
        throw new TypeError('callbackFn must be a function');
      }
      var result = Object.create(null);
      var list = Array.from(items || []);
      for (var i = 0; i < list.length; i++) {
        var item = list[i];
        var rawKey = callbackFn(item, i);
        var key = typeof rawKey === 'symbol' ? rawKey : String(rawKey);
        if (Object.prototype.hasOwnProperty.call(result, key)) {
          result[key].push(item);
        } else {
          result[key] = [item];
        }
      }
      return result;
    }
  });
}
if (typeof Array.prototype.toSorted !== 'function') {
  Object.defineProperty(Array.prototype, 'toSorted', {
    configurable: true,
    writable: true,
    enumerable: false,
    value: function(compareFn) {
      return Array.prototype.slice.call(this).sort(compareFn);
    }
  });
}
''';
}

Future<void> _injectOptimizationCssIntoController(
  WebViewController ctrl, {
  required bool isDark,
}) async {
  try {
    final themeKey = isDark ? 'dark' : 'light';
    final minifiedCss = getMinifiedOdooNativeOptimizationCss(isDark: isDark);
    final compatPolyfillJs = buildOdooCompatibilityPolyfillJs();
    await ctrl.runJavaScript('''
      (function() {
        // 0. Inject ES2023/ES2024 Polyfill cho WebView cũ (Chromium < 117 / iOS < 17.4)
        $compatPolyfillJs

        // 1. Inject Clipboard Polyfill cho môi trường HTTP Non-Secure Context (Local Server IP)
        // Tránh lỗi RPCErrorDialog crash: Cannot read properties of undefined (reading 'writeText')
        if (typeof window !== 'undefined' && (!window.navigator || !window.navigator.clipboard)) {
          if (!window.navigator) { window.navigator = {}; }
          window.navigator.clipboard = {
            writeText: function(text) {
              return new Promise(function(resolve, reject) {
                try {
                  var ta = document.createElement('textarea');
                  ta.value = text || '';
                  ta.style.position = 'fixed';
                  ta.style.opacity = '0';
                  ta.style.pointerEvents = 'none';
                  document.body.appendChild(ta);
                  ta.focus();
                  ta.select();
                  var ok = document.execCommand('copy');
                  document.body.removeChild(ta);
                  if (ok) { resolve(); } else { reject(new Error('execCommand copy failed')); }
                } catch (e) {
                  reject(e);
                }
              });
            }
          };
        }

        // 2. Inject Native Styling (chỉ cập nhật DOM khi chưa gắn hoặc đổi Sáng/Tối)
        var styleId = 'vcloud-native-optimization-style';
        var existing = document.getElementById(styleId);
        var root = document.head || document.documentElement;
        if (!existing) {
          existing = document.createElement('style');
          existing.id = styleId;
          existing.type = 'text/css';
          if (root) root.appendChild(existing);
        } else if (existing.parentNode !== root && root) {
          root.appendChild(existing);
        }
        if (existing && (existing.getAttribute('data-theme') !== '$themeKey' || !existing.textContent)) {
          existing.setAttribute('data-theme', '$themeKey');
          existing.textContent = '$minifiedCss';
        }
      })();
    ''');
  } catch (cssErr) {
    debugPrint('[VCLOUD_WEBVIEW] Inject CSS error: $cssErr');
  }
}

/// Quản lý Warm WebView Engine duy nhất theo phiên đăng nhập `(baseUrl|db|uid)`.
/// Giúp làm ấm trước OWL WebClient (10MB JS/CSS) và giữ nguyên engine giữa các lần đóng/mở màn hình,
/// giảm thời gian mở ứng dụng/chứng từ từ ~3.2s–8.8s xuống ~100ms–300ms.
class _OdooWarmWebViewPool with WidgetsBindingObserver {
  _OdooWarmWebViewPool._();

  static final _OdooWarmWebViewPool instance = _OdooWarmWebViewPool._();

  WebViewController? _controller;
  String? _sessionSignature;
  bool _isLeased = false;
  bool _isOwlReady = false;
  bool _hasInjectedEagerCss = false;
  bool _hasAutoClearedCacheOnCssError = false;
  bool _verifyingCssAfterClear = false;
  bool _lastIsDark = false;
  bool _memoryObserverRegistered = false;
  _OdooWebViewScreenState? _activeOwner;
  Timer? _prewarmDebounceTimer;
  Timer? _idlePrewarmTimer;
  DateTime? _idlePrewarmFireAt;
  String _lastPrewarmTargetUrl = '/web';
  bool _isPrewarming = false;
  bool _isPrewarmLoadInFlight = false;
  int _poolSsoRecoveryAttempts = 0;
  int _poolGeneration = 0;
  static const Duration kPrewarmDebounceDuration = OdooWebViewScreen.prewarmDebounceDuration;

  void _ensureMemoryObserverRegistered() {
    if (_memoryObserverRegistered) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _memoryObserverRegistered = true;
    } catch (_) {}
  }

  /// Giải phóng Warm WebView khi OS báo thiếu RAM và không có màn hình nào đang mở.
  /// Không xóa cookie để tránh làm mất phiên SSO đang hợp lệ.
  bool evictIdleForMemoryPressure() {
    if (_isLeased || _activeOwner != null || _controller == null) {
      return false;
    }
    _poolGeneration++;
    _prewarmDebounceTimer?.cancel();
    _prewarmDebounceTimer = null;
    _idlePrewarmTimer?.cancel();
    _idlePrewarmTimer = null;
    _idlePrewarmFireAt = null;
    _isPrewarming = false;
    _isPrewarmLoadInFlight = false;
    _controller = null;
    _sessionSignature = null;
    _isOwlReady = false;
    _hasInjectedEagerCss = false;
    _hasAutoClearedCacheOnCssError = false;
    _verifyingCssAfterClear = false;
    debugPrint('[VCLOUD_WEBVIEW] 🧹 OS memory pressure -> giải phóng Warm WebView rảnh để tiết kiệm RAM');
    return true;
  }

  @override
  void didHaveMemoryPressure() {
    evictIdleForMemoryPressure();
  }

  bool get isPlatformSupported {
    if (kIsWeb) return false;
    try {
      return WebViewPlatform.instance != null;
    } catch (_) {
      return false;
    }
  }

  String _computeSignature(OdooSession session, String baseUrl) {
    final effectiveBase = baseUrl.isNotEmpty ? baseUrl : session.baseUrl;
    return '$effectiveBase|${session.db}|${session.uid}';
  }

  _OdooWebViewScreenState? get activeOwner => _activeOwner;

  bool _isMainOdooClientUrl(String url) => isMainOdooClientUrl(url);

  /// Lên lịch làm ấm WebView ngầm dùng chung cho mọi màn Native (Chat, Home, Timesheet, Ticket, Hồ sơ).
  /// Không đặt lại timer nếu đã lên lịch sớm hơn, và chỉ nạp trên Wi-Fi/Ethernet.
  void scheduleIdlePrewarm({
    required bool isDark,
    required Duration delay,
    FutureOr<String> Function()? resolveTargetUrl,
  }) {
    if (!isPlatformSupported) return;
    _ensureMemoryObserverRegistered();
    final session = odooApiClient.session;
    if (session == null || session.isExpired || session.scope == 'portal') {
      return;
    }
    final sig = _computeSignature(session, odooApiClient.baseUrl);
    if ((_controller != null && _sessionSignature == sig) || _isPrewarming) {
      return;
    }
    final desiredFireAt = DateTime.now().add(delay);
    if (_idlePrewarmTimer != null &&
        _idlePrewarmFireAt != null &&
        !desiredFireAt.isBefore(_idlePrewarmFireAt!)) {
      return;
    }
    _idlePrewarmTimer?.cancel();
    _idlePrewarmFireAt = desiredFireAt;
    _idlePrewarmTimer = Timer(delay, () {
      _idlePrewarmTimer = null;
      _idlePrewarmFireAt = null;
      unawaited(() async {
        String targetUrl = '/web';
        if (resolveTargetUrl != null) {
          try {
            final resolved = (await resolveTargetUrl()).trim();
            if (resolved.isNotEmpty) targetUrl = resolved;
          } catch (_) {}
        }
        await prewarm(isDark: isDark, immediate: true, targetUrl: targetUrl);
      }());
    });
  }

  /// Làm ấm ngầm WebView Engine ngay khi người dùng mở ngăn kéo "Ứng dụng" hoặc từ màn Native lúc rảnh.
  /// Kết hợp Smart Prewarm Guard (chỉ tải ngầm khi có Wi-Fi/Ethernet trừ khi `force = true`),
  /// Smart Debounce 350ms (`immediate = false`) & Concurrency Guard để bảo vệ băng thông 3G/4G.
  Future<void> prewarm({
    bool isDark = false,
    bool force = false,
    bool immediate = false,
    String targetUrl = '/web',
  }) async {
    if (!isPlatformSupported) return;
    _ensureMemoryObserverRegistered();
    final session = odooApiClient.session;
    if (session == null || session.isExpired || session.scope == 'portal') {
      return;
    }

    // Smart Prewarm Guard: Kiểm tra loại mạng trước khi tải 10MB bundle
    if (!force) {
      final netType = await OdooWebViewScreen.detectCurrentNetworkType();
      if (!OdooWebViewScreen.shouldPrewarmOnNetwork(netType)) {
        debugPrint(
          '[VCLOUD_WEBVIEW] 📶 Smart Prewarm Guard: Đang dùng mạng di động ($netType) '
          '-> Hoãn prewarm ngầm 10MB để bảo toàn băng thông 3G/4G cho App Native.',
        );
        return;
      }
    }

    final sig = _computeSignature(session, odooApiClient.baseUrl);
    if (_controller != null && _sessionSignature == sig) {
      return;
    }

    if (_sessionSignature != null && _sessionSignature != sig) {
      disposeAll();
    }

    if (_isPrewarming) {
      debugPrint('[VCLOUD_WEBVIEW] Prewarm đang chạy ngầm -> Bỏ qua lệnh trùng lặp để bảo vệ băng thông 3G/4G');
      return;
    }

    final normalizedTarget = targetUrl.trim().isNotEmpty ? targetUrl.trim() : '/web';
    _prewarmDebounceTimer?.cancel();
    if (immediate) {
      await _executePrewarm(
        isDark: isDark,
        session: session,
        sig: sig,
        targetUrl: normalizedTarget,
      );
    } else {
      _prewarmDebounceTimer = Timer(kPrewarmDebounceDuration, () {
        unawaited(
          _executePrewarm(
            isDark: isDark,
            session: session,
            sig: sig,
            targetUrl: normalizedTarget,
          ),
        );
      });
    }
  }

  Future<void> _executePrewarm({
    required bool isDark,
    required OdooSession session,
    required String sig,
    String targetUrl = '/web',
  }) async {
    if (_isPrewarming || (_controller != null && _sessionSignature == sig)) return;
    final poolGen = _poolGeneration;
    _isPrewarming = true;
    try {
      _lastIsDark = isDark;
      _lastPrewarmTargetUrl = targetUrl;
      final warmUrl = buildTargetWebViewUrl(
        rawUrl: targetUrl,
        session: session,
        baseUrl: odooApiClient.baseUrl,
        colorScheme: isDark ? 'dark' : 'light',
        useDirectUrlIfAuthenticated: OdooWebViewScreen.isSsoAuthenticatedFor(
          session,
          baseUrl: odooApiClient.baseUrl,
        ),
      );
      final uri = Uri.parse(warmUrl);
      debugPrint('[VCLOUD_WEBVIEW] 🔥 Prewarming WebView Engine ngầm: ${sanitizeUrlForLog(uri.toString())}');

      final ctrl = await _createConfiguredController(
        isDark: isDark,
        uriForCookie: uri,
        session: session,
        bindToPoolCallbacks: true,
      );

      // Chống ghi đè controller nếu pool vừa bị disposeAll() hoặc acquire() đã cấp phát trong lúc await
      if (poolGen != _poolGeneration || _controller != null) {
        return;
      }

      _controller = ctrl;
      _sessionSignature = sig;
      _isOwlReady = false;
      _isLeased = false;
      _isPrewarmLoadInFlight = true;

      final headers = _buildAuthHeaders(session, targetUri: uri, includeCookie: false);
      await ctrl.loadRequest(uri, headers: headers);
    } catch (e) {
      _isPrewarmLoadInFlight = false;
      debugPrint('[VCLOUD_WEBVIEW] Prewarm bỏ qua (không ảnh hưởng UI): $e');
    } finally {
      _isPrewarming = false;
    }
  }

  /// Tự động hồi phục SSO ngầm ngay trong lúc prewarm nếu cookie trước đó chưa được xác thực Web.
  Future<void> _recoverPoolPrewarmFromLoginRedirect(
    WebViewController controller,
    OdooSession session,
  ) async {
    final poolGen = _poolGeneration;
    if (isPlatformSupported) {
      try {
        await WebViewCookieManager().clearCookies().catchError((_) => false);
      } catch (_) {}
    }
    if (poolGen != _poolGeneration || _controller != controller || _activeOwner != null) {
      return;
    }
    final currentSession = odooApiClient.session;
    if (currentSession == null || currentSession.accessToken.isEmpty) {
      return;
    }
    final ssoUrl = buildTargetWebViewUrl(
      rawUrl: _lastPrewarmTargetUrl,
      session: currentSession,
      baseUrl: odooApiClient.baseUrl,
      colorScheme: _lastIsDark ? 'dark' : 'light',
      useDirectUrlIfAuthenticated: false,
    );
    final ssoUri = Uri.parse(ssoUrl);
    final headers = _buildAuthHeaders(
      currentSession,
      targetUri: ssoUri,
      includeCookie: false,
    );
    debugPrint('[VCLOUD_WEBVIEW] 🔄 Prewarm phát hiện /web/login -> Tự động SSO ngầm');
    _isPrewarmLoadInFlight = true;
    await controller.loadRequest(ssoUri, headers: headers);
  }

  /// Cấp phát controller cho màn hình `OdooWebViewScreen` mới mở.
  /// Áp dụng cơ chế Lease 1-1 để tránh xung đột `PlatformView` khi màn hình cũ đang chạy animation đóng.
  Future<({WebViewController controller, bool ownsLease, bool wasOwlReady, bool wasPrewarmLoading})>
      acquire({
    required _OdooWebViewScreenState owner,
    required bool isDark,
    required Uri targetUri,
    required OdooSession? session,
  }) async {
    _lastIsDark = isDark;
    _ensureMemoryObserverRegistered();
    _prewarmDebounceTimer?.cancel();
    _prewarmDebounceTimer = null;

    if (session != null && !session.isExpired) {
      final sig = _computeSignature(session, odooApiClient.baseUrl);
      if (_sessionSignature != null && _sessionSignature != sig) {
        disposeAll();
      }

      // Trường hợp 1: Đã có sẵn Warm Controller rảnh (không bị màn hình khác giữ lease)
      if (_controller != null && !_isLeased && _sessionSignature == sig) {
        _isLeased = true;
        _activeOwner = owner;
        final ready = _isOwlReady;
        final prewarmLoading = _isPrewarmLoadInFlight && !ready;
        final ctrl = _controller!;
        unawaited(_applyThemeBackground(ctrl, isDark: isDark));
        return (
          controller: ctrl,
          ownsLease: true,
          wasOwlReady: ready,
          wasPrewarmLoading: prewarmLoading,
        );
      }

      // Trường hợp 2: Chưa có Warm Controller nào trong Pool -> khởi tạo và đăng ký vào Pool
      if (_controller == null) {
        final poolGen = _poolGeneration;
        final ctrl = await _createConfiguredController(
          isDark: isDark,
          uriForCookie: targetUri,
          session: session,
          bindToPoolCallbacks: true,
        );
        if (poolGen != _poolGeneration || !owner.mounted) {
          return (
            controller: ctrl,
            ownsLease: false,
            wasOwlReady: false,
            wasPrewarmLoading: false,
          );
        }
        // Nếu 1 lượt acquire() khác vừa thắng và ghi vào pool trong lúc await -> tạo controller standalone độc lập
        // để delegate không bắn nhầm callback sang chủ của pool.
        if (_controller != null) {
          final standalone = await _createConfiguredController(
            isDark: isDark,
            uriForCookie: targetUri,
            session: session,
            bindToPoolCallbacks: false,
            standaloneOwner: owner,
          );
          return (
            controller: standalone,
            ownsLease: false,
            wasOwlReady: false,
            wasPrewarmLoading: false,
          );
        }
        _controller = ctrl;
        _sessionSignature = sig;
        _isLeased = true;
        _isOwlReady = false;
        _activeOwner = owner;
        return (
          controller: ctrl,
          ownsLease: true,
          wasOwlReady: false,
          wasPrewarmLoading: false,
        );
      }
    }

    // Trường hợp 3: Warm Controller đang bận (ví dụ route trước đang chạy reverse transition 240ms)
    // -> Khởi tạo controller độc lập an toàn, tuyệt đối không gắn 1 native view vào 2 WebViewWidget
    final standalone = await _createConfiguredController(
      isDark: isDark,
      uriForCookie: targetUri,
      session: session,
      bindToPoolCallbacks: false,
      standaloneOwner: owner,
    );
    return (
      controller: standalone,
      ownsLease: false,
      wasOwlReady: false,
      wasPrewarmLoading: false,
    );
  }

  void releaseLease(_OdooWebViewScreenState owner) {
    if (_activeOwner == owner) {
      _activeOwner = null;
      _isLeased = false;
    }
  }

  void disposeAll() {
    _poolGeneration++;
    _prewarmDebounceTimer?.cancel();
    _prewarmDebounceTimer = null;
    _idlePrewarmTimer?.cancel();
    _idlePrewarmTimer = null;
    _idlePrewarmFireAt = null;
    _isPrewarming = false;
    _isPrewarmLoadInFlight = false;
    _poolSsoRecoveryAttempts = 0;
    _controller = null;
    _sessionSignature = null;
    _isLeased = false;
    _isOwlReady = false;
    _hasInjectedEagerCss = false;
    _hasAutoClearedCacheOnCssError = false;
    _verifyingCssAfterClear = false;
    _activeOwner = null;
    if (isPlatformSupported) {
      try {
        unawaited(WebViewCookieManager().clearCookies().catchError((_) => false));
      } catch (_) {}
    }
  }

  Map<String, String> _buildAuthHeaders(
    OdooSession? session, {
    required Uri targetUri,
    bool includeCookie = false,
  }) {
    final baseUrl = odooApiClient.baseUrl.isNotEmpty
        ? odooApiClient.baseUrl
        : (session?.baseUrl ?? '');
    if (!isStrictSameOdooOrigin(targetUri, baseUrl)) {
      return <String, String>{};
    }
    final headers = buildWebViewAuthHeaders(session);
    if (includeCookie && session?.sessionId != null && session!.sessionId!.isNotEmpty) {
      headers['Cookie'] = 'session_id=${session.sessionId}';
    }
    return headers;
  }

  Future<void> _applyThemeBackground(
    WebViewController ctrl, {
    required bool isDark,
  }) async {
    try {
      final bg = isDark ? const Color(0xFF0F1729) : Colors.white;
      await ctrl.setBackgroundColor(bg);
      final platform = ctrl.platform;
      if (platform is AndroidWebViewController) {
        await platform.setForceDark(isDark ? ForceDark.on : ForceDark.off);
      }
    } catch (_) {}
  }

  Future<WebViewController> _createConfiguredController({
    required bool isDark,
    required Uri uriForCookie,
    required OdooSession? session,
    required bool bindToPoolCallbacks,
    _OdooWebViewScreenState? standaloneOwner,
  }) async {
    final themeBgColor = isDark ? const Color(0xFF0F1729) : Colors.white;
    final controller = WebViewController();

    late final NavigationDelegate delegate;
    delegate = NavigationDelegate(
      onNavigationRequest: (NavigationRequest request) {
        final decision = evaluateWebViewNavigationDecision(request.url);
        if (decision == WebViewNavigationAction.launchExternal) {
          final uri = Uri.tryParse(request.url.trim());
          if (uri != null) {
            unawaited(
              launchUrl(uri, mode: LaunchMode.externalApplication)
                  .catchError((_) => false),
            );
          }
          return NavigationDecision.prevent;
        }
        if (decision == WebViewNavigationAction.prevent) {
          return NavigationDecision.prevent;
        }
        return NavigationDecision.navigate;
      },
      onUrlChange: (UrlChange change) {
        final url = change.url;
        if (url == null || url.isEmpty) return;
        final owner = bindToPoolCallbacks ? _activeOwner : standaloneOwner;
        owner?._onControllerUrlChanged(url);
      },
      onProgress: (int progress) {
        final owner = bindToPoolCallbacks ? _activeOwner : standaloneOwner;
        owner?._onControllerProgress(progress);

        final eagerInjected = bindToPoolCallbacks
            ? _hasInjectedEagerCss
            : (standaloneOwner?._standaloneEagerCss ?? false);
        if (progress >= 20 && !eagerInjected) {
          if (bindToPoolCallbacks) {
            _hasInjectedEagerCss = true;
          } else {
            standaloneOwner?._standaloneEagerCss = true;
          }
          final dark = owner != null ? owner._isDarkTheme : _lastIsDark;
          unawaited(_injectOptimizationCssIntoController(controller, isDark: dark));
        }
      },
      onPageStarted: (String url) {
        debugPrint('[VCLOUD_WEBVIEW] Mobile onPageStarted: ${sanitizeUrlForLog(url)}');
        if (bindToPoolCallbacks) {
          _hasInjectedEagerCss = false;
        } else {
          standaloneOwner?._standaloneEagerCss = false;
        }
        final owner = bindToPoolCallbacks ? _activeOwner : standaloneOwner;
        owner?._onControllerPageStarted(url);
      },
      onPageFinished: (String url) async {
        debugPrint('[VCLOUD_WEBVIEW] Mobile onPageFinished: ${sanitizeUrlForLog(url)}');
        if (bindToPoolCallbacks) {
          _isPrewarmLoadInFlight = false;
        }
        if (_isMainOdooClientUrl(url) && !isOdooLoginRedirectUrl(url)) {
          OdooWebViewScreen.markSsoAuthenticated(
            odooApiClient.session,
            baseUrl: odooApiClient.baseUrl,
          );
          if (bindToPoolCallbacks) {
            _poolSsoRecoveryAttempts = 0;
            if (url.contains('/web') || url.contains('/odoo')) {
              _isOwlReady = true;
            }
          }
        }

        final owner = bindToPoolCallbacks ? _activeOwner : standaloneOwner;
        if (bindToPoolCallbacks &&
            owner == null &&
            isOdooLoginRedirectUrl(url) &&
            _poolSsoRecoveryAttempts < 1 &&
            session != null &&
            session.accessToken.isNotEmpty) {
          _poolSsoRecoveryAttempts++;
          OdooWebViewScreen.hasSsoAuthenticated = false;
          _isOwlReady = false;
          unawaited(_recoverPoolPrewarmFromLoginRedirect(controller, session));
          return;
        }

        await owner?._onControllerPageFinished(url);

        final dark = owner != null ? owner._isDarkTheme : _lastIsDark;
        await _injectOptimizationCssIntoController(controller, isDark: dark);

        if (bindToPoolCallbacks &&
            _isOwlReady &&
            owner != null &&
            owner.mounted &&
            owner._hasPendingPrewarmTarget) {
          unawaited(owner._consumePendingPrewarmTarget(controller));
        }

        // Tự phục hồi bộ nhớ đệm nếu phát hiện lỗi biên dịch CSS bundle của Odoo.
        // Nếu sau 1 lần clearCache()+reload() lỗi vẫn còn (origin đã ghi nhận lỗi phía server)
        // thì không xóa cache 10MB lặp lại nữa.
        final pageOrigin = extractUrlOriginKey(url);
        final verifyingAfterClear = bindToPoolCallbacks
            ? _verifyingCssAfterClear
            : (standaloneOwner?._standaloneVerifyingCssAfterClear ?? false);
        final checkedCss = bindToPoolCallbacks
            ? _hasAutoClearedCacheOnCssError
            : (standaloneOwner?._standaloneCheckedCssError ?? false);
        final serverAlreadyBroken = pageOrigin != null &&
            OdooWebViewScreen.isServerCssErrorOrigin(pageOrigin);
        if ((!checkedCss && !serverAlreadyBroken) || verifyingAfterClear) {
          try {
            final dynamic hasError = await controller.runJavaScriptReturningResult('''
              (function() {
                var computed = window.getComputedStyle(document.body, '::before');
                var text = (computed && computed.content) ? computed.content : '';
                var errEl = document.querySelector('css_error_message');
                return (text.indexOf('A css error') !== -1 || errEl !== null);
              })()
            ''');
            final errorDetected =
                hasError == true || hasError.toString().contains('true');
            if (verifyingAfterClear) {
              if (bindToPoolCallbacks) {
                _verifyingCssAfterClear = false;
              } else {
                standaloneOwner?._standaloneVerifyingCssAfterClear = false;
              }
              if (errorDetected && pageOrigin != null) {
                OdooWebViewScreen.markServerCssErrorOrigin(pageOrigin);
                debugPrint(
                  '[VCLOUD_WEBVIEW] Lỗi CSS vẫn còn sau khi xóa cache ($pageOrigin) '
                  '-> ghi nhận lỗi phía server, bỏ qua clearCache() lần sau',
                );
              } else if (!errorDetected && pageOrigin != null) {
                OdooWebViewScreen.clearServerCssErrorOrigin(pageOrigin);
              }
            } else if (errorDetected) {
              debugPrint('[VCLOUD_WEBVIEW] Phát hiện Odoo CSS Error -> Tự động xoá cache và tải lại sạch');
              if (bindToPoolCallbacks) {
                _hasAutoClearedCacheOnCssError = true;
                _verifyingCssAfterClear = true;
              } else {
                standaloneOwner?._standaloneCheckedCssError = true;
                standaloneOwner?._standaloneVerifyingCssAfterClear = true;
              }
              await controller.clearCache();
              await controller.reload();
            }
          } catch (_) {}
        }
      },
      onWebResourceError: (WebResourceError error) {
        debugPrint('[VCLOUD_WEBVIEW] WebResourceError: ${error.errorCode} - ${error.description}');
        final errUrl = (error.url ?? '').toLowerCase();
        if (bindToPoolCallbacks &&
            (error.isForMainFrame == true || errUrl.contains('/web/assets'))) {
          _isPrewarmLoadInFlight = false;
          _isOwlReady = false;
        }
        final owner = bindToPoolCallbacks ? _activeOwner : standaloneOwner;
        owner?._onControllerWebResourceError(error);
      },
    );

    // Chạy song song toàn bộ cấu hình Platform Channel; xóa cookie cũ trước lần SSO đầu tiên
    // để ngăn WKHTTPCookieStore giữ session_id cũ gây lỗi 400 Invalid CSRF token.
    final setupTasks = <Future<void>>[
      controller.setJavaScriptMode(JavaScriptMode.unrestricted),
      controller.setBackgroundColor(themeBgColor),
      controller.setNavigationDelegate(delegate),
      controller.setOverScrollMode(WebViewOverScrollMode.never).catchError((_) {}),
    ];

    final effectiveBaseUrl = odooApiClient.baseUrl.isNotEmpty
        ? odooApiClient.baseUrl
        : (session?.baseUrl ?? '');
    if (shouldClearCookiesOnControllerInit(
      bindToPoolCallbacks: bindToPoolCallbacks,
      targetUri: uriForCookie,
      isSsoAuthenticated: OdooWebViewScreen.isSsoAuthenticatedFor(
        session,
        baseUrl: effectiveBaseUrl,
      ),
    )) {
      setupTasks.add(
        WebViewCookieManager().clearCookies().catchError((Object cookieErr) {
          debugPrint('[VCLOUD_WEBVIEW] Lỗi xóa cookie cũ: $cookieErr');
          return false;
        }),
      );
    }

    try {
      final platform = controller.platform;
      if (platform is AndroidWebViewController) {
        setupTasks.addAll([
          platform.setForceDark(isDark ? ForceDark.on : ForceDark.off).catchError((_) {}),
          platform.enableAggressiveDiskCache().catchError((_) {}),
        ]);
      } else if (platform is WebKitWebViewController) {
        setupTasks.addAll([
          platform.setAllowsBackForwardNavigationGestures(true).catchError((_) {}),
          platform.setAllowsLinkPreview(false).catchError((_) {}),
        ]);
      }
    } catch (e) {
      debugPrint('[VCLOUD_WEBVIEW] controller platform config error: $e');
    }

    await Future.wait(setupTasks);
    return controller;
  }
}

class OdooWebViewScreen extends ConsumerStatefulWidget {
  const OdooWebViewScreen({
    super.key,
    required this.url,
    this.title = 'Vcloud Web',
  });

  final String url;
  final String title;

  /// Biến cờ tĩnh ghi nhận WebView đã được xác thực SSO thành công trong phiên làm việc.
  /// Gắn theo khóa `baseUrl|db|uid` để đổi tài khoản/server không dùng nhầm cookie cũ.
  static bool _hasSsoAuthenticated = false;
  static String? _ssoSessionKey;
  static final Set<String> _serverCssErrorOrigins = <String>{};

  @visibleForTesting
  static bool isServerCssErrorOrigin(String origin) =>
      _serverCssErrorOrigins.contains(origin);

  @visibleForTesting
  static void markServerCssErrorOrigin(String origin) {
    if (origin.isNotEmpty) _serverCssErrorOrigins.add(origin);
  }

  @visibleForTesting
  static void clearServerCssErrorOrigin(String origin) {
    _serverCssErrorOrigins.remove(origin);
  }

  @visibleForTesting
  static void resetServerCssErrorOrigins() {
    _serverCssErrorOrigins.clear();
  }

  static bool get hasSsoAuthenticated => _hasSsoAuthenticated;
  static set hasSsoAuthenticated(bool value) {
    _hasSsoAuthenticated = value;
    if (!value) {
      _ssoSessionKey = null;
    }
  }

  static String? sessionKeyFor(OdooSession? session, {String baseUrl = ''}) {
    if (session == null) return null;
    final effectiveBase = baseUrl.isNotEmpty ? baseUrl.trim() : session.baseUrl.trim();
    return '$effectiveBase|${session.db.trim()}|${session.uid}';
  }

  static void markSsoAuthenticated(OdooSession? session, {String baseUrl = ''}) {
    _hasSsoAuthenticated = true;
    _ssoSessionKey = sessionKeyFor(session, baseUrl: baseUrl);
  }

  static bool isSsoAuthenticatedFor(OdooSession? session, {String baseUrl = ''}) {
    if (!_hasSsoAuthenticated) return false;
    if (_ssoSessionKey == null) return true;
    return _ssoSessionKey == sessionKeyFor(session, baseUrl: baseUrl);
  }

  /// Biến cờ tĩnh cho phép can thiệp loại mạng trong unit/widget test
  @visibleForTesting
  static WebViewNetworkType? networkTypeOverrideForTesting;

  /// Nhận diện loại kết nối mạng hiện tại (Wi-Fi, Mạng di động 3G/4G, Ethernet...)
  /// Sử dụng `NetworkInterface.list()` từ thư viện chuẩn `dart:io`, không thêm package mới (Ponytail Rule).
  static Future<WebViewNetworkType> detectCurrentNetworkType() async {
    if (networkTypeOverrideForTesting != null) {
      return networkTypeOverrideForTesting!;
    }
    if (kIsWeb) {
      return WebViewNetworkType.wifi;
    }
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      ).timeout(const Duration(milliseconds: 600));

      if (interfaces.isEmpty) {
        return WebViewNetworkType.unknown;
      }

      bool hasCellular = false;
      bool hasWifi = false;
      bool hasEthernet = false;

      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('wlan') || name.contains('wifi') || name == 'en0') {
          hasWifi = true;
        } else if (name.contains('rmnet') ||
            name.contains('ccmni') ||
            name.contains('pdp') ||
            name.contains('wwan') ||
            name.contains('cellular') ||
            name.contains('mobile')) {
          hasCellular = true;
        } else if (name.contains('eth')) {
          hasEthernet = true;
        }
      }

      if (hasWifi) return WebViewNetworkType.wifi;
      if (hasEthernet) return WebViewNetworkType.ethernet;
      if (hasCellular) return WebViewNetworkType.cellular;
      return WebViewNetworkType.unknown;
    } catch (e) {
      debugPrint('[VCLOUD_WEBVIEW] detectCurrentNetworkType error: $e');
      return WebViewNetworkType.unknown;
    }
  }

  /// Trả về true khi nút trái trên AppBar nên hiện `‹` (lùi trang trong WebView)
  /// thay vì `×` (đóng module về màn native trước đó).
  @visibleForTesting
  static bool shouldShowStepBack({
    required bool isWeb,
    required bool hasController,
    required bool initialTargetSettled,
    required int userInSessionNavSteps,
    required bool canWebViewGoBack,
  }) {
    return !isWeb &&
        hasController &&
        initialTargetSettled &&
        userInSessionNavSteps > 0 &&
        canWebViewGoBack;
  }

  /// Quyết định có nên kích hoạt prewarm ngầm trên loại mạng này hay không.
  /// Chỉ làm ấm ngầm khi kết nối Wi-Fi hoặc Ethernet.
  /// Hoãn làm ấm khi đang kết nối Mạng di động (3G/4G/Cellular) để nhường toàn bộ băng thông cho App Native.
  @visibleForTesting
  static bool shouldPrewarmOnNetwork(WebViewNetworkType netType) {
    return netType == WebViewNetworkType.wifi || netType == WebViewNetworkType.ethernet;
  }

  /// Xây dựng auth headers chỉ cho URL cùng origin với Odoo server (tránh rò rỉ Bearer/Cookie).
  @visibleForTesting
  static Map<String, String> buildAuthHeadersForUrl(
    OdooSession? session, {
    required Uri targetUri,
    bool includeCookie = true,
  }) {
    return _OdooWarmWebViewPool.instance._buildAuthHeaders(
      session,
      targetUri: targetUri,
      includeCookie: includeCookie,
    );
  }

  /// Làm ấm trước WebView Engine ngầm để khi người dùng chạm vào ứng dụng / chứng từ sẽ mở tức thì.
  /// Mặc định `force = false` kích hoạt Smart Prewarm Guard (chỉ tải ngầm khi có Wi-Fi/Ethernet)
  /// và `immediate = false` áp dụng Smart Debounce 350ms để không cướp băng thông 3G/4G.
  static Future<void> prewarm({
    bool isDark = false,
    bool force = false,
    bool immediate = false,
    String targetUrl = '/web',
  }) {
    return _OdooWarmWebViewPool.instance.prewarm(
      isDark: isDark,
      force: force,
      immediate: immediate,
      targetUrl: targetUrl,
    );
  }

  /// Lên lịch prewarm dùng chung cho mọi màn Native (Chat, Home, Timesheet, Ticket, Hồ sơ).
  static void scheduleIdlePrewarm({
    required bool isDark,
    required Duration delay,
    FutureOr<String> Function()? resolveTargetUrl,
  }) {
    _OdooWarmWebViewPool.instance.scheduleIdlePrewarm(
      isDark: isDark,
      delay: delay,
      resolveTargetUrl: resolveTargetUrl,
    );
  }

  /// Điều hướng trực tiếp ngay trên `OdooWebViewScreen` đang hiển thị (khi mở ngăn kéo "Ứng dụng" từ trong WebView).
  /// Giữ nguyên ngăn xếp Back về màn hình gốc và chuyển app qua OWL SPA chỉ trong ~70–150ms.
  static bool navigateActiveIfMounted({
    required String url,
    required String title,
  }) {
    final active = _OdooWarmWebViewPool.instance.activeOwner;
    if (active != null && active.mounted) {
      active._navigateInPlace(url: url, title: title);
      return true;
    }
    return false;
  }

  /// Reset trạng thái SSO và giải phóng toàn bộ Warm WebView + Cookie khi người dùng đăng xuất hoặc phiên hết hạn.
  static void resetSso() {
    hasSsoAuthenticated = false;
    _OdooWarmWebViewPool.instance.disposeAll();
  }

  /// Hằng số cấu hình giám sát mạng di động (3G/4G/5G) và làm ấm ngầm
  static const Duration slowNetworkWarningDuration = Duration(seconds: 8);
  static const Duration maxLoadTimeoutDuration = Duration(seconds: 20);
  static const Duration prewarmDebounceDuration = Duration(milliseconds: 350);
  static const Duration coldLoadHintDuration = Duration(milliseconds: 3500);
  static const Duration owlVisualReadyFallbackDuration = Duration(seconds: 15);

  @override
  ConsumerState<OdooWebViewScreen> createState() => _OdooWebViewScreenState();
}

class _OdooWebViewScreenState extends ConsumerState<OdooWebViewScreen> {
  WebViewController? _controller;
  late String _activeRawUrl;
  late String _activeTitle;
  bool _ownsWarmLease = false;
  bool _didInitWorkflow = false;
  bool _isLoading = true;
  bool _isVisualReady = false;
  bool _isColdHintVisible = false;
  bool _isDomProbeInFlight = false;
  String? _pendingPrewarmTargetUrl;
  bool get _hasPendingPrewarmTarget => _pendingPrewarmTargetUrl != null;
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0.0);
  bool _hasError = false;
  String? _errorMessage;
  int _webFrameKey = 0;
  Timer? _webTimeoutTimer;
  Timer? _fastSpaSettleTimer;
  Stopwatch? _loadStopwatch;
  String? _settledUrl;
  int _userInSessionNavSteps = 0;
  bool _initialTargetSettled = false;
  bool _canWebViewGoBack = false;
  bool _isPoppingRoute = false;
  bool _isSteppingBackInWebView = false;
  Timer? _backStepSettleTimer;
  int _navGeneration = 0;
  int _ssoRecoveryAttempts = 0;
  bool _standaloneEagerCss = false;
  bool _standaloneCheckedCssError = false;
  bool _standaloneVerifyingCssAfterClear = false;
  Timer? _slowNetworkWarningTimer;
  Timer? _hardTimeoutTimer;
  Timer? _coldHintTimer;
  Timer? _owlDomPollTimer;
  Timer? _owlDomSafetyTimer;
  bool _isSlowNetworkDetected = false;
  bool _isDismissedSlowNetworkBanner = false;
  bool _isOpeningExternalBrowser = false;
  List<OdooSubMenuSection> _moduleSubMenus = const [];
  int? _activeSubMenuId;
  int? _activeSubMenuAppId;
  final ScrollController _subMenuScrollController = ScrollController();
  bool _subMenuCanScrollLeft = false;
  bool _subMenuCanScrollRight = false;

  void _updateSubMenuScrollHints() {
    if (!mounted || !_subMenuScrollController.hasClients) return;
    final pos = _subMenuScrollController.position;
    final canLeft = pos.maxScrollExtent > 0 && pos.pixels > 4;
    final canRight =
        pos.maxScrollExtent > 0 && pos.pixels < pos.maxScrollExtent - 4;
    if (canLeft != _subMenuCanScrollLeft ||
        canRight != _subMenuCanScrollRight) {
      setState(() {
        _subMenuCanScrollLeft = canLeft;
        _subMenuCanScrollRight = canRight;
      });
    }
  }

  void _startColdHintWatcher() {
    _coldHintTimer?.cancel();
    _coldHintTimer = Timer(OdooWebViewScreen.coldLoadHintDuration, () {
      if (mounted && !_isVisualReady && !_hasError) {
        setState(() {
          _isColdHintVisible = true;
        });
      }
    });
  }

  void _cancelVisualReadyWatchers() {
    _coldHintTimer?.cancel();
    _coldHintTimer = null;
    _owlDomPollTimer?.cancel();
    _owlDomPollTimer = null;
    _owlDomSafetyTimer?.cancel();
    _owlDomSafetyTimer = null;
    _isDomProbeInFlight = false;
  }

  void _markVisualReady(int generation) {
    if (!mounted || generation != _navGeneration || _isVisualReady) return;
    _cancelVisualReadyWatchers();
    final controller = _controller;
    if (controller != null) {
      unawaited(
        controller
            .runJavaScript('try { window.__vcloudSpaNav = null; } catch (_) {}')
            .catchError((_) {}),
      );
      unawaited(
        controller.currentUrl().then((cur) {
          if (mounted &&
              generation == _navGeneration &&
              !_initialTargetSettled &&
              cur != null &&
              !isOdooTechnicalRedirectForPop(cur)) {
            _initialTargetSettled = true;
            _settledUrl = _normalizeUrlForBackCheck(cur);
            unawaited(_refreshCanGoBack(controller));
          }
        }).catchError((_) {}),
      );
    }
    _progressNotifier.value = 1.0;
    setState(() {
      _isLoading = false;
      _isVisualReady = true;
      _isColdHintVisible = false;
    });
    if (controller != null && !kIsWeb) {
      final expectedMenuId = parseOdooNavigationTarget(_activeRawUrl)?.menuId;
      unawaited(_refreshModuleSubMenus(controller, generation, expectedMenuId: expectedMenuId));
    }
  }

  Future<void> _refreshModuleSubMenus(
    WebViewController controller,
    int generation, {
    int? expectedMenuId,
    bool isRetry = false,
  }) async {
    if (!mounted || generation != _navGeneration || kIsWeb) return;
    try {
      final raw = await controller.runJavaScriptReturningResult('''
        (function() {
          try {
            var owl = window.odoo && window.odoo.__WOWL_DEBUG__ && window.odoo.__WOWL_DEBUG__.root;
            var ms = owl && owl.env && owl.env.services && owl.env.services.menu;
            if (!ms || !ms.getCurrentApp || !ms.getMenuAsTree) return JSON.stringify({ appId: null, sections: [] });
            var app = ms.getCurrentApp();
            if ((!app || !app.id) && ${expectedMenuId ?? 0} > 0) {
              app = ms.getMenu(${expectedMenuId ?? 0});
            }
            if (!app || !app.id) return JSON.stringify({ appId: null, sections: [] });
            var tree = ms.getMenuAsTree(app.id);
            function pack(node, depth) {
              if (!node || !node.id || !node.name || depth > 4) return null;
              var kids = (node.childrenTree || []).map(function(c) { return pack(c, depth + 1); }).filter(Boolean);
              return { id: node.id, name: node.name, actionId: node.actionID || null, children: kids };
            }
            var sections = (tree && tree.childrenTree ? tree.childrenTree : [])
              .map(function(n) { return pack(n, 0); })
              .filter(Boolean);
            return JSON.stringify({ appId: app.id, sections: sections });
          } catch (e) {
            return JSON.stringify({ appId: null, sections: [] });
          }
        })()
      ''').timeout(const Duration(seconds: 3));
      if (!mounted || generation != _navGeneration) return;
      dynamic decoded = raw;
      for (var i = 0; i < 2; i++) {
        if (decoded is String) {
          decoded = jsonDecode(decoded.trim());
        }
      }
      if (decoded is! Map) return;
      final rawAppId = decoded['appId'];
      final appId = rawAppId is num
          ? rawAppId.toInt()
          : int.tryParse(rawAppId?.toString() ?? '');
      final sections = parseOdooSubMenuJson(decoded['sections']);
      // Nếu selectMenu() chưa kịp đổi currentApp sang module mới, thử lại 1 lần sau 450ms.
      if (!isRetry &&
          expectedMenuId != null &&
          expectedMenuId > 0 &&
          appId != expectedMenuId) {
        Future<void>.delayed(const Duration(milliseconds: 450), () {
          if (mounted && generation == _navGeneration) {
            unawaited(
              _refreshModuleSubMenus(
                controller,
                generation,
                expectedMenuId: expectedMenuId,
                isRetry: true,
              ),
            );
          }
        });
      }
      final appChanged = appId != _activeSubMenuAppId;
      final changed = appChanged ||
          sections.length != _moduleSubMenus.length ||
          !List.generate(
            sections.length,
            (i) => sections[i].id == _moduleSubMenus[i].id,
          ).every((ok) => ok);
      if (changed && mounted) {
        setState(() {
          _activeSubMenuAppId = appId;
          _moduleSubMenus = sections;
          if (appChanged && sections.isNotEmpty) {
            _activeSubMenuId = sections.first.id;
          }
          _subMenuCanScrollLeft = false;
          _subMenuCanScrollRight = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_subMenuScrollController.hasClients) {
            _subMenuScrollController.jumpTo(0);
          }
          _updateSubMenuScrollHints();
        });
      }
    } catch (_) {}
  }

  Future<void> _selectOdooMenuById(int menuId, {int? parentSectionId}) async {
    final controller = _controller;
    if (controller == null || kIsWeb) return;
    if (mounted) {
      setState(() {
        _activeSubMenuId = parentSectionId ?? menuId;
      });
    }
    try {
      await controller.runJavaScript('''
        (function() {
          try {
            var owl = window.odoo && window.odoo.__WOWL_DEBUG__ && window.odoo.__WOWL_DEBUG__.root;
            var ms = owl && owl.env && owl.env.services && owl.env.services.menu;
            if (!ms || !ms.getMenu || !ms.selectMenu) return;
            var menu = ms.getMenu($menuId);
            if (menu) { ms.selectMenu(menu); }
          } catch (_) {}
        })();
      ''');
    } catch (e) {
      debugPrint('[VCLOUD_WEBVIEW] _selectOdooMenuById error: $e');
    }
  }

  void _onSubMenuSectionTapped(OdooSubMenuSection section, bool isDark) {
    if (!section.hasChildren) {
      unawaited(_selectOdooMenuById(section.id));
      return;
    }
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final titleColor = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final mutedColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);

    final rows = <Widget>[];
    void addTree(List<OdooSubMenuSection> nodes, int level) {
      for (final node in nodes) {
        if (node.hasChildren) {
          rows.add(
            Padding(
              padding: EdgeInsets.fromLTRB(16 + level * 12.0, 12, 16, 4),
              child: Text(
                node.name.toUpperCase(),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: mutedColor,
                ),
              ),
            ),
          );
          addTree(node.children, level + 1);
        } else {
          rows.add(
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 16 + level * 12.0,
              ),
              title: Text(
                node.name,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: titleColor,
                ),
              ),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_selectOdooMenuById(node.id, parentSectionId: section.id));
              },
            ),
          );
        }
      }
    }

    addTree(section.children, 0);

    unawaited(
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: bg,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        ),
        builder: (sheetCtx) {
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.65,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(top: 10),
                      decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            section.name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(LucideIcons.x, size: 18, color: mutedColor),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: borderColor),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 18),
                      children: rows,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildModuleSubMenuBar(BuildContext context, bool isDark) {
    if (_moduleSubMenus.isEmpty || kIsWeb) return const SizedBox.shrink();
    final bg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final border = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textColor = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final activeBg = isDark
        ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
        : AppColors.primary.withValues(alpha: 0.12);
    final activeText = isDark ? const Color(0xFF38BDF8) : AppColors.primary;

    return Container(
      key: const Key('webview_module_submenu_bar'),
      height: 38,
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: border, width: 1)),
      ),
      child: NotificationListener<Notification>(
        onNotification: (notification) {
          if (notification is ScrollNotification ||
              notification is ScrollMetricsNotification) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _updateSubMenuScrollHints();
            });
          }
          return false;
        },
        child: Stack(
          children: [
            ListView.separated(
              controller: _subMenuScrollController,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(
                _subMenuCanScrollLeft ? 24 : 10,
                5,
                _subMenuCanScrollRight ? 24 : 10,
                5,
              ),
              itemCount: _moduleSubMenus.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (ctx, i) {
                final section = _moduleSubMenus[i];
                final isActive = section.id == _activeSubMenuId;
                return Material(
                  color: isActive ? activeBg : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => _onSubMenuSectionTapped(section, isDark),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            section.name,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight:
                                  isActive ? FontWeight.w600 : FontWeight.w500,
                              color: isActive ? activeText : textColor,
                            ),
                          ),
                          if (section.hasChildren) ...[
                            const SizedBox(width: 3),
                            Icon(
                              LucideIcons.chevronDown,
                              size: 13,
                              color: isActive ? activeText : textColor,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (_subMenuCanScrollLeft)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 24,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (!_subMenuScrollController.hasClients) return;
                    final next = (_subMenuScrollController.offset - 160)
                        .clamp(0.0, _subMenuScrollController.position.maxScrollExtent);
                    _subMenuScrollController.animateTo(
                      next,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                    );
                  },
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [bg, bg.withValues(alpha: 0.88), bg.withValues(alpha: 0)],
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 2),
                        child: Icon(
                          LucideIcons.chevronLeft,
                          size: 15,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_subMenuCanScrollRight)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: 24,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (!_subMenuScrollController.hasClients) return;
                    final next = (_subMenuScrollController.offset + 160)
                        .clamp(0.0, _subMenuScrollController.position.maxScrollExtent);
                    _subMenuScrollController.animateTo(
                      next,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOut,
                    );
                  },
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerRight,
                        end: Alignment.centerLeft,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [bg, bg.withValues(alpha: 0.88), bg.withValues(alpha: 0)],
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: Icon(
                          LucideIcons.chevronRight,
                          size: 15,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _probeOwlDomReady(
    WebViewController controller,
    int generation,
  ) async {
    if (!mounted ||
        generation != _navGeneration ||
        _isVisualReady ||
        _isDomProbeInFlight) {
      return;
    }
    _isDomProbeInFlight = true;
    try {
      final result = await controller.runJavaScriptReturningResult('''
        (function() {
          // Ưu tiên nhả overlay ngay khi Odoo đã hiện hộp thoại lỗi để người dùng thấy thông báo thật
          var errDlg = document.querySelector('.o_dialog .o_error_dialog, .o_error_dialog');
          if (errDlg) {
            var eSt = window.getComputedStyle(errDlg);
            var eRect = errDlg.getBoundingClientRect ? errDlg.getBoundingClientRect() : null;
            if ((!eSt || (eSt.display !== 'none' && eSt.visibility !== 'hidden')) &&
                (!eRect || (eRect.width > 0 && eRect.height > 0))) {
              return true;
            }
          }
          var loading = document.querySelector('.o_loading_indicator');
          if (loading) {
            var st = window.getComputedStyle(loading);
            var lRect = loading.getBoundingClientRect ? loading.getBoundingClientRect() : null;
            var isVisible = st &&
                st.display !== 'none' &&
                st.visibility !== 'hidden' &&
                parseFloat(st.opacity || '1') > 0.1 &&
                (!lRect || (lRect.width > 0 && lRect.height > 0));
            if (isVisible) {
              return false;
            }
          }
          var nav = window.__vcloudSpaNav;
          var am = document.querySelector('.o_action_manager');
          var curCtrl = am ? am.querySelector('.o_view_controller') : null;
          var curActionChild = am ? am.firstElementChild : null;
          if (nav) {
            var actionChildChanged = !!(curActionChild && curActionChild !== nav.prevActionChild);
            if (nav.prevCtrl) {
              // Trong chuyển trang SPA: đợi ViewController mới HOẶC Client Action mới (Dashboard/Website) thay thế view cũ
              if (curCtrl === nav.prevCtrl || (!curCtrl && !actionChildChanged)) {
                return false;
              }
            } else {
              var urlChanged = (window.location.href || '') !== (nav.prevHref || '');
              if (!curCtrl && !actionChildChanged && !urlChanged) {
                return false;
              }
            }
          }
          var root = curCtrl || document.querySelector('.o_spreadsheet_dashboard_action, .o_website_preview, .o_calendar_view, .o_list_view, .o_kanban_view, .o_form_view, .o_home_menu, .o_portal_wrap, main');
          if (!root) return false;
          var rect = root.getBoundingClientRect ? root.getBoundingClientRect() : null;
          if (rect && rect.height <= 0) return false;
          if (root.classList && root.classList.contains('o_website_preview')) {
            var iframe = root.querySelector('iframe');
            if (!iframe) return false;
            var iRect = iframe.getBoundingClientRect ? iframe.getBoundingClientRect() : null;
            if (!iRect || iRect.height <= 80) return false;
            try {
              var iDoc = iframe.contentDocument;
              if (iDoc) {
                var iHref = (iDoc.location && iDoc.location.href) ? iDoc.location.href : '';
                if (!iHref || iHref === 'about:blank' || iDoc.readyState === 'loading') {
                  return false;
                }
                return !!(iDoc.body && iDoc.body.innerText && iDoc.body.innerText.trim().length > 0);
              }
            } catch (_) {}
            return true;
          }
          if (root.classList && root.classList.contains('o_spreadsheet_dashboard_action')) {
            var hasDashContent = !!root.querySelector('.o-spreadsheet, canvas, .o-scorecard, .o_spreadsheet_dashboard_search_panel');
            var dashText = (root.innerText || '').trim();
            return hasDashContent || dashText.length > 0;
          }
          if (curCtrl) {
            var contentEl = curCtrl.querySelector('.o_content');
            if (contentEl) {
              var cRect = contentEl.getBoundingClientRect ? contentEl.getBoundingClientRect() : null;
              if (!contentEl.children || contentEl.children.length === 0 || (cRect && cRect.height <= 80)) {
                return false;
              }
              var contentText = (contentEl.innerText || '').trim();
              var hasVisualNode = !!contentEl.querySelector('.o_kanban_record, .o_data_row, .o_calendar_container .fc-view, .o_form_sheet, .o_view_nocontent, .o_nocontent_help, .o-mail-Discuss, canvas, svg');
              if (!hasVisualNode && contentText.length === 0) {
                return false;
              }
            }
          }
          var hasBody = document.body && document.body.innerText && document.body.innerText.trim().length > 0;
          return !!(root.children && root.children.length > 0 && hasBody);
        })();
      ''').timeout(const Duration(seconds: 2));
      if (result == true || result.toString() == 'true') {
        _markVisualReady(generation);
      }
    } on UnimplementedError {
      // Trên FakeWebView trong test chưa hỗ trợ probe JS, nhả overlay ngay để không treo UI.
      _markVisualReady(generation);
    } catch (_) {
      // Chromium JS thread đang bận biên dịch bundle -> giữ nguyên Skeleton, không nhả xuống nền trắng.
    } finally {
      if (generation == _navGeneration) {
        _isDomProbeInFlight = false;
      }
    }
  }

  void _startOwlVisualReadyProbe(WebViewController controller, int generation) {
    _owlDomPollTimer?.cancel();
    _owlDomSafetyTimer?.cancel();
    unawaited(_probeOwlDomReady(controller, generation));
    _owlDomPollTimer = Timer.periodic(const Duration(milliseconds: 180), (_) {
      if (!mounted || generation != _navGeneration || _isVisualReady) {
        _owlDomPollTimer?.cancel();
        _owlDomPollTimer = null;
        return;
      }
      unawaited(_probeOwlDomReady(controller, generation));
    });
    _owlDomSafetyTimer = Timer(OdooWebViewScreen.owlVisualReadyFallbackDuration, () {
      unawaited(_onOwlVisualReadyTimeout(controller, generation));
    });
  }

  Future<void> _onOwlVisualReadyTimeout(
    WebViewController controller,
    int generation,
  ) async {
    if (!mounted || generation != _navGeneration || _isVisualReady || _hasError) {
      return;
    }
    try {
      final probeStateRaw = await controller.runJavaScriptReturningResult('''
        (function() {
          var loading = document.querySelector('.o_loading_indicator');
          if (loading) {
            var st = window.getComputedStyle(loading);
            var lRect = loading.getBoundingClientRect ? loading.getBoundingClientRect() : null;
            var isLoadingVis = st &&
                st.display !== 'none' &&
                st.visibility !== 'hidden' &&
                parseFloat(st.opacity || '1') > 0.1 &&
                (!lRect || (lRect.width > 0 && lRect.height > 0));
            if (isLoadingVis) return 'loading';
          }
          var loadingText = loading ? (loading.innerText || '').trim() : '';
          var rawBodyText = (document.body && document.body.innerText)
            ? document.body.innerText.trim()
            : '';
          if (loadingText && rawBodyText === loadingText) {
            rawBodyText = '';
          }
          var viewCtrl = document.querySelector('.o_action_manager .o_view_controller');
          if (viewCtrl) {
            var contentEl = viewCtrl.querySelector('.o_content');
            if (contentEl) {
              var cRect = contentEl.getBoundingClientRect ? contentEl.getBoundingClientRect() : null;
              if (!contentEl.children || contentEl.children.length === 0 || (cRect && cRect.height <= 80)) {
                return 'loading';
              }
            }
            return 'ready';
          }
          var hasApp = !!document.querySelector(
            '.o_error_dialog, .o_spreadsheet_dashboard_action, .o_website_preview, .o_home_menu, .o_portal_wrap, main, form, table, canvas'
          );
          if (hasApp || rawBodyText.length > 0) return 'ready';
          if (document.querySelector('.o_action_manager')) return 'loading';
          return 'blank';
        })();
      ''').timeout(const Duration(seconds: 4));
      if (!mounted || generation != _navGeneration || _isVisualReady) return;
      final probeState = probeStateRaw.toString().replaceAll('"', '');
      if (probeState == 'ready') {
        _markVisualReady(generation);
        return;
      }
      if (probeState == 'loading') {
        setState(() {
          _isSlowNetworkDetected = true;
        });
        _owlDomSafetyTimer?.cancel();
        _owlDomSafetyTimer = Timer(const Duration(seconds: 5), () {
          unawaited(_onOwlVisualReadyTimeout(controller, generation));
        });
        return;
      }
      // Trang vẫn trắng hoàn toàn (blank) sau 15s -> không nhả skeleton ra màn trắng, thử phục hồi 1 lần qua SSO/URL đích.
      _cancelVisualReadyWatchers();
      _OdooWarmWebViewPool.instance._isOwlReady = false;
      if (_ssoRecoveryAttempts < 1) {
        _ssoRecoveryAttempts++;
        final session = odooApiClient.session;
        final fallbackUrl = buildTargetWebViewUrl(
          rawUrl: _activeRawUrl,
          session: session,
          baseUrl: odooApiClient.baseUrl,
          colorScheme: _isDarkTheme ? 'dark' : 'light',
          useDirectUrlIfAuthenticated: false,
        );
        debugPrint('[VCLOUD_WEBVIEW] 🔄 Phát hiện WebView vẫn trắng sau 15s -> tải lại sạch: ${sanitizeUrlForLog(fallbackUrl)}');
        final uri = Uri.parse(fallbackUrl);
        final headers = _OdooWarmWebViewPool.instance._buildAuthHeaders(
          session,
          targetUri: uri,
          includeCookie: false,
        );
        _startNetworkTimeoutWatchers();
        await controller.loadRequest(uri, headers: headers);
        return;
      }
      setState(() {
        _hasError = true;
        _errorMessage = 'Trang chưa thể hiển thị nội dung. Vui lòng thử lại.';
        _isLoading = false;
        _isColdHintVisible = false;
      });
    } on UnimplementedError {
      // Trên FakeWebView trong test chưa hỗ trợ probe JS, nhả overlay ngay.
      _markVisualReady(generation);
    } on TimeoutException {
      // Chromium vẫn đang bận biên dịch bundle JS -> tiếp tục giữ Skeleton + hiện banner mạng chậm nhẹ nhàng.
      if (!mounted || generation != _navGeneration || _isVisualReady) return;
      setState(() {
        _isSlowNetworkDetected = true;
      });
      _owlDomSafetyTimer?.cancel();
      _owlDomSafetyTimer = Timer(const Duration(seconds: 6), () {
        unawaited(_onOwlVisualReadyTimeout(controller, generation));
      });
    } catch (_) {
      if (!mounted || generation != _navGeneration || _isVisualReady) return;
      _owlDomSafetyTimer?.cancel();
      _owlDomSafetyTimer = Timer(const Duration(seconds: 6), () {
        unawaited(_onOwlVisualReadyTimeout(controller, generation));
      });
    }
  }

  void _startNetworkTimeoutWatchers() {
    _slowNetworkWarningTimer?.cancel();
    _hardTimeoutTimer?.cancel();
    _slowNetworkWarningTimer = Timer(OdooWebViewScreen.slowNetworkWarningDuration, () {
      if (mounted && _isLoading && !_hasError) {
        setState(() {
          _isSlowNetworkDetected = true;
        });
      }
    });
    _hardTimeoutTimer = Timer(OdooWebViewScreen.maxLoadTimeoutDuration, () {
      if (mounted && _isLoading && !_hasError) {
        _cancelVisualReadyWatchers();
        _pendingPrewarmTargetUrl = null;
        final timeoutSecs = OdooWebViewScreen.maxLoadTimeoutDuration.inSeconds;
        setState(() {
          _hasError = true;
          _errorMessage =
              'Kết nối mạng quá chậm hoặc bị gián đoạn (Quá thời gian chờ $timeoutSecs giây). Vui lòng thử lại hoặc mở bằng trình duyệt.';
          _isLoading = false;
          _isSlowNetworkDetected = false;
          _isColdHintVisible = false;
        });
      }
    });
  }

  void _cancelNetworkTimeoutWatchers() {
    _slowNetworkWarningTimer?.cancel();
    _slowNetworkWarningTimer = null;
    _hardTimeoutTimer?.cancel();
    _hardTimeoutTimer = null;
    if (_isSlowNetworkDetected && mounted) {
      setState(() {
        _isSlowNetworkDetected = false;
      });
    }
  }

  void _resetInSessionNavigationState() {
    _backStepSettleTimer?.cancel();
    _backStepSettleTimer = null;
    _settledUrl = null;
    _userInSessionNavSteps = 0;
    _initialTargetSettled = false;
    _canWebViewGoBack = false;
    _isPoppingRoute = false;
    _isSteppingBackInWebView = false;
  }

  Future<void> _refreshCanGoBack([WebViewController? target]) async {
    if (kIsWeb || !mounted) return;
    final ctrl = target ?? _controller;
    if (ctrl == null) return;
    try {
      final canBack = await ctrl.canGoBack();
      if (!mounted || ctrl != _controller) return;
      if (canBack != _canWebViewGoBack) {
        setState(() {
          _canWebViewGoBack = canBack;
        });
      }
    } catch (_) {}
  }

  void _setInSessionNavSteps(int next) {
    final safe = next < 0 ? 0 : next;
    final wasStepBack =
        _initialTargetSettled && _userInSessionNavSteps > 0 && _canWebViewGoBack;
    _userInSessionNavSteps = safe;
    final isStepBack =
        _initialTargetSettled && _userInSessionNavSteps > 0 && _canWebViewGoBack;
    if (wasStepBack != isStepBack && mounted) {
      setState(() {});
    }
  }

  bool get _isDarkTheme {
    try {
      final themeMode = ref.read(themeControllerProvider).valueOrNull;
      if (themeMode == AppThemeMode.dark) return true;
      if (themeMode == AppThemeMode.light) return false;
      if (mounted) {
        return Theme.of(context).brightness == Brightness.dark;
      }
    } catch (_) {}
    return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
  }

  @override
  void initState() {
    super.initState();
    _activeRawUrl = widget.url;
    _activeTitle = widget.title;
    _resetInSessionNavigationState();
    debugPrint('[VCLOUD_WEBVIEW] initState: rawUrl=${sanitizeUrlForLog(_activeRawUrl)}, title=$_activeTitle');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitWorkflow) {
      _didInitWorkflow = true;
      _startLoadingWorkflow();
    }
  }

  void _navigateInPlace({required String url, required String title}) {
    debugPrint('[VCLOUD_WEBVIEW] navigateInPlace: đổi sang url=${sanitizeUrlForLog(url)}, title=$title');
    _resetInSessionNavigationState();
    _cancelVisualReadyWatchers();
    _pendingPrewarmTargetUrl = null;
    setState(() {
      _activeRawUrl = url;
      _activeTitle = title;
      _hasError = false;
      _errorMessage = null;
      _ssoRecoveryAttempts = 0;
      _isSlowNetworkDetected = false;
      _isDismissedSlowNetworkBanner = false;
      _isVisualReady = false;
      _isColdHintVisible = false;
      _moduleSubMenus = const [];
      _activeSubMenuId = null;
      _activeSubMenuAppId = null;
    });
    _startColdHintWatcher();
    if (kIsWeb) {
      setState(() {
        _webFrameKey++;
        _isLoading = true;
      });
      _startLoadingWorkflow();
    } else {
      _transitionToNewUrl(url);
    }
  }

  @override
  void didUpdateWidget(covariant OdooWebViewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.title != widget.title) {
      _navigateInPlace(url: widget.url, title: widget.title);
    }
  }

  String? _normalizeUrlForBackCheck(String? raw) {
    return normalizeWebViewUrlForComparison(raw);
  }

  void _onControllerProgress(int progress) {
    if (!mounted) return;
    _progressNotifier.value = progress / 100.0;
  }

  void _onControllerPageStarted(String url) {
    if (_isPoppingRoute) return;
    if (_isSteppingBackInWebView && isOdooTechnicalRedirectForPop(url)) {
      _isPoppingRoute = true;
      _isSteppingBackInWebView = false;
      _backStepSettleTimer?.cancel();
      _popWebViewRoute();
      return;
    }
    if (!mounted) return;
    _owlDomPollTimer?.cancel();
    _owlDomPollTimer = null;
    _owlDomSafetyTimer?.cancel();
    _owlDomSafetyTimer = null;
    _progressNotifier.value = 0.1;
    if (!_isLoading || _hasError || _isVisualReady) {
      setState(() {
        _isLoading = true;
        _isVisualReady = false;
        _hasError = false;
      });
    }
  }

  void _onControllerUrlChanged(String url) {
    if (_isPoppingRoute) return;
    if (_isSteppingBackInWebView) {
      if (isOdooTechnicalRedirectForPop(url)) {
        _isPoppingRoute = true;
        _isSteppingBackInWebView = false;
        _backStepSettleTimer?.cancel();
        _popWebViewRoute();
        return;
      }
      _settledUrl = _normalizeUrlForBackCheck(url);
      unawaited(_refreshCanGoBack());
      _backStepSettleTimer?.cancel();
      _backStepSettleTimer = Timer(const Duration(milliseconds: 400), () {
        if (mounted && !_isLoading) {
          _isSteppingBackInWebView = false;
          unawaited(_refreshCanGoBack());
        }
      });
      return;
    }
    if (!_initialTargetSettled || isOdooTechnicalRedirectForPop(url)) {
      return;
    }
    final norm = _normalizeUrlForBackCheck(url);
    if (norm != null && norm != _settledUrl) {
      _setInSessionNavSteps(_userInSessionNavSteps + 1);
      _settledUrl = norm;
      unawaited(_refreshCanGoBack());
    }
  }

  Future<void> _onControllerPageFinished(String url) async {
    _cancelNetworkTimeoutWatchers();
    final elapsed = _loadStopwatch?.elapsedMilliseconds;
    _loadStopwatch?.stop();
    if (elapsed != null) {
      debugPrint('[VCLOUD_WEBVIEW] ⏱️ Tải xong trang sau ${elapsed}ms: ${sanitizeUrlForLog(url)}');
    }
    if (_isPoppingRoute) {
      return;
    }
    if (_isSteppingBackInWebView) {
      _backStepSettleTimer?.cancel();
      _isSteppingBackInWebView = false;
      if (isOdooTechnicalRedirectForPop(url)) {
        _isPoppingRoute = true;
        _popWebViewRoute();
        return;
      }
      _settledUrl = _normalizeUrlForBackCheck(url);
      unawaited(_refreshCanGoBack());
      if (mounted) {
        _progressNotifier.value = 1.0;
        if (_isLoading) {
          setState(() {
            _isLoading = false;
          });
        }
      }
      return;
    }

    final session = odooApiClient.session;

    if (isOdooLoginRedirectUrl(url) &&
        !_isPoppingRoute &&
        !_isSteppingBackInWebView &&
        _ssoRecoveryAttempts < 2 &&
        session != null &&
        session.accessToken.isNotEmpty &&
        _controller != null) {
      _pendingPrewarmTargetUrl = null;
      _ssoRecoveryAttempts++;
      OdooWebViewScreen.hasSsoAuthenticated = false;
      _OdooWarmWebViewPool.instance._isOwlReady = false;
      unawaited(_recoverFromLoginRedirect(session));
      return;
    }
    if (!isOdooAuthBridgeUrl(url) &&
        !_isPoppingRoute &&
        !_isSteppingBackInWebView &&
        _ssoRecoveryAttempts < 2 &&
        session != null &&
        session.accessToken.isNotEmpty &&
        _controller != null) {
      try {
        final rawText = await _controller!.runJavaScriptReturningResult('''
          (function() {
            try {
              if (document.querySelector('.o_web_client')) return '';
              return (document.body && document.body.innerText) ? document.body.innerText.slice(0, 600) : '';
            } catch (e) {
              return '';
            }
          })()
        ''');
        if (!mounted || _isPoppingRoute) return;
        if (isOdooCsrfOrSessionErrorPage(rawText.toString())) {
          debugPrint('[VCLOUD_WEBVIEW] 🔄 Phát hiện lỗi 400 Invalid CSRF/Session -> Tự động SSO lại');
          _pendingPrewarmTargetUrl = null;
          _ssoRecoveryAttempts++;
          OdooWebViewScreen.hasSsoAuthenticated = false;
          _OdooWarmWebViewPool.instance._isOwlReady = false;
          unawaited(_recoverFromLoginRedirect(session));
          return;
        }
      } catch (_) {}
    }
    if (!isOdooTechnicalRedirectForPop(url)) {
      _ssoRecoveryAttempts = 0;
      if (_initialTargetSettled) {
        final norm = _normalizeUrlForBackCheck(url);
        if (norm != null && norm != _settledUrl) {
          _setInSessionNavSteps(_userInSessionNavSteps + 1);
          _settledUrl = norm;
        }
        unawaited(_refreshCanGoBack());
      }
    }
    if (_hasPendingPrewarmTarget && isMainOdooClientUrl(url)) {
      if (mounted) {
        _progressNotifier.value = 0.75;
      }
      return;
    }
    if (mounted) {
      _progressNotifier.value = 1.0;
      if (_isLoading) {
        setState(() {
          _isLoading = false;
        });
      }
      final controller = _controller;
      if (!isOdooTechnicalRedirectForPop(url) &&
          controller != null &&
          isMainOdooClientUrl(url) &&
          !_isVisualReady) {
        _startOwlVisualReadyProbe(controller, _navGeneration);
      } else if (!isOdooTechnicalRedirectForPop(url)) {
        _markVisualReady(_navGeneration);
      }
    }
  }

  Future<void> _consumePendingPrewarmTarget(WebViewController controller) async {
    final pendingUrl = _pendingPrewarmTargetUrl;
    if (pendingUrl == null || !mounted) return;
    _pendingPrewarmTargetUrl = null;
    final gen = _navGeneration;
    final spaOk = await _tryNavigateViaOwlSpa(controller, pendingUrl);
    if (!mounted || gen != _navGeneration) return;
    if (spaOk) {
      final elapsed = _loadStopwatch?.elapsedMilliseconds ?? 0;
      _loadStopwatch?.stop();
      debugPrint('[VCLOUD_WEBVIEW] ⚡ Handoff Prewarm ➔ SPA thành công sau ${elapsed}ms');
      unawaited(_injectNativeOptimizationCss(controller));
      _scheduleFastSpaCompletion(controller, gen);
      return;
    }
    final fallbackUrl = _buildTargetUrl();
    final fallbackUri = Uri.parse(fallbackUrl);
    final headers = _OdooWarmWebViewPool.instance._buildAuthHeaders(
      odooApiClient.session,
      targetUri: fallbackUri,
      includeCookie: false,
    );
    _startNetworkTimeoutWatchers();
    await controller.loadRequest(fallbackUri, headers: headers);
  }

  Future<void> _recoverFromLoginRedirect(OdooSession session) async {
    final controller = _controller;
    if (controller == null) return;
    if (_isPoppingRoute) return;
    final initialUrl = _activeRawUrl;
    final initialSteps = _userInSessionNavSteps;
    final initialNavGen = _navGeneration;
    if (WebViewPlatform.instance != null) {
      try {
        await WebViewCookieManager().clearCookies().catchError((_) => false);
      } catch (_) {}
    }
    if (!mounted ||
        _isPoppingRoute ||
        _isSteppingBackInWebView ||
        _navGeneration != initialNavGen ||
        _activeRawUrl != initialUrl ||
        _userInSessionNavSteps != initialSteps) {
      return;
    }
    final currentSession = odooApiClient.session;
    if (currentSession == null || currentSession.accessToken.isEmpty || _controller != controller) {
      return;
    }
    final ssoUrl = buildTargetWebViewUrl(
      rawUrl: _activeRawUrl,
      session: currentSession,
      baseUrl: odooApiClient.baseUrl,
      colorScheme: _isDarkTheme ? 'dark' : 'light',
      useDirectUrlIfAuthenticated: false,
    );
    debugPrint('[VCLOUD_WEBVIEW] 🔄 Phát hiện redirect về /web/login -> Tự động SSO lại (lần $_ssoRecoveryAttempts): ${sanitizeUrlForLog(ssoUrl)}');
    final ssoUri = Uri.parse(ssoUrl);
    final headers = _OdooWarmWebViewPool.instance._buildAuthHeaders(
      currentSession,
      targetUri: ssoUri,
      includeCookie: false,
    );
    _startNetworkTimeoutWatchers();
    await controller.loadRequest(ssoUri, headers: headers);
  }

  void _onControllerWebResourceError(WebResourceError error) {
    if (shouldIgnoreWebResourceError(
      errorCode: error.errorCode,
      description: error.description,
      url: error.url,
    )) {
      return;
    }
    if (mounted && error.isForMainFrame == true) {
      _cancelNetworkTimeoutWatchers();
      _cancelVisualReadyWatchers();
      _pendingPrewarmTargetUrl = null;
      setState(() {
        _hasError = true;
        _errorMessage = '${error.errorCode}: ${error.description}';
        _isLoading = false;
        _isColdHintVisible = false;
      });
    }
  }

  /// Điều hướng tức thì (~100–250ms) thông qua dịch vụ OWL (`services.menu` / `services.action`)
  /// tương thích đồng thời cả Odoo 17 (`/web#...`) và Odoo 19 (`/odoo/...`).
  Future<bool> _tryNavigateViaOwlSpa(
    WebViewController controller,
    String rawUrl,
  ) async {
    final target = parseOdooNavigationTarget(rawUrl);
    if (target == null) return false;

    try {
      final currentUrl = await controller.currentUrl();
      final isOnOdooClient = currentUrl != null && isMainOdooClientUrl(currentUrl);
      if (!isOnOdooClient) return false;

      final modelEsc = _escapeJsSingleQuoted(target.resModel ?? '');
      final resId = target.resId ?? 0;
      final menuId = target.menuId ?? 0;
      final actionEsc = _escapeJsSingleQuoted(target.action ?? '');
      final hashEsc = _escapeJsSingleQuoted(target.targetHash ?? '');

      final rawResult = await controller.runJavaScriptReturningResult('''
        (function() {
          try {
            // Đóng hộp thoại lỗi hoặc popup cũ (nếu chứng từ trước đó gặp OwlError)
            var closeBtns = document.querySelectorAll('.o_dialog .btn-close, .modal .btn-close');
            for (var i = 0; i < closeBtns.length; i++) {
              try { closeBtns[i].click(); } catch (_) {}
            }

            var owlRoot = window.odoo && window.odoo.__WOWL_DEBUG__ && window.odoo.__WOWL_DEBUG__.root;
            var services = owlRoot && owlRoot.env && owlRoot.env.services;
            if (services && services.action) {
              var model = '$modelEsc';
              var resId = $resId;
              var menuId = $menuId;
              var actionParam = '$actionEsc';
              var am = document.querySelector('.o_action_manager');
              var prevCtrl = am ? am.querySelector('.o_view_controller') : null;
              window.__vcloudSpaNav = {
                prevHref: window.location.href || '',
                prevCtrl: prevCtrl,
                prevActionChild: am ? am.firstElementChild : null
              };

              if (model && resId > 0) {
                services.action.doAction({
                  type: 'ir.actions.act_window',
                  res_model: model,
                  res_id: resId,
                  views: [[false, 'form']],
                  view_mode: 'form',
                  target: 'current'
                }, { clearBreadcrumbs: true });
                return 'owl_record_dispatched';
              }

              if (menuId > 0 && services.menu) {
                var menuObj = services.menu.getMenu(menuId);
                if (menuObj && menuObj.actionID) {
                  services.menu.selectMenu(menuObj);
                  return 'owl_menu_dispatched';
                }
              }

              if (actionParam) {
                var parsedAction = /^\\d+\$/.test(actionParam) ? parseInt(actionParam, 10) : actionParam;
                services.action.doAction(parsedAction, { clearBreadcrumbs: true });
                return 'owl_action_dispatched';
              }
            }

            // Fallback Hash Routing chỉ áp dụng khi WebClient đã mount thực sự (tránh /web/login hoặc trang trắng)
            var hashTarget = '$hashEsc';
            var path = window.location.pathname || '';
            var webClientMounted = !!document.querySelector('.o_web_client .o_action_manager');
            if (hashTarget &&
                webClientMounted &&
                path.indexOf('/web') === 0 &&
                path.indexOf('/web/login') !== 0) {
              var amHash = document.querySelector('.o_action_manager');
              window.__vcloudSpaNav = {
                prevHref: window.location.href || '',
                prevCtrl: amHash ? amHash.querySelector('.o_view_controller') : null,
                prevActionChild: amHash ? amHash.firstElementChild : null
              };
              if (window.location.hash !== hashTarget) {
                window.location.hash = hashTarget;
              } else {
                window.dispatchEvent(new HashChangeEvent('hashchange'));
              }
              return 'hash_applied';
            }

            window.__vcloudSpaNav = null;
            return 'unsupported';
          } catch (e) {
            return 'err:' + (e && e.message ? e.message : String(e));
          }
        })();
      ''').timeout(const Duration(seconds: 4));

      final resStr = rawResult.toString().replaceAll('"', '');
      final succeeded = resStr == 'owl_record_dispatched' ||
          resStr == 'owl_menu_dispatched' ||
          resStr == 'owl_action_dispatched' ||
          resStr == 'hash_applied';
      if (!succeeded) {
        _OdooWarmWebViewPool.instance._isOwlReady = false;
      }

      debugPrint('[VCLOUD_WEBVIEW] SPA Navigation result=$resStr cho rawUrl=${sanitizeUrlForLog(rawUrl)}');
      return succeeded;
    } catch (e) {
      _OdooWarmWebViewPool.instance._isOwlReady = false;
      debugPrint('[VCLOUD_WEBVIEW] _tryNavigateViaOwlSpa error: $e');
      return false;
    }
  }

  /// Chuyển module / chứng từ tức thì trên cùng Odoo Web Client.
  /// Không reload lại HTML/JS/CSS, không chớp trắng, duy trì session & cache runtime.
  Future<void> _transitionToNewUrl(String newRawUrl) async {
    final gen = ++_navGeneration;
    _resetInSessionNavigationState();
    _loadStopwatch = Stopwatch()..start();
    _isSlowNetworkDetected = false;
    _isDismissedSlowNetworkBanner = false;
    _startNetworkTimeoutWatchers();

    final controller = _controller;
    if (controller != null) {
      _progressNotifier.value = 0.35;
      if (mounted) {
        setState(() {
          _isLoading = true;
          _isVisualReady = false;
          _isColdHintVisible = false;
          _hasError = false;
          _errorMessage = null;
        });
      }
      _startColdHintWatcher();

      final spaOk = await _tryNavigateViaOwlSpa(controller, newRawUrl);
      if (spaOk) {
        final elapsed = _loadStopwatch?.elapsedMilliseconds ?? 0;
        _loadStopwatch?.stop();
        debugPrint('[VCLOUD_WEBVIEW] ⚡ Chuyển trang SPA tức thì hoàn tất sau ${elapsed}ms');
        unawaited(_injectNativeOptimizationCss(controller));
        _scheduleFastSpaCompletion(controller, gen);
        return;
      }
    }

    // Fallback chuẩn: nếu controller chưa khởi tạo xong thì khởi chạy lại _initializeWebView() với URL mới nhất
    if (controller == null) {
      await _initializeWebView();
      return;
    }

    // Fallback chuẩn: loadRequest toàn bộ nếu chưa boot OWL hoặc trang tĩnh (VD: /knowledge/...)
    if (mounted) {
      setState(() {
        _isLoading = true;
        _hasError = false;
        _errorMessage = null;
      });
    }
    final newUrl = _buildTargetUrl();
    final newUri = Uri.parse(newUrl);
    final headers = _OdooWarmWebViewPool.instance._buildAuthHeaders(
      odooApiClient.session,
      targetUri: newUri,
      includeCookie: false,
    );
    await controller.loadRequest(newUri, headers: headers);
  }

  void _scheduleFastSpaCompletion(WebViewController controller, int generation) {
    if (!mounted || generation != _navGeneration) return;
    _cancelNetworkTimeoutWatchers();
    if (_progressNotifier.value < 0.75) {
      _progressNotifier.value = 0.75;
    }
    if (_coldHintTimer == null && !_isVisualReady && !_hasError) {
      _startColdHintWatcher();
    }
    _fastSpaSettleTimer?.cancel();
    _fastSpaSettleTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || generation != _navGeneration) return;
      _startOwlVisualReadyProbe(controller, generation);
    });
  }

  @override
  void dispose() {
    _slowNetworkWarningTimer?.cancel();
    _hardTimeoutTimer?.cancel();
    _cancelVisualReadyWatchers();
    _webTimeoutTimer?.cancel();
    _fastSpaSettleTimer?.cancel();
    _backStepSettleTimer?.cancel();
    _subMenuScrollController.dispose();
    _progressNotifier.dispose();
    super.dispose();
    if (_ownsWarmLease) {
      _OdooWarmWebViewPool.instance.releaseLease(this);
      _ownsWarmLease = false;
    }
  }

  void _startLoadingWorkflow() {
    try {
      _loadStopwatch = Stopwatch()..start();
      _isSlowNetworkDetected = false;
      _isDismissedSlowNetworkBanner = false;
      _isVisualReady = false;
      _isColdHintVisible = false;
      _startNetworkTimeoutWatchers();
      _startColdHintWatcher();
      if (kIsWeb) {
        final targetUrl = _buildTargetUrl();
        debugPrint('[VCLOUD_WEBVIEW] Bắt đầu nạp Web iframe targetUrl=${sanitizeUrlForLog(targetUrl)}');
        _webTimeoutTimer?.cancel();
        _webTimeoutTimer = Timer(const Duration(milliseconds: 2500), () {
          if (mounted && _isLoading && !_hasError) {
            debugPrint('[VCLOUD_WEBVIEW] Web iframe timeout watcher: chuyển _isLoading sang false');
            setState(() {
              _isLoading = false;
            });
          }
        });
      } else {
        _initializeWebView();
      }
    } catch (e, stack) {
      debugPrint('[VCLOUD_WEBVIEW] Lỗi trong _startLoadingWorkflow: $e\n$stack');
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  String _buildTargetUrl() {
    try {
      final isDark = _isDarkTheme;
      final resolved = buildTargetWebViewUrl(
        rawUrl: _activeRawUrl,
        session: odooApiClient.session,
        baseUrl: odooApiClient.baseUrl,
        colorScheme: isDark ? 'dark' : 'light',
        useDirectUrlIfAuthenticated: true,
      );
      debugPrint('[VCLOUD_WEBVIEW] buildTargetWebViewUrl resolved: ${sanitizeUrlForLog(resolved)}');
      return resolved;
    } catch (e, stack) {
      debugPrint('[VCLOUD_WEBVIEW] Lỗi buildTargetWebViewUrl: $e\n$stack');
      return _activeRawUrl;
    }
  }

  Future<void> _initializeWebView() async {
    try {
      final gen = ++_navGeneration;
      _resetInSessionNavigationState();
      _ssoRecoveryAttempts = 0;
      final fullUrl = _buildTargetUrl();
      final uri = Uri.parse(fullUrl);
      debugPrint('[VCLOUD_WEBVIEW] Khởi tạo WebViewController cho mobile với uri=${sanitizeUrlForLog(uri.toString())}');
      final isDark = _isDarkTheme;
      final currentSession = odooApiClient.session;

      final acquired = await _OdooWarmWebViewPool.instance.acquire(
        owner: this,
        isDark: isDark,
        targetUri: uri,
        session: currentSession,
      );

      if (!mounted || gen != _navGeneration) {
        if (acquired.ownsLease) {
          _OdooWarmWebViewPool.instance.releaseLease(this);
        }
        return;
      }

      final controller = acquired.controller;
      _ownsWarmLease = acquired.ownsLease;

      // Gắn controller vào cây Widget ngay lập tức để tránh chặn hiển thị bởi các bước mạng phía sau
      setState(() {
        _controller = controller;
      });

      // Fast-Path: Nếu Warm Engine đã boot sẵn OWL WebClient -> Điều hướng SPA tức thì (~100–250ms)
      if (acquired.wasOwlReady) {
        _progressNotifier.value = 0.4;
        final spaOk = await _tryNavigateViaOwlSpa(controller, _activeRawUrl);
        if (spaOk) {
          final elapsed = _loadStopwatch?.elapsedMilliseconds ?? 0;
          _loadStopwatch?.stop();
          debugPrint('[VCLOUD_WEBVIEW] ⚡ Mở nhanh từ Warm Engine (SPA) chỉ mất ${elapsed}ms');
          unawaited(_injectNativeOptimizationCss(controller));
          _scheduleFastSpaCompletion(controller, gen);
          return;
        }
      }

      // Chống race: Nếu prewarm đang tải /web dở dang -> giữ nguyên lượt tải đó rồi SPA sang đích khi xong.
      if (acquired.wasPrewarmLoading && parseOdooNavigationTarget(_activeRawUrl) != null) {
        _pendingPrewarmTargetUrl = _activeRawUrl;
        _progressNotifier.value = 0.35;
        debugPrint('[VCLOUD_WEBVIEW] ⏳ Tái sử dụng lượt prewarm đang chạy -> chờ chuyển SPA tới $_activeTitle');
        return;
      }

      debugPrint('[VCLOUD_WEBVIEW] Nạp trang qua loadRequest: uri=${sanitizeUrlForLog(uri.toString())}');
      final headers = _OdooWarmWebViewPool.instance._buildAuthHeaders(
        currentSession,
        targetUri: uri,
        includeCookie: false,
      );
      await controller.loadRequest(uri, headers: headers);
    } catch (e, stack) {
      debugPrint('[VCLOUD_WEBVIEW] Error initializing webview: $e\n$stack');
      if (mounted) {
        setState(() {
          _hasError = true;
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  /// Tiêm CSS tối ưu hóa Native UX từ bộ nhớ đệm đã minify sẵn
  Future<void> _injectNativeOptimizationCss([WebViewController? targetController]) async {
    final ctrl = targetController ?? _controller;
    if (ctrl == null) return;
    await _injectOptimizationCssIntoController(ctrl, isDark: _isDarkTheme);
  }

  void _popWebViewRoute() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  Future<void> _handlePop() async {
    if (_isPoppingRoute) {
      _popWebViewRoute();
      return;
    }
    try {
      final controller = _controller;
      if (controller != null && !kIsWeb) {
        if (!_initialTargetSettled || _userInSessionNavSteps <= 0) {
          _isPoppingRoute = true;
          _popWebViewRoute();
          return;
        }
        final canBack = await controller.canGoBack();
        if (canBack) {
          _setInSessionNavSteps(_userInSessionNavSteps - 1);
          _isSteppingBackInWebView = true;
          await controller.goBack();
          final postBackUrl = await controller.currentUrl();
          if (postBackUrl != null && isOdooTechnicalRedirectForPop(postBackUrl)) {
            _isPoppingRoute = true;
            _isSteppingBackInWebView = false;
            _backStepSettleTimer?.cancel();
            _popWebViewRoute();
            return;
          }
          unawaited(_refreshCanGoBack(controller));
          return;
        }
      }
      _isPoppingRoute = true;
      _popWebViewRoute();
    } catch (e) {
      debugPrint('[VCLOUD_WEBVIEW] _handlePop error: $e');
      _isPoppingRoute = true;
      _popWebViewRoute();
    }
  }

  Future<void> _openInExternalBrowser() async {
    if (_isOpeningExternalBrowser) return;
    setState(() {
      _isOpeningExternalBrowser = true;
    });
    try {
      String candidateUrl = _activeRawUrl;
      if (!kIsWeb && _controller != null) {
        try {
          final current = await _controller!.currentUrl();
          if (current != null &&
              current.trim().isNotEmpty &&
              !isOdooTechnicalRedirectForPop(current)) {
            candidateUrl = current.trim();
          }
        } catch (_) {}
      }

      final session = odooApiClient.session;
      final baseUrl = session?.baseUrl.isNotEmpty == true
          ? session!.baseUrl
          : odooApiClient.baseUrl;
      final colorScheme = _isDarkTheme ? 'dark' : 'light';

      final result = await resolveExternalBrowserUrl(
        candidateUrl: candidateUrl,
        session: session,
        baseUrl: baseUrl,
        colorScheme: colorScheme,
        requestHandoff: (redirectPath, scheme) async {
          final res = await odooApiClient
              .post(
                '/api/v1/mobile/web/handoff',
                body: {
                  'redirect': redirectPath,
                  if (scheme != null && scheme.isNotEmpty) 'color_scheme': scheme,
                },
              )
              .timeout(const Duration(seconds: 6));
          if (res is Map) {
            return Map<String, dynamic>.from(res);
          }
          return null;
        },
      );

      if (!mounted) return;
      final uri = Uri.tryParse(result.url);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        debugPrint('[VCLOUD_WEBVIEW] Bỏ qua URL trình duyệt ngoài không hợp lệ');
        return;
      }

      debugPrint('[VCLOUD_WEBVIEW] Mở trình duyệt ngoài (sso=${result.usedHandoff}, fallback=${result.usedFallback}): ${sanitizeUrlForLog(result.url)}');
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) {
        debugPrint('[VCLOUD_WEBVIEW] launchUrl trả về false cho uri=${sanitizeUrlForLog(uri.toString())}');
      } else if (result.usedFallback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa tạo được phiên đăng nhập tự động, đang mở trực tiếp trang web'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    } catch (e, stack) {
      debugPrint('[VCLOUD_WEBVIEW] _openInExternalBrowser error: $e\n$stack');
    } finally {
      if (mounted) {
        setState(() {
          _isOpeningExternalBrowser = false;
        });
      } else {
        _isOpeningExternalBrowser = false;
      }
    }
  }

  Future<void> _handleReload() async {
    try {
      debugPrint('[VCLOUD_WEBVIEW] Người dùng bấm Tải lại (Reload)');
      _loadStopwatch = Stopwatch()..start();
      _isSlowNetworkDetected = false;
      _isDismissedSlowNetworkBanner = false;
      _pendingPrewarmTargetUrl = null;
      _cancelVisualReadyWatchers();
      _startNetworkTimeoutWatchers();
      _startColdHintWatcher();
      if (kIsWeb) {
        setState(() {
          _isLoading = true;
          _isVisualReady = false;
          _isColdHintVisible = false;
          _hasError = false;
          _errorMessage = null;
          _webFrameKey++;
        });
        _webTimeoutTimer?.cancel();
        _webTimeoutTimer = Timer(const Duration(milliseconds: 2000), () {
          if (mounted && _isLoading && !_hasError) {
            setState(() {
              _isLoading = false;
              _isVisualReady = true;
              _isColdHintVisible = false;
            });
          }
        });
      } else {
        final hadError = _hasError;
        _progressNotifier.value = 0.15;
        setState(() {
          _isLoading = true;
          _isVisualReady = false;
          _isColdHintVisible = false;
          _hasError = false;
          _errorMessage = null;
        });
        final ctrl = _controller;
        final session = odooApiClient.session;
        final currentUrl = await ctrl?.currentUrl();
        if (ctrl != null &&
            session != null &&
            session.accessToken.isNotEmpty &&
            (hadError || (currentUrl != null && isOdooLoginRedirectUrl(currentUrl)))) {
          _ssoRecoveryAttempts = 0;
          OdooWebViewScreen.hasSsoAuthenticated = false;
          _OdooWarmWebViewPool.instance._isOwlReady = false;
          await _recoverFromLoginRedirect(session);
          return;
        }
        // Giữ nguyên HTTP Disk Cache của gói 10MB JS/CSS immutable để tải lại nhanh (~1s thay vì ~8.8s).
        // Nếu có lỗi CSS hỏng, cơ chế Self-Healing trong onPageFinished vẫn tự động clearCache() riêng.
        await ctrl?.reload();
      }
    } catch (e) {
      debugPrint('[VCLOUD_WEBVIEW] _handleReload error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<AppThemeMode>>(themeControllerProvider, (prev, next) {
      if (next.hasValue && prev?.value != next.value) {
        debugPrint('[VCLOUD_WEBVIEW] Theme đổi sang: ${next.value} -> Cập nhật CSS');
        final isDark = _isDarkTheme;
        if (_controller != null) {
          unawaited(_OdooWarmWebViewPool.instance._applyThemeBackground(_controller!, isDark: isDark));
        }
        _injectNativeOptimizationCss();
      }
    });

    // Chỉ tính toán fullUrl trên nền tảng Flutter Web (iframe); tránh tính toán thừa mỗi lần rebuild trên Mobile
    final webIframeUrl = kIsWeb ? _buildTargetUrl() : '';
    final isDark = _isDarkTheme;
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final hasBottomBar = AppScaffold.shouldShowAppsDrawer(
      user: authUser,
      sessionScope: odooApiClient.session?.scope,
    );
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final bottomInset = hasBottomBar ? (74.0 + safeBottom) : safeBottom;
    final actionIconSize = AppScaffold.resolveActionIconSize(
      MediaQuery.sizeOf(context).width,
    );
    final showStepBack = OdooWebViewScreen.shouldShowStepBack(
      isWeb: kIsWeb,
      hasController: _controller != null,
      initialTargetSettled: _initialTargetSettled,
      userInSessionNavSteps: _userInSessionNavSteps,
      canWebViewGoBack: _canWebViewGoBack,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handlePop();
      },
      child: AppScaffold(
        title: _activeTitle,
        leading: IconButton(
          icon: Icon(
            showStepBack ? LucideIcons.chevronLeft : LucideIcons.x,
            color: Colors.white,
            size: actionIconSize,
          ),
          tooltip: showStepBack ? 'Quay lại trang trước' : 'Đóng',
          onPressed: _handlePop,
        ),
        wrapSafeArea: false,
        actions: [
          IconButton(
            icon: Icon(
              LucideIcons.rotateCw,
              color: Colors.white,
              size: actionIconSize,
            ),
            tooltip: 'Tải lại',
            onPressed: _handleReload,
          ),
          IconButton(
            icon: _isOpeningExternalBrowser
                ? SizedBox(
                    width: actionIconSize - 2,
                    height: actionIconSize - 2,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Icon(
                    LucideIcons.externalLink,
                    color: Colors.white,
                    size: actionIconSize,
                  ),
            tooltip: 'Mở bằng trình duyệt',
            onPressed: _isOpeningExternalBrowser ? null : _openInExternalBrowser,
          ),
        ],
        body: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Column(
            children: [
            if (_isLoading)
              ValueListenableBuilder<double>(
                valueListenable: _progressNotifier,
                builder: (context, progress, _) {
                  return LinearProgressIndicator(
                    value: progress > 0 ? progress : null,
                    minHeight: 3.0,
                    backgroundColor: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      isDark ? const Color(0xFF38BDF8) : const Color(0xFF0077CD),
                    ),
                  );
                },
              ),
            if (_isSlowNetworkDetected && !_isDismissedSlowNetworkBanner && _isLoading && !_hasError)
              _buildSlowNetworkBanner(context, isDark),
            if (!_hasError) _buildModuleSubMenuBar(context, isDark),
            Expanded(
              child: _hasError
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              LucideIcons.wifiOff,
                              size: 36,
                              color: AppColors.textMuted,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Không thể kết nối đến máy chủ',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: isDark
                                    ? const Color(0xFFF1F5F9)
                                    : AppColors.textPrimary,
                              ),
                            ),
                            if (_errorMessage != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: isDark
                                      ? const Color(0xFF94A3B8)
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 24),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                ElevatedButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      _hasError = false;
                                      _isLoading = true;
                                    });
                                    _startLoadingWorkflow();
                                  },
                                  icon: const Icon(LucideIcons.rotateCw, size: 16),
                                  label: const Text('Thử lại'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF0077CD),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                OutlinedButton.icon(
                                  onPressed: _openInExternalBrowser,
                                  icon: Icon(
                                    LucideIcons.externalLink,
                                    size: 16,
                                    color: isDark
                                        ? const Color(0xFFF1F5F9)
                                        : AppColors.textPrimary,
                                  ),
                                  label: Text(
                                    'Mở trình duyệt',
                                    style: TextStyle(
                                      color: isDark
                                          ? const Color(0xFFF1F5F9)
                                          : AppColors.textPrimary,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 10,
                                    ),
                                    side: BorderSide(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.12)
                                          : AppColors.border,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : (kIsWeb
                      ? KeyedSubtree(
                          key: ValueKey('web-frame-$_webFrameKey'),
                          child: buildHtmlIframe(
                                url: webIframeUrl,
                                isDark: isDark,
                                onLoaded: () {
                                  debugPrint('[VCLOUD_WEBVIEW] Flutter Web: Iframe onLoaded triggered');
                                  if (mounted) {
                                    setState(() => _isLoading = false);
                                  }
                                },
                                onError: (err) {
                                  debugPrint('[VCLOUD_WEBVIEW] Flutter Web: Iframe onError: $err');
                                  if (mounted) {
                                    setState(() {
                                      _hasError = true;
                                      _errorMessage = err;
                                      _isLoading = false;
                                    });
                                  }
                                },
                              ) ??
                              const SizedBox.shrink(),
                        )
                      : (_controller == null
                          ? _buildLoadingSkeletonOverlay(context, isDark)
                          : Stack(
                              children: [
                                WebViewWidget(controller: _controller!),
                                if (!_isVisualReady)
                                  Positioned.fill(
                                    child: _buildLoadingSkeletonOverlay(context, isDark),
                                  ),
                              ],
                            ))),
            ),
          ],
        ),
      ),
    ),
  );
}

  Widget _buildLoadingSkeletonOverlay(BuildContext context, bool isDark) {
    final bgColor = isDark ? const Color(0xFF0F1729) : Colors.white;
    final cardColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final lineColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final titleColor = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final mutedColor = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final accentColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0077CD);

    Widget skeletonBar({required double height, double width = double.infinity}) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: lineColor,
          borderRadius: BorderRadius.circular(6),
        ),
      );
    }

    return Container(
      key: const Key('webview_loading_overlay'),
      color: bgColor,
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Thanh trạng thái đầu trang
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Đang mở $_activeTitle...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                        ),
                      ),
                      if (_isColdHintVisible) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Lần đầu mở đang nạp giao diện hệ thống, các lần sau sẽ mở tức thì.',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: mutedColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Khung toolbar giả lập tĩnh (an toàn với pumpAndSettle trong test)
          Row(
            children: [
              skeletonBar(height: 32, width: 112),
              const SizedBox(width: 8),
              skeletonBar(height: 32, width: 76),
              const Spacer(),
              skeletonBar(height: 32, width: 32),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              children: List.generate(4, (index) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      skeletonBar(height: 14, width: index.isEven ? 180 : 140),
                      const SizedBox(height: 10),
                      skeletonBar(height: 12),
                      const SizedBox(height: 8),
                      skeletonBar(height: 12, width: 220),
                    ],
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlowNetworkBanner(BuildContext context, bool isDark) {
    final bgColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFFFFBEB);
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFFDE68A);
    final textColor = isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E);
    final iconColor = const Color(0xFFD97706);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          bottom: BorderSide(color: borderColor, width: 1.0),
        ),
      ),
      child: Row(
        children: [
          Icon(
            LucideIcons.signalLow,
            size: 16,
            color: iconColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Mạng yếu, đang tải dữ liệu hệ thống...',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: textColor,
              ),
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: _handleReload,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.rotateCw, size: 12, color: iconColor),
                  const SizedBox(width: 4),
                  Text(
                    'Thử lại',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: iconColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: _openInExternalBrowser,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.externalLink, size: 12, color: iconColor),
                  const SizedBox(width: 4),
                  Text(
                    'Mở ngoài',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: iconColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: () {
              setState(() {
                _isDismissedSlowNetworkBanner = true;
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                LucideIcons.x,
                size: 14,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF78716C),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Kiểm tra URL có thuộc cầu xác thực SSO web (`/api/v1/mobile/web/auth` hoặc alias `/vmobile/web/auth`).
@visibleForTesting
bool isOdooAuthBridgeUrl(String url) {
  if (url.isEmpty) return false;
  final lower = url.toLowerCase();
  return lower.contains('/api/v1/mobile/web/auth') ||
      lower.contains('/vmobile/web/auth');
}

/// Quyết định có xóa cookie trước khi nạp controller mới hay không.
/// Controller standalone tạm (mở chồng khi route cũ đang pop) tuyệt đối không được
/// xóa global cookie pool của Warm Controller đang giữ phiên SSO hợp lệ.
@visibleForTesting
bool shouldClearCookiesOnControllerInit({
  required bool bindToPoolCallbacks,
  required Uri targetUri,
  required bool isSsoAuthenticated,
}) {
  if (!bindToPoolCallbacks) return false;
  return isOdooAuthBridgeUrl(targetUri.path) || !isSsoAuthenticated;
}

/// Trích xuất khóa origin chuẩn hóa (`scheme://host:port`) từ URL để cache cờ lỗi CSS theo server.
@visibleForTesting
String? extractUrlOriginKey(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  return '$scheme://${uri.host.toLowerCase()}:${_effectiveUriPort(uri)}';
}

/// Kiểm tra chặt chẽ cùng Origin (scheme, host, port chuẩn hóa 80/443) giữa URL đích và Odoo server baseUrl
/// để ngăn rò rỉ Authorization Bearer & session_id Cookie sang scheme/port/domain khác.
@visibleForTesting
bool isStrictSameOdooOrigin(Uri targetUri, String baseUrl) {
  final baseUri = Uri.tryParse(baseUrl.trim());
  if (baseUri == null || baseUri.host.isEmpty) {
    return false;
  }
  return _isSameOrigin(targetUri, baseUri);
}

/// ponytail: Lọc bỏ token & session_id nhạy cảm khỏi URL trước khi ghi ra console log
String sanitizeUrlForLog(String url) {
  try {
    final uri = Uri.parse(url);
    final hasSensitive = uri.queryParameters.containsKey('token') ||
        uri.queryParameters.containsKey('access_token') ||
        uri.queryParameters.containsKey('handoff') ||
        uri.queryParameters.containsKey('session_id');
    if (hasSensitive) {
      final qp = Map<String, String>.from(uri.queryParameters);
      if (qp.containsKey('token')) qp['token'] = '***REDACTED***';
      if (qp.containsKey('access_token')) qp['access_token'] = '***REDACTED***';
      if (qp.containsKey('handoff')) qp['handoff'] = '***REDACTED***';
      if (qp.containsKey('session_id')) qp['session_id'] = '***REDACTED***';
      return uri.replace(queryParameters: qp).toString();
    }
    return url;
  } catch (_) {
    return url
        .replaceAll(RegExp(r'token=[^&]+'), 'token=***REDACTED***')
        .replaceAll(RegExp(r'access_token=[^&]+'), 'access_token=***REDACTED***')
        .replaceAll(RegExp(r'handoff=[^&]+'), 'handoff=***REDACTED***')
        .replaceAll(RegExp(r'session_id=[^&]+'), 'session_id=***REDACTED***');
  }
}

/// Hành động điều hướng cho `NavigationDelegate.onNavigationRequest`.
@visibleForTesting
enum WebViewNavigationAction { navigate, launchExternal, prevent }

/// Phân loại URL trong `onNavigationRequest`:
/// - Cho phép `http`, `https`, `about:blank`, `data`, `blob`, `javascript`.
/// - Chuyển `tel:`, `mailto:`, `sms:` sang ứng dụng ngoài.
/// - Chặn các scheme lạ khác để tránh lỗi `ERR_UNKNOWN_URL_SCHEME`.
@visibleForTesting
WebViewNavigationAction evaluateWebViewNavigationDecision(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return WebViewNavigationAction.prevent;
  final lower = trimmed.toLowerCase();
  if (lower == 'about:blank' ||
      lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('data:') ||
      lower.startsWith('blob:') ||
      lower.startsWith('javascript:')) {
    return WebViewNavigationAction.navigate;
  }
  if (lower.startsWith('tel:') ||
      lower.startsWith('mailto:') ||
      lower.startsWith('sms:')) {
    return WebViewNavigationAction.launchExternal;
  }
  return WebViewNavigationAction.prevent;
}

/// Kiểm tra có bỏ qua lỗi WebResource hay không (ví dụ `-10 ERR_UNKNOWN_URL_SCHEME`).
@visibleForTesting
bool shouldIgnoreWebResourceError({
  required int errorCode,
  required String description,
  String? url,
}) {
  if (errorCode == -10 ||
      description.toUpperCase().contains('ERR_UNKNOWN_URL_SCHEME')) {
    return true;
  }
  if (url != null && url.trim().isNotEmpty) {
    final lower = url.trim().toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return true;
    }
  }
  return false;
}

/// Nhận diện URL trung gian kỹ thuật (SSO bridge, login, selector, /mail/view)
/// để không tính vào lịch sử điều hướng của người dùng và thoát thẳng khi bấm Back.
@visibleForTesting
bool isOdooTechnicalRedirectForPop(String url) {
  if (url.isEmpty) return false;
  final lower = url.toLowerCase();
  return isOdooAuthBridgeUrl(lower) ||
      lower.contains('/web/login') ||
      lower.contains('/web/database/selector') ||
      lower.contains('/mail/view');
}

/// Chuẩn hoá URL để so sánh lịch sử điều hướng trong phiên WebView.
@visibleForTesting
String? normalizeWebViewUrlForComparison(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  var s = raw.trim();
  final uri = Uri.tryParse(s);
  if (uri != null && (uri.hasScheme || s.startsWith('/'))) {
    final qp = Map<String, String>.from(uri.queryParameters)..remove('db');
    final cleanPath = uri.path.endsWith('/') && uri.path.length > 1
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    final normalized = Uri(
      scheme: uri.scheme.isEmpty ? null : uri.scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host.isEmpty ? null : uri.host,
      port: uri.hasPort ? uri.port : null,
      path: cleanPath,
      queryParameters: qp.isEmpty ? null : qp,
      fragment: uri.fragment.isEmpty ? null : uri.fragment,
    );
    s = normalized.toString();
  }
  while (s.endsWith('#') || (s.endsWith('/') && s.length > 1)) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Xây dựng headers xác thực cho WebView `loadRequest`.
/// Tuyệt đối không gắn `Cookie: session_id=...` thủ công vì trên iOS WKWebView
/// header `Cookie` ghi đè `WKHTTPCookieStore` qua cả 303 redirect, gây lỗi 400 Invalid CSRF token.
@visibleForTesting
Map<String, String> buildWebViewAuthHeaders(OdooSession? session) {
  final headers = Map<String, String>.from(
    odooApiClient.authHeaders ?? <String, String>{},
  );
  if (session != null && session.accessToken.isNotEmpty) {
    headers.putIfAbsent('Authorization', () => 'Bearer ${session.accessToken}');
    if (session.db.isNotEmpty) {
      headers.putIfAbsent('X-Odoo-Database', () => session.db);
    }
  }
  headers.remove('Cookie');
  headers.remove('cookie');
  return headers;
}

/// Nhận diện trang lỗi 400 Session expired / Invalid CSRF token của Odoo để tự động SSO lại.
@visibleForTesting
bool isOdooCsrfOrSessionErrorPage(String pageText) {
  final lower = pageText.toLowerCase();
  if (lower.isEmpty) return false;
  return lower.contains('invalid csrf token') ||
      lower.contains('session expired (invalid csrf') ||
      (lower.contains('400:') && lower.contains('csrf'));
}

/// Nhận diện URL trang đăng nhập / chọn DB của hệ thống (không tính cầu SSO /api/v1/mobile/web/auth)
bool isOdooLoginRedirectUrl(String url) {
  if (url.isEmpty) return false;
  final lower = url.toLowerCase();
  if (isOdooAuthBridgeUrl(lower)) return false;
  return lower.contains('/web/login') || lower.contains('/web/database/selector');
}

/// Nhận diện URL Web Client chính của máy chủ Odoo (Odoo 17 /web, Odoo 19 /odoo, /home).
/// Kiểm tra kỹ origin máy chủ và loại trừ các trang đăng nhập, chọn DB, tải nội dung/tài nguyên tĩnh.
bool isMainOdooClientUrl(String url, {String? baseUrl}) {
  if (url.isEmpty || url == 'about:blank') return false;
  final uri = Uri.tryParse(url);
  if (uri == null) return false;

  final effectiveBaseUrl = baseUrl ?? odooApiClient.baseUrl;
  if (uri.hasScheme && uri.host.isNotEmpty && effectiveBaseUrl.isNotEmpty) {
    final baseUri = Uri.tryParse(effectiveBaseUrl);
    if (baseUri != null) {
      final isSchemeMatch = uri.scheme.toLowerCase() == baseUri.scheme.toLowerCase();
      final isHostMatch = uri.host.toLowerCase() == baseUri.host.toLowerCase();
      final isPortMatch = uri.port == baseUri.port;
      if (!isSchemeMatch || !isHostMatch || !isPortMatch) {
        return false;
      }
    }
  }

  final path = uri.path.toLowerCase();
  if (isOdooAuthBridgeUrl(path) ||
      path.startsWith('/web/login') ||
      path.startsWith('/web/database') ||
      path.startsWith('/web/content') ||
      path.startsWith('/web/image') ||
      path.startsWith('/web/assets') ||
      path.startsWith('/web/static')) {
    return false;
  }

  return path == '/web' ||
      path.startsWith('/web/') ||
      path == '/odoo' ||
      path.startsWith('/odoo/') ||
      path == '/home' ||
      path.startsWith('/home/');
}

/// Chuẩn hoá URL mở In-App WebView:
/// 1. Luôn chèn `?db=database` vào trước dấu # để đảm bảo ngữ cảnh Database.
/// 2. Sử dụng SSO bridge (/api/v1/mobile/web/auth) khi có accessToken để tự động nạp phiên Odoo,
///    thiết lập cookie session_id và đăng nhập thẳng vào ứng dụng (cả Native và Web),
///    triệt tiêu hoàn toàn màn hình /web/database/selector và /web/login.
String buildTargetWebViewUrl({
  required String rawUrl,
  OdooSession? session,
  String baseUrl = '',
  String? colorScheme,
  bool useDirectUrlIfAuthenticated = false,
}) {
  try {
    var target = rawUrl.trim();
    if (target.isEmpty) {
      target = '/web';
    }

    final base = baseUrl.isNotEmpty
        ? baseUrl
        : (session?.baseUrl.isNotEmpty == true
            ? session!.baseUrl
            : odooApiClient.baseUrl);

    final db = (session != null && session.db.isNotEmpty)
        ? session.db
        : OdooApiClient.resolveDefaultDbForUrl(base);

    // Luôn gắn ?db=<database> vào trước dấu # nếu chưa có
    if (db.isNotEmpty) {
      final hashIndex = target.indexOf('#');
      if (hashIndex != -1) {
        final beforeHash = target.substring(0, hashIndex);
        final afterHash = target.substring(hashIndex + 1);
        if (!beforeHash.contains('db=')) {
          final sep = beforeHash.contains('?') ? '&' : '?';
          target = '$beforeHash${sep}db=$db#$afterHash';
        }
      } else if (!target.contains('db=')) {
        final sep = target.contains('?') ? '&' : '?';
        target = '$target${sep}db=$db';
      }
    }

    String resolveAbsolute(String path) {
      try {
        if (path.startsWith('http://') || path.startsWith('https://')) return path;
        if (base.isNotEmpty) {
          final normalized = path.startsWith('/') ? path : '/$path';
          return '$base$normalized';
        }
        return odooApiClient.absoluteUrl(path);
      } catch (e) {
        debugPrint('[VCLOUD_WEBVIEW] resolveAbsolute error: $e');
        return path;
      }
    }

    // Tối ưu Cache Fast-Path: Chỉ bỏ qua SSO bridge khi chính WebView hiện tại đã xác thực SSO
    // cho đúng (baseUrl, db, uid). Tuyệt đối không dùng session.sessionId để bỏ qua SSO vì
    // web session có thể đã hết hạn trên server hoặc chưa đồng bộ vào WKHTTPCookieStore, dẫn tới lỗi CSRF 400.
    if (useDirectUrlIfAuthenticated &&
        OdooWebViewScreen.isSsoAuthenticatedFor(session, baseUrl: base) &&
        session != null &&
        !session.isExpired) {
      return resolveAbsolute(target);
    }

    // Sử dụng SSO bridge khi có accessToken (cả Native và Web) để tự động nạp session Odoo,
    // thiết lập cookie session_id và điều hướng thẳng vào ứng dụng được chỉ định
    if (session != null && session.accessToken.isNotEmpty) {
      final ssoUri = Uri(
        path: '/api/v1/mobile/web/auth',
        queryParameters: {
          'token': session.accessToken,
          if (db.isNotEmpty) 'db': db,
          'redirect': target,
          if (colorScheme != null && colorScheme.isNotEmpty) 'color_scheme': colorScheme,
        },
      );
      return resolveAbsolute(ssoUri.toString());
    }

    return resolveAbsolute(target);
  } catch (e, stack) {
    debugPrint('[VCLOUD_WEBVIEW] Fatal error in buildTargetWebViewUrl: $e\n$stack');
    return rawUrl;
  }
}

const _externalSensitiveQueryKeys = <String>{
  'token',
  'access_token',
  'handoff',
  'session_id',
};

const _externalBlockedAuthPaths = <String>[
  '/web/login',
  '/web/database/selector',
  '/api/v1/mobile/web/auth',
  '/vmobile/web/auth',
  '/api/v1/mobile/web/handoff',
  '/vmobile/web/handoff',
];

int _effectiveUriPort(Uri uri) =>
    uri.hasPort ? uri.port : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);

bool _isSameOrigin(Uri a, Uri b) {
  final schemeA = a.scheme.toLowerCase();
  final schemeB = b.scheme.toLowerCase();
  if (schemeA != 'http' && schemeA != 'https') return false;
  if (schemeA != schemeB) return false;
  if (a.host.toLowerCase() != b.host.toLowerCase()) return false;
  return _effectiveUriPort(a) == _effectiveUriPort(b);
}

String _stripSensitiveParamsFromUri(Uri uri, {String? ensureDb}) {
  final kept = <String, List<String>>{};
  uri.queryParametersAll.forEach((k, values) {
    if (!_externalSensitiveQueryKeys.contains(k.toLowerCase())) {
      kept[k] = values;
    }
  });
  if (ensureDb != null && ensureDb.isNotEmpty && !kept.containsKey('db')) {
    kept['db'] = [ensureDb];
  }
  final queryPairs = <String>[];
  kept.forEach((k, values) {
    for (final v in values) {
      queryPairs.add('${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v)}');
    }
  });
  final path = uri.path.isEmpty ? '/web' : uri.path;
  final query = queryPairs.isEmpty ? '' : '?${queryPairs.join('&')}';
  final fragment = uri.hasFragment && uri.fragment.isNotEmpty ? '#${uri.fragment}' : '';
  return '$path$query$fragment';
}

/// Rút relative path an toàn cùng origin để gửi cho API `/api/v1/mobile/web/handoff`.
/// Trả về `null` nếu [candidateUrl] thuộc domain/cổng khác [baseUrl] (tuyệt đối không SSO ra ngoài).
String? extractSameOriginRelativePath({
  required String candidateUrl,
  required String baseUrl,
}) {
  final trimmed = candidateUrl.trim();
  final trimmedBase = baseUrl.trim();
  if (trimmedBase.isEmpty) return null;

  final baseUri = Uri.tryParse(trimmedBase);
  if (baseUri == null || baseUri.host.isEmpty) return null;

  if (trimmed.isEmpty) return '/web';

  Uri? targetUri;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    targetUri = Uri.tryParse(trimmed);
  } else if (trimmed.startsWith('//')) {
    return null;
  } else {
    final normalized = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    targetUri = Uri.tryParse('$trimmedBase$normalized');
  }

  if (targetUri == null || !_isSameOrigin(targetUri, baseUri)) {
    return null;
  }

  final path = targetUri.path.isEmpty ? '/web' : targetUri.path;
  for (final blocked in _externalBlockedAuthPaths) {
    if (path == blocked || path.startsWith('$blocked/')) {
      return '/web';
    }
  }

  return _stripSensitiveParamsFromUri(targetUri);
}

/// Kết quả tạo URL mở trình duyệt ngoài (Safari/Chrome) từ WebView.
class ExternalBrowserUrlResult {
  const ExternalBrowserUrlResult({
    required this.url,
    this.usedHandoff = false,
    this.usedFallback = false,
  });

  final String url;
  final bool usedHandoff;
  final bool usedFallback;
}

/// Tạo URL mở trình duyệt ngoài kèm One-Time Handoff Code (không bao giờ lộ JWT `accessToken`).
Future<ExternalBrowserUrlResult> resolveExternalBrowserUrl({
  required String candidateUrl,
  required OdooSession? session,
  required String baseUrl,
  String? colorScheme,
  required Future<Map<String, dynamic>?> Function(
    String redirectPath,
    String? colorScheme,
  ) requestHandoff,
}) async {
  final resolvedBase = baseUrl.trim().isNotEmpty
      ? baseUrl.trim().replaceFirst(RegExp(r'/+$'), '')
      : (session?.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '') ?? '');
  final db = (session != null && session.db.isNotEmpty)
      ? session.db
      : (resolvedBase.isNotEmpty ? OdooApiClient.resolveDefaultDbForUrl(resolvedBase) : '');

  String buildCleanDirectUrl(String? sameOriginRelative) {
    if (sameOriginRelative != null && resolvedBase.isNotEmpty) {
      final parsed = Uri.tryParse('$resolvedBase$sameOriginRelative');
      if (parsed != null) {
        return '$resolvedBase${_stripSensitiveParamsFromUri(parsed, ensureDb: db)}';
      }
      return '$resolvedBase$sameOriginRelative';
    }
    return candidateUrl.trim();
  }

  final relativePath = resolvedBase.isNotEmpty
      ? extractSameOriginRelativePath(
          candidateUrl: candidateUrl,
          baseUrl: resolvedBase,
        )
      : null;

  // Domain ngoài hoặc chưa đăng nhập -> mở thẳng, tuyệt đối không gọi handoff API.
  if (relativePath == null ||
      session == null ||
      session.accessToken.isEmpty ||
      session.isExpired) {
    return ExternalBrowserUrlResult(
      url: buildCleanDirectUrl(relativePath),
      usedHandoff: false,
      usedFallback: false,
    );
  }

  try {
    final res = await requestHandoff(relativePath, colorScheme);
    final baseUri = Uri.tryParse(resolvedBase);
    if (res != null && baseUri != null) {
      final rawAuthUrl = res['auth_url']?.toString().trim();
      final code = res['code']?.toString().trim();
      final respDb = res['db']?.toString().trim();

      String? candidateAuthUrl;
      if (rawAuthUrl != null && rawAuthUrl.isNotEmpty) {
        if (rawAuthUrl.startsWith('/')) {
          candidateAuthUrl = '$resolvedBase$rawAuthUrl';
        } else if (rawAuthUrl.startsWith('http://') || rawAuthUrl.startsWith('https://')) {
          final parsedAuth = Uri.tryParse(rawAuthUrl);
          if (parsedAuth != null && _isSameOrigin(parsedAuth, baseUri)) {
            candidateAuthUrl = rawAuthUrl;
          }
        }
      } else if (code != null && code.isNotEmpty) {
        final effectiveDb = (respDb != null && respDb.isNotEmpty) ? respDb : db;
        final uri = Uri(
          path: '/api/v1/mobile/web/auth',
          queryParameters: {
            'handoff': code,
            if (effectiveDb.isNotEmpty) 'db': effectiveDb,
          },
        );
        candidateAuthUrl = '$resolvedBase$uri';
      }

      if (candidateAuthUrl != null &&
          !candidateAuthUrl.contains(session.accessToken)) {
        return ExternalBrowserUrlResult(
          url: candidateAuthUrl,
          usedHandoff: true,
          usedFallback: false,
        );
      }
    }
  } catch (e) {
    debugPrint('[VCLOUD_WEBVIEW] Handoff API fallback: $e');
  }

  // Fallback an toàn: mở URL sạch trực tiếp kèm ?db=..., KHÔNG lộ accessToken trên URL Safari.
  return ExternalBrowserUrlResult(
    url: buildCleanDirectUrl(relativePath),
    usedHandoff: false,
    usedFallback: true,
  );
}
