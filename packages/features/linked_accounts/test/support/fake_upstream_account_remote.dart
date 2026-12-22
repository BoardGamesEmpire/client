import 'dart:async';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One call a [FakeUpstreamAccountRemote] was asked for, and the answer the
/// test completes by hand.
class FakeUpstreamCall<A, R> {
  FakeUpstreamCall(this.argument);

  final A argument;
  final Completer<R> answer = Completer<R>();
}

/// An [UpstreamAccountRemoteDataSource] whose answers a test completes by
/// hand.
class FakeUpstreamAccountRemote implements UpstreamAccountRemoteDataSource {
  /// The `acceptLanguage` of each list read.
  final List<FakeUpstreamCall<String?, UpstreamAccounts>> fetches = [];

  /// The username of each link.
  final List<FakeUpstreamCall<String, UpstreamAccount>> links = [];

  /// The upstream of each unlink.
  final List<FakeUpstreamCall<String, void>> unlinks = [];

  @override
  Future<UpstreamAccounts> fetch({String? acceptLanguage}) =>
      _record(fetches, acceptLanguage);

  @override
  Future<UpstreamAccount> linkBoardGameGeek(String username) =>
      _record(links, username);

  @override
  Future<void> unlink(String upstream) => _record(unlinks, upstream);

  Future<R> _record<A, R>(List<FakeUpstreamCall<A, R>> calls, A argument) {
    final call = FakeUpstreamCall<A, R>(argument);
    calls.add(call);
    return call.answer.future;
  }
}

/// An account as the server lists it.
UpstreamAccount accountFixture({
  String upstream = UpstreamKeys.boardGameGeek,
  String externalId = 'BGFan',
  String? displayName,
  String? profileUrl,
  bool verified = false,
  DateTime? linkedAt,
}) => UpstreamAccount(
  upstream: upstream,
  externalId: externalId,
  displayName: displayName,
  profileUrl: profileUrl,
  verified: verified,
  linkedAt: linkedAt ?? DateTime.utc(2026, 11, 19, 12),
);

/// A list answer. By default the server can link BoardGameGeek and the user
/// has no account.
UpstreamAccounts accountsFixture({
  List<UpstreamAccount> accounts = const [],
  List<String> linkable = const [UpstreamKeys.boardGameGeek],
  String policyUrl = '/api/privacy-policy',
  DateTime? policyUpdatedAt,
}) => UpstreamAccounts(
  upstreamAccounts: accounts,
  linkableUpstreams: linkable,
  privacyPolicy: UpstreamPrivacyPolicy(
    url: policyUrl,
    language: 'en',
    updatedAt: policyUpdatedAt ?? DateTime.utc(2026, 11, 18),
  ),
);
