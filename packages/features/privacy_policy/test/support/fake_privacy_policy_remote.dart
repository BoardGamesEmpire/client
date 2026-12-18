import 'dart:async';

import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// One read a [FakePrivacyPolicyRemote] was asked for, and the answer the test
/// completes by hand.
class FakePrivacyPolicyRead {
  FakePrivacyPolicyRead({
    required this.endpoint,
    required this.lang,
    required this.acceptLanguage,
  });

  final String endpoint;
  final String? lang;
  final String? acceptLanguage;
  final Completer<PrivacyPolicy> answer = Completer<PrivacyPolicy>();
}

/// A [PrivacyPolicyRemoteDataSource] whose answers a test completes by hand.
class FakePrivacyPolicyRemote implements PrivacyPolicyRemoteDataSource {
  final List<FakePrivacyPolicyRead> reads = [];

  FakePrivacyPolicyRead get last => reads.last;

  @override
  Future<PrivacyPolicy> fetchPrivacyPolicy({
    required String endpoint,
    String? lang,
    String? acceptLanguage,
  }) {
    final read = FakePrivacyPolicyRead(
      endpoint: endpoint,
      lang: lang,
      acceptLanguage: acceptLanguage,
    );
    reads.add(read);
    return read.answer.future;
  }
}

/// A policy as the server serves it.
PrivacyPolicy policyFixture({
  String language = 'en',
  String markdown = '# Our policy\n\nWe keep your account details.',
  DateTime? updatedAt,
  PrivacyPolicySource source = PrivacyPolicySource.standard,
  List<String> availableLanguages = const ['en'],
}) => PrivacyPolicy(
  language: language,
  markdown: markdown,
  updatedAt: updatedAt ?? DateTime.utc(2026, 11, 18),
  source: source,
  availableLanguages: availableLanguages,
);
