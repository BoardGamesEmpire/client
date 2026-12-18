import 'package:flutter/widgets.dart';
import 'package:profile/l10n/profile_localizations.dart';
import 'package:profile/src/export/profile_exporter.dart';

/// The profile category's display name and description for the export screen
/// (#93), or null when [key] is not one of the profile exporter's label keys.
///
/// Either key returns both strings, so a screen asking with the exporter's
/// `categoryNameKey` gets the description in the same call.
({String name, String description})? profileExportLabels(
  BuildContext context,
  String key,
) {
  if (key != ProfileExporter.nameLabelKey &&
      key != ProfileExporter.descriptionLabelKey) {
    return null;
  }
  final l10n = ProfileLocalizations.of(context);
  return (
    name: l10n.profileExportName,
    description: l10n.profileExportDescription,
  );
}
