/// What a [WebPageProbe] learned about an address.
enum WebPageAnswer {
  /// A web page came back.
  page,

  /// The server answered, but not with a web page.
  noPage,

  /// Nothing that says either way: no answer in time, a failed connection, a
  /// server that is failing for now, or one that asks who is there first.
  unknown,
}

/// Asks whether an address serves a web page, the way a browser would (#525).
///
/// A server may run without its web client. A link to one of its pages is then
/// dead in a browser, and only the address itself can say so: the discovery
/// document doesn't.
///
/// Implementations send no credentials: the answer has to be the one that
/// someone with nothing but the link would get.
abstract interface class WebPageProbe {
  /// Asks for [address] and reports what came back.
  ///
  /// Answers within a few seconds, with [WebPageAnswer.unknown] when the
  /// server hasn't by then. Never throws.
  Future<WebPageAnswer> ask(Uri address);
}
