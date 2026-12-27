import 'package:equatable/equatable.dart';
import 'package:models/domain.dart';
import 'package:network_interface/network_interface.dart';

/// Where the read of the first page stands (#1441).
enum MessagesStatus { loading, loaded, loadFailed }

/// The user's event chats, the one with the latest message first (#1441).
final class MessagesState extends Equatable {
  const MessagesState({
    this.status = MessagesStatus.loading,
    this.chats = const [],
    this.hasMore = false,
    this.includeArchived = false,
    this.refreshing = false,
    this.loadingMore = false,
    this.failure,
    this.refreshFailed = false,
    this.moreFailed = false,
  });

  final MessagesStatus status;

  /// The rows held, each event once.
  final List<ChatListEntry> chats;

  /// Whether the server has a page after the rows asked for.
  final bool hasMore;

  /// Whether the chats of archived events are listed too.
  final bool includeArchived;

  /// Whether the rows are being read again.
  final bool refreshing;

  /// Whether the next page is being read.
  final bool loadingMore;

  /// Why page 1 couldn't be read, while [status] is
  /// [MessagesStatus.loadFailed]; null otherwise.
  final EventChatException? failure;

  /// Whether the last read over the rows failed. They stay, and may be out of
  /// date, until a read succeeds.
  final bool refreshFailed;

  /// Whether the last read of the next page failed. The rows stay.
  final bool moreFailed;

  /// A copy with the fields given. [failure] takes a function, so that a copy
  /// can set it to null.
  MessagesState copyWith({
    MessagesStatus? status,
    List<ChatListEntry>? chats,
    bool? hasMore,
    bool? includeArchived,
    bool? refreshing,
    bool? loadingMore,
    EventChatException? Function()? failure,
    bool? refreshFailed,
    bool? moreFailed,
  }) => MessagesState(
    status: status ?? this.status,
    chats: chats ?? this.chats,
    hasMore: hasMore ?? this.hasMore,
    includeArchived: includeArchived ?? this.includeArchived,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
    failure: failure == null ? this.failure : failure(),
    refreshFailed: refreshFailed ?? this.refreshFailed,
    moreFailed: moreFailed ?? this.moreFailed,
  );

  @override
  List<Object?> get props => [
    status,
    chats,
    hasMore,
    includeArchived,
    refreshing,
    loadingMore,
    failure,
    refreshFailed,
    moreFailed,
  ];
}
