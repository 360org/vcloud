import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../core/api/auth_user.dart';
import '../../core/api/odoo_api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../features/auth/application/auth_controller.dart';
import '../../features/chat_v2/application/chat_v2_channels_controller.dart';
import '../../features/menu/application/menu_controller.dart';
import '../../features/menu/presentation/app_drawer_bottom_sheet.dart';
import '../../features/menu/presentation/odoo_webview_screen.dart';

/// Standard scaffold for top-level tabs (Home/Chat/...). Draws the
/// app bar and the bottom-nav shell. The shell auto-detects which tab is
/// active from GoRouterState, so screens only have to set [title] and
/// [body]; the bottom bar is hidden on non-tab routes (login, signup, ...).
///
/// Set [showAppBar] to false for screens that paint their own header
/// (e.g. Home's light greeting header).
class AppScaffold extends ConsumerWidget {
  const AppScaffold({
    super.key,
    required this.title,
    required this.body,
    this.leading,
    this.showBackButton,
    this.onBack,
    this.actions,
    this.floatingActionButton,
    this.bottomNavigationBarOverride,
    this.resizeToAvoidBottomInset,
    this.showAppBar = true,
    this.wrapSafeArea = true,
  });

  final String title;
  final Widget body;
  final Widget? leading;
  final bool? showBackButton;
  final VoidCallback? onBack;
  final List<Widget>? actions;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBarOverride;
  final bool? resizeToAvoidBottomInset;
  final bool showAppBar;
  final bool wrapSafeArea;

  static const _employeeTabs = <_TabSpec>[
    _TabSpec(label: 'Home', path: '/home', icon: LucideIcons.home),
    _TabSpec(label: 'Chat', path: '/chat', icon: LucideIcons.messageCircle),
    _TabSpec(label: 'Timesheet', path: '/timesheet', icon: LucideIcons.clock),
    _TabSpec(label: 'Ticket', path: '/tickets', icon: LucideIcons.ticket),
  ];

  /// Kích thước icon đồng bộ cho nút leading và actions trên AppBar theo bề rộng màn hình.
  static double resolveActionIconSize(double screenWidth) {
    if (screenWidth < 360) return 16.0;
    if (screenWidth < 600) return 18.0;
    return 20.0;
  }

