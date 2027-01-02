import 'package:models/domain.dart';

import 'package:network_interface/src/paginated_result.dart';
import 'package:network_interface/src/plugin_refusal.dart';
import 'package:network_interface/src/plugin_remote_data_source.dart';
import 'package:network_interface/src/plugin_remote_exception.dart';

/// Remote data source for what one unit decides about a plugin: the server,
/// a household or the signed-in user (#237, #1241).
///
/// Nothing here has a local copy: a page reads through this every time it
/// opens, and every change goes straight to the server.
///
/// Implementations run over a **per-server** authenticated transport, as
/// [PluginRemoteDataSource]'s do.
///
/// ## Wire contract
///
/// Backend `libs/api/plugin`, all under the `api` global prefix. Each unit has
/// the same routes under a path of its own:
///
/// | Unit | Path |
/// |---|---|
/// | [PluginServerUnit] | `/api/plugins/:slug` |
/// | [PluginHouseholdUnit] | `/api/households/:id/plugins/:slug` |
/// | [PluginUserUnit] | `/api/users/me/plugins/:slug` |
///
/// [fetchPage] reads that path without the slug, and answers
/// `{ plugins: [...], pagination }`.
///
/// | Method | Route | Body, or what it answers |
/// |---|---|---|
/// | [fetchSettings] | `GET settings` | the settings, unwrapped |
/// | [saveSettings] | `PATCH settings` | `{ config?, secrets? }` |
/// | [fetchConsent] | `GET consent[?manifest=staged]` | `{ presentation }` |
/// | [fetchFeatures] | `GET features` | `{ featureState }` |
/// | [toggleConsent] | `POST consent/toggle` | `{ manifestSha256, locale, answer }` |
/// | [reviewConsent] | `POST consent/review` | `{ manifestSha256, locale, answers }` |
/// | [switchOn] | `POST enable` | the review's, and `{ config?, secrets? }` |
/// | [switchOff] | `POST disable` | nothing |
///
/// The settings are `{ schema, required?, config, outboundHosts?, secrets }`.
/// An answer is `{ permissionSlug, status: 'Granted' | 'Denied', riskLevel }`.
/// Nothing reads what a write answers: two can both be recorded, so what
/// stands is what a read says after it.
///
/// ## Failure classification
///
/// As [PluginRemoteDataSource] files them, on routes that name one plugin, and
/// for [fetchPage] as its own list.
abstract class PluginUnitRemoteDataSource {
  /// One page of the plugins [unit] could switch on, each with where it stands
  /// there. For a household, those that serve households; for the user, every
  /// plugin the server has, whether or not it asks anything of a user.
  ///
  /// The server's own plugins are [PluginRemoteDataSource.fetchPage]'s, so
  /// [PluginServerUnit] throws [ArgumentError].
  Future<PaginatedResult<PluginUnitRow>> fetchPage(
    PluginUnit unit, {
    int page = 1,
    int limit = PluginRemoteDataSource.maxPageSize,
  });

  /// The settings of [unit] for the plugin [slug], or null when the plugin
  /// has no settings for that kind of unit.
  Future<PluginSettings?> fetchSettings(PluginUnit unit, String slug);

  /// Saves [write], which must carry a document, secrets or both: one with
  /// neither throws [ArgumentError].
  ///
  /// Throws [PluginRefusedException], among others with
  /// [PluginRefusalCode.settingsInvalid] and its settings issues.
  Future<void> saveSettings(
    PluginUnit unit,
    String slug,
    PluginSettingsWrite write,
  );

  /// What the plugin [slug] asks for, and where the answers of [unit] stand.
  ///
  /// With [staged], what its staged update asks for, which a household or a
  /// user can agree to ahead of the update. The server's own consent to one is
  /// its approval, so [staged] with [PluginServerUnit] throws [ArgumentError].
  Future<PluginConsentSurface> fetchConsent(
    PluginUnit unit,
    String slug, {
    bool staged = false,
  });

  /// Whether each of the plugin's features is on for [unit], and why not.
  Future<PluginUnitFeatures> fetchFeatures(PluginUnit unit, String slug);

  /// Allows or refuses one optional permission, as [shown] had it.
  ///
  /// Throws [PluginRefusedException], among others with
  /// [PluginRefusalCode.consentStale] when [shown] is out of date. An answer
  /// whose risk is unknown throws [ArgumentError]: the server takes back only
  /// the risk it showed.
  Future<void> toggleConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    PluginConsentAnswer answer,
  );

  /// Answers what the plugin is waiting for, as [shown] had it, in one act.
  ///
  /// The server takes only answers that allow for [PluginServerUnit]. For a
  /// household or a user, refusing a required permission also switches the
  /// plugin off there. Throws as [toggleConsent] does.
  Future<void> reviewConsent(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers,
  );

  /// Switches the plugin on for a household or the user, with [answers] to
  /// what it asks as [shown] had it, and [settings] where they have any to
  /// save with it (#801).
  ///
  /// [answers] must allow every required permission that [unit] decides. An
  /// optional one left out stays as it is. All of it applies, or nothing.
  ///
  /// Throws as [toggleConsent] does, and [PluginRefusedException] with
  /// [PluginRefusalCode.serverSettingsRequired], or with
  /// [PluginRefusalCode.unitSettingsRequired] or
  /// [PluginRefusalCode.settingsInvalid] and its settings issues. With none,
  /// [PluginRefusalCode.unitSettingsRequired] asks for settings that weren't
  /// sent.
  ///
  /// The server's switch is [PluginRemoteDataSource.setEnabled], so
  /// [PluginServerUnit] throws [ArgumentError].
  Future<void> switchOn(
    PluginUnit unit,
    String slug,
    PluginConsentSurface shown,
    List<PluginConsentAnswer> answers, {
    PluginSettingsWrite? settings,
  });

  /// Switches the plugin off for a household or the user. Their answers and
  /// settings are kept.
  ///
  /// It works for a plugin that no longer serves that kind of unit too. Throws
  /// [PluginRefusedException] with [PluginRefusalCode.neverSwitchedOn] when it
  /// was never on there, and [ArgumentError] for [PluginServerUnit].
  Future<void> switchOff(PluginUnit unit, String slug);
}
