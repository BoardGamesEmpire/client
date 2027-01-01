/// The levels a server's logs are followed by, lowest first (#1527). Each
/// one's name is the server's name for it.
enum ServerLogLevel { trace, debug, info, warn, error, fatal }

/// The live topic of the records at [level]. A follower of one level hears
/// that level alone.
String serverLogTopic(ServerLogLevel level) => 'server:logs:${level.name}';
