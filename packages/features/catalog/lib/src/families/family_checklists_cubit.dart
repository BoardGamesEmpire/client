import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:game_catalog/src/families/family_checklists_state.dart';
import 'package:game_catalog/src/search/data_gateway_search_grant.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

export 'package:game_catalog/src/families/family_checklists_state.dart';

/// Reads the games of a search result's families from its DataGateway, a
/// page at a time, and holds which of them the user ticked (#1047).
///
/// The owner calls [load] when the families are to be shown, and again for a
/// retry. [showMore] reads one family's next page, and asks again for one that
/// failed. A 403 is recorded on the grant, as the expansions' read records
/// it, and nothing asks again this session. A read that a later [load] has
/// overtaken changes nothing when it answers, unless it was refused: that
/// holds for every read.
///
/// **One set of ticks** serves all the families, so a game listed in two of
/// them is ticked in both and imported once. Rows arrive unticked. A page can
/// list a game again, in its family or another's: one the server holds by then
/// is marked so wherever it is listed, and loses its tick.
///
/// **Some games are never listed:** the searched game, which the server leaves
/// out of the first page of a family but not of a later one, and those named
/// to [hideExpansions].
///
/// Once closed, every method does nothing: a read still out then ends without
/// a word.
class FamilyChecklistsCubit extends Cubit<FamilyChecklistsState> {
  FamilyChecklistsCubit({
    required this._remote,
    required this._gatewayId,
    required String externalId,
    this._grant,
    BgeLogger? logger,
  }) : _externalId = externalId,
       _hidden = {externalId},
       _logger = logger ?? BgeLogger('bge.catalog.families'),
       super(const FamilyChecklistsLoading());

  final GamesRemoteDataSource _remote;
  final String _gatewayId;
  final String _externalId;
  final DataGatewaySearchGrant? _grant;
  final BgeLogger _logger;

  /// The games left out of every family.
  final Set<String> _hidden;

  /// The External IDs ticked.
  final Set<String> _ticked = {};

  /// Each family as read, hidden games included, by its id, in the order the
  /// DataGateway lists them.
  final Map<String, FamilyChecklist> _families = {};

  /// The offset of the next page to ask for, by family.
  final Map<String, int> _offsets = {};

  /// Counts the [load]s, so a read can tell that one has overtaken it.
  int _loads = 0;

  /// Reads the families of the game, each with its first page, with nothing
  /// ticked.
  Future<void> load() async {
    if (isClosed || _refusedByGrant()) return;
    final load = ++_loads;
    if (state is! FamilyChecklistsLoading) {
      emit(const FamilyChecklistsLoading());
    }
    try {
      final answer = await _remote.fetchFamilies(
        gatewayId: _gatewayId,
        externalId: _externalId,
      );
      if (isClosed || load != _loads) return;
      // Which families the game is in isn't known, which is not none.
      if (answer.unanswered && answer.families.isEmpty) {
        emit(const FamilyChecklistsFailed(unanswered: true));
        return;
      }
      _families.clear();
      _offsets.clear();
      _ticked.clear();
      for (final page in answer.families) {
        _families[page.externalId] = FamilyChecklist(
          externalId: page.externalId,
          name: page.name,
          kind: page.kind,
          games: _merged(const [], page.games),
          paging: _pagingAfter(page),
        );
        _offsets[page.externalId] = _offsetAfter(0, page);
      }
      _emitReady();
    } on GamesForbiddenException catch (e) {
      _refuse(e);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Reading the families failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (isClosed || load != _loads) return;
      emit(const FamilyChecklistsFailed(unanswered: false));
    }
  }

  /// Reads the next page of the family [familyExternalId], or asks again for
  /// the one that failed. Does nothing while its page is being read, and for a
  /// family read to its end.
  Future<void> showMore(String familyExternalId) async {
    if (isClosed || state is! FamilyChecklistsReady) return;
    final paging = _families[familyExternalId]?.paging;
    if (paging != FamilyPaging.more && paging != FamilyPaging.failed) return;
    if (_refusedByGrant()) return;
    final offset = _offsets[familyExternalId]!;
    final load = _loads;
    _update(familyExternalId, paging: FamilyPaging.loading);
    try {
      final page = await _remote.fetchFamilyPage(
        gatewayId: _gatewayId,
        familyExternalId: familyExternalId,
        offset: offset,
      );
      if (_overtaken(load)) return;
      _offsets[familyExternalId] = _offsetAfter(offset, page);
      _relist(page.games);
      _update(
        familyExternalId,
        games: _merged(_families[familyExternalId]!.games, page.games),
        paging: _pagingAfter(page),
      );
    } on GamesForbiddenException catch (e) {
      _refuse(e);
    } on Object catch (error, stackTrace) {
      _logger.warn(
        "Reading a family's next page failed",
        error: error,
        stackTrace: stackTrace,
      );
      if (_overtaken(load)) return;
      _update(familyExternalId, paging: FamilyPaging.failed);
    }
  }