  /// Nút "Ứng dụng" chỉ được phép hiển thị khi đã đăng nhập và KHÔNG phải là Portal user.
  static bool shouldShowAppsDrawer({AuthUser? user, String? sessionScope}) {
    if (user == null) return false;
    final isPortal = user.isPortal || sessionScope == 'portal';
    return !isPortal;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final sessionScope = odooApiClient.session?.scope;
    final isPortal = (authUser != null && authUser.isPortal) || sessionScope == 'portal';
    final hasHelpdesk = authUser?.hasHelpdesk ?? true;
    final showAppsDrawer = shouldShowAppsDrawer(
      user: authUser,
      sessionScope: sessionScope,
    );

    final List<_TabSpec> tabs;
    if (isPortal) {
      tabs = <_TabSpec>[
        const _TabSpec(label: 'Home', path: '/home', icon: LucideIcons.home),
        const _TabSpec(label: 'Chat', path: '/chat', icon: LucideIcons.messageCircle),
        if (hasHelpdesk)
          const _TabSpec(label: 'Ticket', path: '/tickets', icon: LucideIcons.ticket),
      ];
    } else {
      tabs = _employeeTabs;
    }

    final loc = GoRouterState.of(context).matchedLocation;
    final isWebview = loc == '/webview' || loc.startsWith('/webview/');
    final activeIndex = () {
      for (var i = 0; i < tabs.length; i++) {
        final p = tabs[i].path;
        if (loc == p || loc.startsWith('$p/')) return i;
      }
      if (isWebview && showAppsDrawer) {
        return tabs.length; // Ứng dụng tab index
      }
      return null;
    }();

    final Widget? bottom =
        bottomNavigationBarOverride ??
        (activeIndex == null
            ? null
            : _FloatingTabBar(
                tabs: tabs,
                activeIndex: activeIndex,
                showAppsDrawer: showAppsDrawer,
                currentPath: loc,
              ));

    // ponytail: compact responsive toolbar dimensions for mobile viewport
    final screenWidth = MediaQuery.of(context).size.width;
    final double toolbarHeight;
    final double titleFontSize;
    final actionIconSize = resolveActionIconSize(screenWidth);
    if (screenWidth < 360) {
      toolbarHeight = 40.0;
      titleFontSize = 14.0;
    } else if (screenWidth < 600) {
      toolbarHeight = 44.0;
      titleFontSize = 15.0;
    } else {
      toolbarHeight = 52.0;
      titleFontSize = 17.0;
    }

    final effectiveShowBack = showBackButton ?? (activeIndex == null);
    final Widget? effectiveLeading = leading ??
        (effectiveShowBack
            ? IconButton(
                icon: Icon(LucideIcons.arrowLeft, color: Colors.white, size: actionIconSize),
                tooltip: 'Quay lại',
                onPressed: onBack ??
                    () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/home');
                      }
                    },
              )
            : null);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isProfileRoute = loc == '/profile' || loc.startsWith('/profile/');
    if (showAppsDrawer && !isWebview && (activeIndex != null || isProfileRoute)) {
      final delay = (loc == '/home' || loc.startsWith('/home/'))
          ? const Duration(milliseconds: 500)
          : const Duration(milliseconds: 1800);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final container = ProviderScope.containerOf(context, listen: false);
        OdooWebViewScreen.scheduleIdlePrewarm(
          isDark: isDark,
          delay: delay,
          resolveTargetUrl: () async {
            var menuState = container.read(menuControllerProvider);
            if (menuState.apps.isEmpty && menuState.error == null) {
              try {
                await container
                    .read(menuControllerProvider.notifier)
                    .loadMenu()
                    .timeout(const Duration(milliseconds: 1500));
                menuState = container.read(menuControllerProvider);
              } catch (_) {}
            }
            return resolveLightweightPrewarmUrl(
              apps: menuState.apps,
              bookmarkedIds: menuState.bookmarkedIds,
            );
          },
        );
      });
    }
    final overlayStyle = showAppBar
        ? SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent)
        : (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(statusBarColor: Colors.transparent);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
      appBar: showAppBar
          ? AppBar(
              toolbarHeight: toolbarHeight,
              centerTitle: true,
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: effectiveLeading,
              title: Text(
                title,
                style: TextStyle(
                  fontSize: titleFontSize,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              actions: actions,
              flexibleSpace: Container(
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurface : AppColors.primary,
                  border: isDark
                      ? const Border(
                          bottom: BorderSide(
                            color: AppColors.darkBorder,
                            width: 1,
                          ),
                        )
                      : null,
                ),
              ),
            )
          : null,
      body: wrapSafeArea ? SafeArea(child: body) : body,
      extendBody: false,
      bottomNavigationBar: bottom,
      floatingActionButton: floatingActionButton,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      ),
    );
  }
}

class _FloatingTabBar extends ConsumerWidget {
  const _FloatingTabBar({
    required this.tabs,
    required this.activeIndex,
    required this.showAppsDrawer,
    this.currentPath,
  });

