import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

const household = PluginHouseholdUnit('household-1');
const user = PluginUserUnit();

/// A switched-on row of a household's or a user's list, with what a test
/// varies. Without a [state] it stands as its switch says.
PluginUnitRow unitRow(
  String slug, {
  String? displayName = 'BoardGameGeek',
  String? description = 'Game data from BoardGameGeek',
  PluginCategory category = PluginCategory.dataGateway,
  PluginScope scope = PluginScope.household,
  bool enabled = true,
  bool? anchored,
  bool serverEnabled = true,
  bool manifestUnreadable = false,
  PluginUnitState? state,
  PluginDormancy? dormancy,
  List<PluginConsentEntry> outstanding = const [],
  List<PluginConsentEntry> optionalOff = const [],
}) => PluginUnitRow(
  id: 'id-$slug',
  slug: slug,
  category: category,
  scope: scope,
  serverEnabled: serverEnabled,
  anchored: anchored ?? enabled,
  enabled: enabled,
  displayName: displayName,
  description: description,
  manifestUnreadable: manifestUnreadable,
  standing: PluginUnitStanding(
    state: state ?? (enabled ? PluginUnitState.on : PluginUnitState.off),
    dormancy: dormancy,
    consent: PluginConsentStanding(
      outstanding: outstanding,
      optionalOff: optionalOff,
    ),
  ),
);

/// A permission a unit's plugin lacks.
PluginConsentEntry lacking(
  PluginConsentKind kind, {
  String slug = 'game:read',
  bool required = true,
}) => PluginConsentEntry(
  slug: slug,
  kind: kind,
  required: required,
  riskLevel: RiskLevel.low,
  reason: 'Reason for $slug',
);

PaginatedResult<PluginUnitRow> unitPage(
  List<PluginUnitRow> rows, {
  bool hasMore = false,
}) => PaginatedResult(
  items: rows,
  meta: PaginationMeta(
    page: 1,
    limit: PluginRemoteDataSource.maxPageSize,
    total: rows.length,
    totalPages: 1,
    hasMore: hasMore,
  ),
);