  /// Whether a page asked for after [load] loads has nothing to add to any
  /// more: closed, refused by another family's page, or loaded again since.
  bool _overtaken(int load) =>
      isClosed || load != _loads || state is! FamilyChecklistsReady;

  /// Whether [hit] can be ticked: not one the server already holds, even
  /// where the searched game is imported again.
  bool isTickable(GameSearchHit hit) => !hit.isOnServer;

  /// Ticks or unticks a listed game. One that can't be ticked stays as it is.
  void toggle(String externalId) {
    if (isClosed) return;
    final current = state;
    if (current is! FamilyChecklistsReady) return;
    final listed = current.families
        .expand((family) => family.games)
        .any((hit) => hit.externalId == externalId && isTickable(hit));
    if (!listed) return;
    if (!_ticked.remove(externalId)) _ticked.add(externalId);
    _emitReady();
  }

  /// Ticks every tickable game listed in a family, or clears them.
  void setAll(String familyExternalId, {required bool ticked}) {
    if (isClosed) return;
    final current = state;
    if (current is! FamilyChecklistsReady) return;
    final ids = [
      for (final family in current.families)
        if (family.externalId == familyExternalId)
          for (final hit in family.games)
            if (isTickable(hit)) hit.externalId,
    ];
    if (ticked) {
      _ticked.addAll(ids);
    } else {
      _ticked.removeAll(ids);
    }
    _emitReady();
  }

  /// Leaves the games listed as expansions out of every family, from now on.
  /// Answers the ones that were ticked, unticking them here.
  Set<String> hideExpansions(Set<String> externalIds) {
    if (isClosed) return const {};
    _hidden.addAll(externalIds);
    final moved = _ticked.intersection(externalIds);
    _ticked.removeAll(moved);
    if (state is FamilyChecklistsReady) _emitReady();
    return moved;
  }

  /// The ticked games, each once, in the order listed.
  List<GameSearchHit> get tickedGames {
    final current = state;
    if (current is! FamilyChecklistsReady) return const [];
    final seen = <String>{};
    return [
      for (final family in current.families)
        for (final hit in family.games)
          if (_ticked.contains(hit.externalId) &&
              isTickable(hit) &&
              seen.add(hit.externalId))
            hit,
    ];
  }

  /// Refuses without a request where the grant already is.
  bool _refusedByGrant() {
    if (_grant?.mayAsk != false) return false;
    emit(const FamilyChecklistsRefused());
    return true;
  }

  void _refuse(GamesForbiddenException refusal) {
    _grant?.refuse(refusal.apiMessage);
    if (isClosed) return;
    emit(const FamilyChecklistsRefused());
  }

  /// Puts the games [read] just now in the place of the same ones listed
  /// before, in every family, and unticks those the server holds by now.
  void _relist(List<GameSearchHit> read) {
    final latest = {for (final hit in read) hit.externalId: hit};
    _families.updateAll(
      (_, family) => family.copyWith(
        games: [for (final hit in family.games) latest[hit.externalId] ?? hit],
      ),
    );
    _ticked.removeWhere((externalId) {
      final hit = latest[externalId];
      return hit != null && !isTickable(hit);
    });
  }

  void _update(
    String familyExternalId, {
    required FamilyPaging paging,
    List<GameSearchHit>? games,
  }) {
    _families[familyExternalId] = _families[familyExternalId]!.copyWith(
      games: games,
      paging: paging,
    );
    _emitReady();
  }

  void _emitReady() => emit(
    FamilyChecklistsReady(
      families: [
        for (final family in _families.values)
          family.copyWith(
            games: [
              for (final hit in family.games)
                if (!_hidden.contains(hit.externalId)) hit,
            ],
          ),
      ],
      ticked: {..._ticked},
    ),
  );

  /// [listed] with the games of [more] it doesn't hold, each once.
  static List<GameSearchHit> _merged(
    List<GameSearchHit> listed,
    List<GameSearchHit> more,
  ) {
    final seen = {for (final hit in listed) hit.externalId};
    return [
      ...listed,
      for (final hit in more)
        if (seen.add(hit.externalId)) hit,
    ];
  }

  static FamilyPaging _pagingAfter(GameFamilyPage page) =>
      switch (page.hasMore) {
        true => FamilyPaging.more,
        false => FamilyPaging.complete,
        null => FamilyPaging.failed,
      };

  /// The offset to ask for after the page at [offset]: the next one only
  /// where that page said more follow.
  static int _offsetAfter(int offset, GameFamilyPage page) =>
      page.hasMore == true
      ? offset + GamesRemoteDataSource.familyPageSize
      : offset;
}