  final List<_TabSpec> tabs;
  final int activeIndex;
  final bool showAppsDrawer;
  final String? currentPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chatUnread = ref.watch(chatV2TotalUnreadProvider);
    final isAppsSelected = activeIndex == tabs.length;
    final barBg = isDark ? const Color(0xFF141619) : Colors.white;
    final topBorder = isDark ? const Color(0xFF262A30) : const Color(0xFFE5E7EB);
    final activeColor = isDark ? const Color(0xFF34D399) : const Color(0xFF009D2E);
    final totalTabs = tabs.length + (showAppsDrawer ? 1 : 0);
    final hasValidActive = activeIndex >= 0 && activeIndex < totalTabs;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: barBg,
        border: Border(top: BorderSide(color: topBorder, width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const sidePad = 4.0;
                const indicatorWidth = 28.0;
                final rowWidth = (constraints.maxWidth - sidePad * 2).clamp(
                  0.0,
                  double.infinity,
                );
                final slotWidth = totalTabs > 0 ? rowWidth / totalTabs : 0.0;
                return Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        left: sidePad,
                        right: sidePad,
                        top: 10,
                        bottom: 6,
                      ),
                      child: Row(
                        children: [
                          for (var i = 0; i < tabs.length; i++)
                            Expanded(
                              child: _BalancedNavItem(
                                key: ValueKey(
                                  'tab_item_${tabs[i].path.replaceAll('/', '')}',
                                ),
                                icon: tabs[i].icon,
                                label: tabs[i].label,
                                selected: i == activeIndex,
                                badgeCount: _getBadgeCount(
                                  tabs[i].path,
                                  chatUnread,
                                ),
                                barBg: barBg,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  context.go(tabs[i].path);
                                },
                              ),
                            ),
                          if (showAppsDrawer)
                            Expanded(
                              child: _BalancedNavItem(
                                key: const ValueKey('tab_item_apps_drawer'),
                                icon: LucideIcons.layoutGrid,
                                label: 'Ứng dụng',
                                selected: isAppsSelected,
                                badgeCount: 0,
                                barBg: barBg,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  showModalBottomSheet<void>(
                                    context: context,
                                    isScrollControlled: true,
                                    backgroundColor: Colors.transparent,
                                    builder: (ctx) => AppDrawerBottomSheet(
                                      currentPath: currentPath,
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (hasValidActive && slotWidth > 0)
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        top: 0,
                        left: sidePad +
                            activeIndex * slotWidth +
                            (slotWidth - indicatorWidth) / 2,
                        child: Container(
                          key: const ValueKey('bottom_nav_top_indicator'),
                          width: indicatorWidth,
                          height: 3,
                          decoration: BoxDecoration(
                            color: activeColor,
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _BalancedNavItem extends StatelessWidget {
  const _BalancedNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.badgeCount,
    required this.barBg,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final int badgeCount;
  final Color barBg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeColor = isDark ? const Color(0xFF34D399) : const Color(0xFF009D2E);
    final inactiveColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final itemColor = selected ? activeColor : inactiveColor;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        label: '$label${badgeCount > 0 ? ", $badgeCount unread" : ""}',
        button: true,
        selected: selected,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  AnimatedScale(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    scale: selected ? 1.08 : 1.0,
                    child: Icon(
                      icon,
                      size: 21,
                      color: itemColor,
                    ),
                  ),
                  if (badgeCount > 0)
                    Positioned(
                      top: -5,
                      right: badgeCount > 99 ? -13 : (badgeCount > 9 ? -10 : -7),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: barBg,
                            width: 1.5,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          badgeCount > 99 ? '99+' : badgeCount.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  color: itemColor,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  height: 1.15,
                  letterSpacing: 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

int _getBadgeCount(String path, int chatUnread) {
  if (path == '/chat') return chatUnread;
  return 0;
}

class _TabSpec {
  const _TabSpec({required this.label, required this.path, required this.icon});
  final String label;
  final String path;
  final IconData icon;
}

/// Avatar circle with initials fallback and per-user/group gradient ring.
/// Used wherever a user or chat group is referenced in chat/tickets/attendance.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.userId,
    required this.displayName,
    this.email,
    this.avatarUrl,
    this.size = 40,
    this.isGroup = false,
  });

  final String userId;
  final String displayName;
  final String? email;
  final String? avatarUrl;
  final double size;
  final bool isGroup;

  String get _initials {
    final cleaned = displayName.trim();
    if (cleaned.isEmpty) {
      if (email != null && email!.trim().isNotEmpty) {
        return email!.trim()[0].toUpperCase();
      }
      return userId.trim().isEmpty ? '?' : userId.trim()[0].toUpperCase();
    }
    final parts = cleaned.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length.clamp(0, 1)).toUpperCase();
    }
    final firstChar = parts.first.isNotEmpty ? parts.first[0] : '';
    final lastChar = parts.last.isNotEmpty ? parts.last[0] : '';
    final combined = (firstChar + lastChar).toUpperCase();
    return combined.isEmpty ? '?' : combined;
  }

  /// Stable hue from 0..1 based on user id or name so each person gets a
  /// consistent colour across the app.
  Color get _userColor {
    final seed = (userId.trim() + displayName.trim()).hashCode & 0x7FFFFFFF;
    final h = seed % 360;
    return HSLColor.fromAHSL(1, h.toDouble(), 0.55, 0.52).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Center(
      child: isGroup
          ? Icon(
              LucideIcons.users,
              color: Colors.white,
              size: size * 0.48,
            )
          : Text(
              _initials,
              style: TextStyle(
                color: Colors.white,
                fontSize: size * 0.36,
                fontWeight: FontWeight.w700,
              ),
            ),
    );

    final borderGradient = isGroup
        ? const LinearGradient(
            colors: [Color(0xFF0D9488), Color(0xFF2563EB)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : LinearGradient(
            colors: [_userColor, _userColor.withValues(alpha: 0.6)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          );

    final backgroundGradient = isGroup
        ? const LinearGradient(
            colors: [Color(0xFF14B8A6), Color(0xFF3B82F6)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : AppColors.accent(_userColor);

    return Container(
      key: const ValueKey('user_avatar_widget'),
      width: size + 4,
      height: size + 4,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: borderGradient,
      ),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: backgroundGradient,
          border: Border.all(color: AppColors.surface, width: 2),
        ),
        child: ClipOval(
          child: Stack(
            fit: StackFit.expand,
            children: [
              fallback,
              if (_avatarContent() != null) _avatarContent()!,
            ],
          ),
        ),
      ),
    );
  }

  Widget? _avatarContent() {
    final value = avatarUrl?.trim();
    if (value == null ||
        value.isEmpty ||
        value == 'false' ||
        value == 'null' ||
        value == 'undefined') {
      return null;
    }
    final memoryImage = value.startsWith('data:image')
        ? _safeDataImage(value)
        : !value.contains('/') && value.length > 80
        ? _safeMemoryImage(value)
        : null;
    if (memoryImage != null) {
      return Image(
        key: ValueKey(value),
        image: memoryImage,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }

    final networkUrl = _networkAvatarUrl(value);
    if (networkUrl == null) return null;

    return _AvatarNetworkImage(
      url: networkUrl,
      size: size,
    );
  }

  MemoryImage? _safeMemoryImage(String value) {
    try {
      return MemoryImage(base64Decode(value));
    } on FormatException {
      return null;
    }
  }

  MemoryImage? _safeDataImage(String value) {
    final comma = value.indexOf(',');
    if (comma == -1) return null;
    return _safeMemoryImage(value.substring(comma + 1));
  }

  String? _networkAvatarUrl(String rawValue) {
    if (rawValue.trim().isEmpty) return null;
    var value = rawValue.trim();

    // Chuẩn hoá /web/image sang API Mobile /api/v1/mobile/avatar/ tránh lỗi 401 Cookie Session
    final webUserMatch = RegExp(r'/web/image/res\.users/(\d+)').firstMatch(value);
    if (webUserMatch != null) {
      value = '/api/v1/mobile/avatar/users/${webUserMatch.group(1)}';
    }
    final webPartnerMatch = RegExp(r'/web/image/res\.partner/(\d+)').firstMatch(value);
    if (webPartnerMatch != null) {
      value = '/api/v1/mobile/avatar/partners/${webPartnerMatch.group(1)}';
    }

    String absoluteUrl;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      absoluteUrl = odooApiClient.authenticatedUrl(value);
    } else if (value.startsWith('/')) {
      try {
        absoluteUrl = odooApiClient.authenticatedUrl(value);
      } on FormatException {
        return null;
      }
    } else {
      return null;
    }

    return absoluteUrl;
  }
}

class _AvatarNetworkImage extends StatelessWidget {
  _AvatarNetworkImage({
    required this.url,
    required this.size,
  }) : super(key: ValueKey(url));

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Image.network(
      url,
      headers: odooApiClient.headersForUrl(url),
      key: ValueKey(url),
      fit: BoxFit.cover,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
      cacheHeight: (size * MediaQuery.devicePixelRatioOf(context)).round(),
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          return ColoredBox(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            child: SizedBox.expand(child: child),
          );
        }
        return const SizedBox.shrink();
      },
      errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
    );
  }
}
