import 'package:app_shell/l10n/shell_localizations.dart';
import 'package:app_shell/src/bootstrap/failure_kind.dart';
import 'package:app_shell/src/bootstrap/platform_bootstrap.dart'
    show LocalDataScope;
import 'package:flutter/material.dart';
import 'package:ui/ui.dart';

/// Shown when bootstrap fails. Always offers retry; offers the destructive
/// delete-local-data recovery only when [canOfferReset] is true (repeated
/// failures the platform says a reset could fix: native's local meta
/// database, or web's stored server databases, or at once for local data
/// saved by a newer version of the app, #55), and even then only executes it
/// after explicit confirmation.
class BootstrapErrorScreen extends StatelessWidget {
  const BootstrapErrorScreen({
    required this.canOfferReset,
    required this.onRetry,
    required this.onReset,
    required this.localDataScope,
    this.failure = const OtherFailure(),
    this.localDataInUse = false,
    super.key,
  });

  static const retryButtonKey = Key('bootstrap_error_retry_button');
  static const resetButtonKey = Key('bootstrap_error_reset_button');
  static const resetConfirmButtonKey = Key(
    'bootstrap_error_reset_confirm_button',
  );
  static const resetCancelButtonKey = Key(
    'bootstrap_error_reset_cancel_button',
  );

  final bool canOfferReset;
  final VoidCallback onRetry;
  final VoidCallback onReset;

  /// The last reset could not finish because other tabs or windows hold the
  /// local data (#793). The body then asks the user to close them.
  final bool localDataInUse;

  /// Where the local data the reset deletes lives, from the platform (#953).
  /// Picks the confirmation text: a browser has no server list to lose, and
  /// may lose changes the server hasn't received (#793). Also picks the
  /// [LocalDataTooNew] body.
  final LocalDataScope localDataScope;

  /// What the platform made of the failure (#55). [LocalDataTooNew] says the
  /// data is newer than this app, and what to do about it.
  final FailureKind failure;

  Future<void> _confirmReset(BuildContext context) async {
    final i18n = ShellLocalizations.of(context);
    final title = i18n.shellBootstrapErrorResetConfirmTitle;
    final confirmed = await showBgeDialog<bool>(
      context,
      semanticLabel: title,
      builder: (dialogContext) => BgeAlertDialog(
        title: title,
        content: Text(
          switch (localDataScope) {
            LocalDataScope.browser =>
              i18n.shellBootstrapErrorResetConfirmBodyWeb,
            LocalDataScope.device => i18n.shellBootstrapErrorResetConfirmBody,
          },
        ),
        actions: [
          TextButton(
            key: resetCancelButtonKey,
            // The data can't be brought back, so Enter pressed straight away
            // cancels (#1403).
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(i18n.shellBootstrapErrorResetCancel),
          ),
          TextButton(
            key: resetConfirmButtonKey,
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(i18n.shellBootstrapErrorResetConfirmAction),
          ),
        ],
      ),
    );
    if (confirmed ?? false) onReset();
  }

  /// The in-use failure comes first: it is the reset's own, and says what to
  /// do now. Then local data newer than this app, worded by where it lives.
  String _body(ShellLocalizations i18n) {
    if (localDataInUse) return i18n.shellBootstrapErrorInUseBody;
    return switch (failure) {
      LocalDataTooNew(:final onDisk, :final supported) =>
        switch (localDataScope) {
          LocalDataScope.device => i18n.shellBootstrapErrorDataTooNewBody(
            onDisk,
            supported,
          ),
          LocalDataScope.browser => i18n.shellBootstrapErrorDataTooNewBodyWeb(
            onDisk,
            supported,
          ),
        },
      OtherFailure() => i18n.shellBootstrapErrorBody,
    };
  }

  @override
  Widget build(BuildContext context) {
    final i18n = ShellLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    return BgePage(
      centerVertically: true,
      child: BgeErrorState(
        icon: Icons.error_outline,
        iconColor: colorScheme.error,
        title: i18n.shellBootstrapErrorTitle,
        body: _body(i18n),
        retryLabel: i18n.shellBootstrapErrorRetry,
        retryKey: retryButtonKey,
        onRetry: onRetry,
        secondaryActions: [
          if (canOfferReset)
            OutlinedButton(
              key: resetButtonKey,
              style: OutlinedButton.styleFrom(
                foregroundColor: colorScheme.error,
              ),
              onPressed: () => _confirmReset(context),
              child: Text(i18n.shellBootstrapErrorReset),
            ),
        ],
      ),
    );
  }
}
