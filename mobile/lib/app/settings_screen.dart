import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:luqa/app/theme_mode_controller.dart';
import 'package:luqa/core/sync/sync_overview.dart';
import 'package:luqa/design_system/luqa_section_header.dart';
import 'package:luqa/design_system/luqa_segments.dart';
import 'package:luqa/design_system/luqa_tokens.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/health/presentation/health_connect_tile.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authentication = ref.watch(authControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            LuqaSpacing.lg,
            LuqaSpacing.md,
            LuqaSpacing.lg,
            LuqaSpacing.xxl,
          ),
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Account(),
                    const SizedBox(height: LuqaSpacing.xl),
                    const LuqaSectionHeader('Appearance'),
                    LuqaSegments<ThemeMode>(
                      segments: const [
                        LuqaSegment(value: ThemeMode.system, label: 'System'),
                        LuqaSegment(value: ThemeMode.light, label: 'Light'),
                        LuqaSegment(value: ThemeMode.dark, label: 'Dark'),
                      ],
                      selected: ref.watch(themeModeProvider),
                      onChanged: ref.read(themeModeProvider.notifier).select,
                    ),
                    const SizedBox(height: LuqaSpacing.xl),
                    const LuqaSectionHeader('Sync'),
                    const _SyncRow(),
                    const Divider(),
                    const HealthConnectTile(),
                    if (kDebugMode) ...[
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.palette_outlined),
                        title: const Text('Component gallery'),
                        subtitle: const Text('Debug builds only'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.push('/gallery'),
                      ),
                    ],
                    const SizedBox(height: LuqaSpacing.section),
                    OutlinedButton(
                      onPressed: authentication.isLoading
                          ? null
                          : () => _signOut(context, ref),
                      child: Text(
                        authentication.isLoading ? 'Signing out…' : 'Sign out',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final waiting = ref.read(syncOverviewProvider).pending;
    if (waiting > 0) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            waiting == 1
                ? '1 change not synced yet'
                : '$waiting changes not synced yet',
          ),
          content: const Text(
            'They stay on this phone and sync when you sign in here again.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Sign out'),
            ),
          ],
        ),
      );
      if (leave != true || !context.mounted) return;
    }
    await ref.read(authControllerProvider.notifier).signOut();
  }
}

class _Account extends ConsumerWidget {
  const _Account();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final user = ref.watch(authControllerProvider).value?.user;
    return Row(
      children: [
        CircleAvatar(
          radius: 24,
          backgroundColor: LuqaPalette.of(context).raised,
          foregroundColor: theme.colorScheme.onSurface,
          child: Text(user?.initial ?? 'L', style: theme.textTheme.titleMedium),
        ),
        const SizedBox(width: LuqaSpacing.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user?.displayName ?? 'Luqa',
                style: theme.textTheme.titleMedium,
              ),
              if (user != null && user.email.isNotEmpty)
                Text(
                  user.email,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Whether everything done on this phone has reached the server.
class _SyncRow extends ConsumerWidget {
  const _SyncRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncOverviewProvider);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        sync.pending == 0
            ? Icons.cloud_done_outlined
            : Icons.cloud_upload_outlined,
      ),
      title: Text(switch (sync.pending) {
        0 => 'Everything is synced',
        1 => '1 change waiting',
        final count => '$count changes waiting',
      }),
      subtitle: sync.error == null ? null : Text(sync.error!),
      trailing: sync.isSyncing
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : sync.pending == 0
          ? null
          : TextButton(
              onPressed: () => syncEverything(ref),
              child: const Text('Sync now'),
            ),
    );
  }
}
