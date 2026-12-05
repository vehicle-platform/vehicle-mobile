import 'package:flutter/material.dart';

import 'package:vehicle_mobile/l10n/l10n.dart';
import 'package:vehicle_mobile/services/app_update/app_update_controller.dart';
import 'package:vehicle_mobile/ui/theme/app_theme.dart';
import 'package:vehicle_mobile/ui/widgets/cockpit.dart';
import 'package:vehicle_mobile/ui/widgets/common.dart';

/// Settings section "App updates" (D-153): the installed build, "Check for
/// updates", the available version with its notes and the "Update" button with
/// progress, and the one-time "allow installs" hint. Rendered only where the
/// updater exists (Android).
class AppUpdateSection extends StatelessWidget {
  const AppUpdateSection({super.key, required this.controller});

  final AppUpdateController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l = context.l10n;
        final t = context.vehicle;
        final small = Theme.of(context).textTheme.bodySmall;
        final state = controller.state;
        final installed = controller.installedVersionCode;
        final installedName = controller.installedVersionName;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionLabel(l.appUpdateTitle),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (installed >= 0)
                    Text(
                        installedName == null
                            ? l.appUpdateInstalled(installed)
                            : l.appUpdateInstalledNamed(
                                installedName, installed),
                        style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: Spacing.sm),
                  ..._body(context, l, t, small, state),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _body(BuildContext context, AppLocalizations l, VehicleTokens t,
      TextStyle? small, AppUpdateState state) {
    final checkButton = Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(
        onPressed: () => controller.check(manual: true),
        child: Text(l.appUpdateCheck),
      ),
    );
    switch (state) {
      case AppUpdateIdle(:final upToDate):
        return [
          if (upToDate) ...[
            Text(l.appUpdateUpToDate, style: small),
            const SizedBox(height: Spacing.sm),
          ],
          checkButton,
        ];
      case AppUpdateChecking():
        return [
          Text(l.appUpdateChecking, style: small),
          const SizedBox(height: Spacing.sm),
          const LinearProgressIndicator(),
        ];
      case AppUpdateAvailable(:final release):
        return [
          _release(context, l, t, small, release.versionName,
              release.versionCode, release.notes),
          const SizedBox(height: Spacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: controller.moving ? null : controller.startUpdate,
              child: Text(l.appUpdateAction),
            ),
          ),
        ];
      case AppUpdateDownloading(:final release, :final progress):
        return [
          _release(context, l, t, small, release.versionName,
              release.versionCode, null),
          const SizedBox(height: Spacing.sm),
          Text(l.appUpdateDownloading((progress * 100).round()), style: small),
          const SizedBox(height: Spacing.xs),
          LinearProgressIndicator(value: progress),
        ];
      case AppUpdateVerifying():
        return [
          Text(l.appUpdateVerifying, style: small),
          const SizedBox(height: Spacing.sm),
          const LinearProgressIndicator(),
        ];
      case AppUpdateReadyToInstall():
        return [Text(l.appUpdateConfirm, style: small)];
      case AppUpdateNeedsPermission(:final release):
        return [
          _release(context, l, t, small, release.versionName,
              release.versionCode, release.notes),
          const SizedBox(height: Spacing.sm),
          Text(l.appUpdatePermissionHint, style: small),
          const SizedBox(height: Spacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: controller.openInstallSettings,
              child: Text(l.appUpdatePermissionButton),
            ),
          ),
        ];
      case AppUpdateError(:final failure, :final release):
        return [
          EdgeRow(
            edge: t.critical,
            child: Text(_failureText(l, failure), style: small),
          ),
          const SizedBox(height: Spacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: release == null
                ? checkButton
                : FilledButton(
                    onPressed:
                        controller.moving ? null : controller.startUpdate,
                    child: Text(l.appUpdateRetry),
                  ),
          ),
        ];
    }
  }

  Widget _release(BuildContext context, AppLocalizations l, VehicleTokens t,
      TextStyle? small, String name, int code, String? notes) {
    return EdgeRow(
      edge: t.accent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.appUpdateAvailable(name, code),
              style: Theme.of(context).textTheme.titleSmall),
          if (notes != null) ...[
            const SizedBox(height: Spacing.xs),
            Text(notes, style: small),
          ],
        ],
      ),
    );
  }

  static String _failureText(AppLocalizations l, AppUpdateFailure f) =>
      switch (f) {
        AppUpdateFailure.unreachable => l.appUpdateErrUnreachable,
        AppUpdateFailure.unauthorized => l.appUpdateErrUnauthorized,
        AppUpdateFailure.server => l.appUpdateErrServer,
        AppUpdateFailure.storage => l.appUpdateErrStorage,
        AppUpdateFailure.sizeMismatch => l.appUpdateErrSize,
        AppUpdateFailure.hashMismatch => l.appUpdateErrHash,
        AppUpdateFailure.installFailed => l.appUpdateErrInstall,
      };
}

/// The small shell indicator: a thin tappable line, only while a release is
/// available and the bike is stopped; opens Settings.
class AppUpdateIndicator extends StatelessWidget {
  const AppUpdateIndicator(
      {super.key, required this.controller, required this.onTap});

  final AppUpdateController controller;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.indicatorVisible) return const SizedBox.shrink();
        final t = context.vehicle;
        final l = context.l10n;
        return Semantics(
          button: true,
          label: l.appUpdateIndicator,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: Spacing.lg, vertical: Spacing.xs),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Icon(Icons.system_update_alt, size: 14, color: t.accent),
                  const SizedBox(width: Spacing.xs),
                  Text(l.appUpdateIndicator,
                      style: Theme.of(context)
                          .textTheme
                          .labelSmall
                          ?.copyWith(color: t.accent)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
