import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../core/app_info.dart';
import '../../core/cache/image_cache_service.dart';
import '../../core/server/server_session.dart';
import '../../core/settings/app_settings.dart';
import '../../core/errors.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  String? _busyServerId;
  bool _clearingCache = false;

  Future<void> _switchServer(SavedServer server) async {
    setState(() => _busyServerId = server.id);
    try {
      await ref.read(serverSessionProvider.notifier).switchServer(server.id);
      if (mounted) context.go('/home');
    } catch (error) {
      if (mounted) _showMessage('操作失败：${friendlyError(error)}');
    } finally {
      if (mounted) setState(() => _busyServerId = null);
    }
  }

  Future<void> _confirmDelete(SavedServer server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除服务器？'),
        content: Text('将删除“${server.name}”及其本机保存的 API Key。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: StashTokens.of(context).danger,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyServerId = server.id);
    try {
      await ref.read(serverSessionProvider.notifier).deleteServer(server.id);
    } catch (error) {
      if (mounted) _showMessage('操作失败：${friendlyError(error)}');
    } finally {
      if (mounted) setState(() => _busyServerId = null);
    }
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    try {
      final result = await ref.read(imageCacheClearerProvider)();
      if (!mounted) return;
      _showMessage(
        result.diskCleared
            ? '图片缓存已清理'
            : '内存图片缓存已清理，磁盘缓存清理失败：${friendlyError(result.error)}',
      );
    } catch (error) {
      if (mounted) _showMessage('清理图片缓存失败：${friendlyError(error)}');
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  Future<void> _chooseFontScale(double current) async {
    final selected = await showModalBottomSheet<double>(
      context: context,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                '字体大小',
                style: TextStyle(
                  color: StashTokens.of(context).text,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final entry in appFontScaleOptions.entries)
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                title: Text(entry.value),
                trailing: current == entry.key
                    ? Icon(
                        Icons.check_rounded,
                        color: StashTokens.of(context).primary,
                      )
                    : null,
                selected: current == entry.key,
                onTap: () => Navigator.pop(context, entry.key),
              ),
          ],
        ),
      ),
    );
    if (selected == null) return;
    await ref.read(appFontScaleProvider.notifier).setScale(selected);
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final connection = ref.watch(serverSessionProvider).asData?.value;
    final session = connection?.activeSession;
    final fontScale = ref.watch(appFontScaleProvider);
    if (session == null) return const SizedBox.shrink();
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          Row(
            children: [
              const Expanded(child: _GroupLabel('服务器')),
              IconButton(
                tooltip: '添加服务器',
                onPressed: _busyServerId == null
                    ? () => context.push('/servers/add')
                    : null,
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          _GroupCard(
            children: [
              for (
                var index = 0;
                index < connection!.servers.length;
                index++
              ) ...[
                if (index > 0) const Divider(height: 1),
                _ServerRow(
                  server: connection.servers[index],
                  isActive: connection.servers[index].id == session.id,
                  isBusy: _busyServerId == connection.servers[index].id,
                  disabled: _busyServerId != null,
                  onSwitch: () => _switchServer(connection.servers[index]),
                  onDelete: () => _confirmDelete(connection.servers[index]),
                ),
              ],
            ],
          ),
          const _GroupLabel('外观'),
          _GroupCard(
            children: [
              _SettingRow(
                icon: Icons.palette_outlined,
                iconAccent: true,
                title: '字体大小',
                subtitle: '调整应用内文字显示比例',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      appFontScaleOptions[fontScale] ?? '标准',
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: tokens.textTertiary,
                    ),
                  ],
                ),
                onTap: () => _chooseFontScale(fontScale),
              ),
              const Divider(height: 1),
              _SettingRow(
                icon: Icons.cached_rounded,
                title: '清理图片缓存',
                subtitle: '只清理封面和图片缓存，不影响收藏与服务器',
                trailing: _clearingCache
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '清理',
                            style: TextStyle(
                              color: tokens.primary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: tokens.textTertiary,
                          ),
                        ],
                      ),
                onTap: _clearingCache ? null : _clearCache,
              ),
            ],
          ),
          const _GroupLabel('媒体库（连接时统计）'),
          _GroupCard(
            children: [
              _StatRow(
                icon: Icons.movie_outlined,
                label: '视频总数',
                value: '${session.sceneCount}',
              ),
              const Divider(height: 1),
              _StatRow(
                icon: Icons.sell_outlined,
                label: '标签总数',
                value: '${session.tagCount}',
              ),
              const Divider(height: 1),
              _StatRow(
                icon: Icons.info_outline_rounded,
                label: '服务端版本',
                value: session.version,
              ),
            ],
          ),
          const _GroupLabel('安全'),
          const _GroupCard(
            children: [
              _SettingRow(
                icon: Icons.shield_outlined,
                iconAccent: true,
                title: '凭据已加密',
                subtitle: '每台服务器的 API Key 独立存储于 Android 安全存储中',
              ),
            ],
          ),
          const _GroupLabel('关于'),
          _GroupCard(
            children: [
              _SettingRow(
                icon: Icons.info_outline_rounded,
                title: '版本',
                trailing: Text(
                  appVersionLabel,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const Divider(height: 1),
              _SettingRow(
                icon: Icons.description_outlined,
                title: '隐私说明',
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: tokens.textTertiary,
                ),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('隐私说明'),
                    content: const SingleChildScrollView(
                      child: Text(appPrivacySummary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              _SettingRow(
                icon: Icons.article_outlined,
                title: '开源许可',
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: tokens.textTertiary,
                ),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Stash Flow',
                  applicationVersion: appVersionLabel,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.outlineSoft),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(children: children),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
    child: Text(
      label,
      style: TextStyle(
        color: StashTokens.of(context).textTertiary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconAccent = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool iconAccent;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: iconAccent
                      ? tokens.primaryContainer
                      : tokens.surfaceMuted,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: SizedBox.square(
                  dimension: 36,
                  child: Icon(
                    icon,
                    size: 19,
                    color: iconAccent ? tokens.primary : tokens.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: tokens.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  const _ServerRow({
    required this.server,
    required this.isActive,
    required this.isBusy,
    this.disabled = false,
    required this.onSwitch,
    required this.onDelete,
  });

  final SavedServer server;
  final bool isActive;
  final bool isBusy;
  final bool disabled;
  final VoidCallback onSwitch;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    final canTap = !isActive && !isBusy && !disabled;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: canTap ? onSwitch : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: isActive
                      ? tokens.primaryContainer
                      : tokens.surfaceMuted,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: SizedBox.square(
                  dimension: 36,
                  child: isBusy
                      ? const Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.dns_rounded,
                          size: 19,
                          color: isActive
                              ? tokens.primary
                              : tokens.textSecondary,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            server.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tokens.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.check_circle_rounded,
                            color: tokens.secondary,
                            size: 16,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      server.baseUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '删除服务器',
                onPressed: isBusy || disabled ? null : onDelete,
                icon: const Icon(Icons.delete_outline_rounded),
                color: tokens.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = StashTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceMuted,
              borderRadius: BorderRadius.circular(11),
            ),
            child: SizedBox.square(
              dimension: 36,
              child: Icon(icon, size: 19, color: tokens.textSecondary),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: tokens.text,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
