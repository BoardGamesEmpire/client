import 'dart:async';

import 'package:analytics/analytics.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:events/src/bloc/create_event_event.dart';
import 'package:events/src/bloc/create_event_state.dart';
import 'package:events/src/create/parked_event_create.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:interfaces/repositories.dart';
import 'package:interfaces/sync.dart';
import 'package:network_interface/network_interface.dart';
import 'package:observability/observability.dart';

/// Drives the event create form (#499): the local write, then one send of it
/// straight away, as the household create does.
///
/// 1. [EventRepository.create] writes the local-only event and queues its
///    `CreateEventOperation`, in one transaction. A draft it refuses, or a
///    fault, is [CreateEventFailure], and nothing was written.
/// 2. The op as queued goes out once through [SyncOperationSender.deliver],
///    the one delivery path the queue drain takes too. It claims the entry
///    first, so this send and a drain can't both deliver it, and keys the
///    create by the op's `localId`, so a send whose answer is lost cannot
///    become a second event on the retry.
///    - delivered → the cache holds the server's event and the op is closed
///      → [CreateEventSuccess] with [CreateEventSync.synced], under the
///      server's id.
///    - parked → the server refused it as it stands → [CreateEventRefused],
///      naming the invitee its 404 names, or carrying the limit that refused
///      it. The form stays open. A 403 for a create in a household also reads
///      the user's households again ([_onRefresh]): their role there may
///      have changed on another device, and the form offers only households
///      the cache says they may create in.
///    - anything else → the event stays queued, and the create still
///      succeeded locally → [CreateEventSuccess] with
///      [CreateEventSync.queued], under the local id. What became of the
///      queue entry is the sender's to record, and the drain's to retry.
///
/// A delivery that throws means the claim itself failed and nothing was
/// sent, which also leaves the event queued.
///
/// Only this first send's refusal reaches the form. A create the drain sends
/// later, and the server refuses then, is parked for the sync queue's own
/// surface (#190).
///
/// ## A refusal and the next submit
///
/// A refused create stays parked with its local-only event, so the bloc
/// keeps its queue entry and local id. The next submit, with the invitee
/// taken off say, has the repository put the new draft in its place
/// ([EventRepository.replaceQueuedCreate]), under a new local id:
///
/// - replaced → the submit goes on as any other. Another refusal keeps the
///   new create in place of the old. A parked create discarded from the sync
///   queue's surface since (#190) is replaced all the same.
/// - it stands → it was sent, tried again or changed from somewhere else
///   since, such as another tab → [CreateEventSuccess] under the id its event
///   has now, queued or synced as the event is still local-only or not.
///   Nothing new is created.
/// - throws → [CreateEventFailure]. The parked create and its event are as
///   they were, so the bloc keeps them, and the next submit tries again.
///
/// [CreateEventFailureCleared] keeps the parked create too: the screen sends
/// it on every edit, and an edit is what a refusal asks for before the next
/// submit.
///
/// A form opened on a create that was already parked (`reopened`, #590)
/// starts out keeping it, so its first submit does all of the above.
class CreateEventBloc extends Bloc<CreateEventEvent, CreateEventState> {
  CreateEventBloc({
    required this._repository,
    required this._sender,
    required this._analytics,
    this._onRefresh,
    ParkedEventCreate? reopened,
    BgeLogger? logger,
  }) : _logger = logger ?? BgeLogger('bge.events.create'),
       _parked = reopened == null
           ? null
           : (syncQueueId: reopened.syncQueueId, localId: reopened.localId),
       _counted = reopened?.counted ?? false,
       super(const CreateEventInitial()) {
    on<CreateEventSubmitted>(_onSubmitted, transformer: droppable());
    on<CreateEventFailureCleared>(_onFailureCleared);
  }

  final EventRepository _repository;
  final SyncOperationSender _sender;
  final AnalyticsRecorder _analytics;

  /// Reads the user's households again. Started, never awaited, after a
  /// 403 for a create in a household.
  final Future<void> Function()? _onRefresh;
  final BgeLogger _logger;

  /// The queue entry and local id of the parked create, the one a send left
  /// or the one the form was opened on, until a submit discards it.
  ({String syncQueueId, String localId})? _parked;

  /// Whether the event this form makes was counted (#976) before the form was
  /// opened on it: see [ParkedEventCreate.counted].
  final bool _counted;

  /// Takes a refusal or a failure down once the user edits the form. A
  /// stray event can't wipe a submit in flight or a success, and the parked
  /// create stays kept.
  void _onFailureCleared(
    CreateEventFailureCleared event,
    Emitter<CreateEventState> emit,
  ) {
    if (state case CreateEventRefused() || CreateEventFailure()) {
      emit(const CreateEventInitial());
    }
  }

  Future<void> _onSubmitted(
    CreateEventSubmitted event,
    Emitter<CreateEventState> emit,
  ) async {
    emit(const CreateEventSubmitting());

    final parked = _parked;
    final QueuedEventCreate created;
    try {
      if (parked == null) {
        created = await _repository.create(event.draft);
      } else {
        final replacement = await _repository.replaceQueuedCreate(
          syncQueueId: parked.syncQueueId,
          localId: parked.localId,
          draft: event.draft,
          counted: _counted,
        );
        _parked = null;
        switch (replacement) {
          case EventCreateStands(:final eventId, :final synced):
            _logger.info(
              'The refused event create was sent or changed elsewhere since; '
              'nothing new created',
            );
            emit(
              CreateEventSuccess(
                eventId: eventId,
                sync: synced ? CreateEventSync.synced : CreateEventSync.queued,
                earlierStands: true,
              ),
            );
            return;
          case EventCreateReplaced(created: final replaced):
            created = replaced;
        }
      }
    } on Object catch (error, stackTrace) {
      _logger.error(
        parked == null
            ? 'Local event create failed'
            : 'Could not replace the refused event create; kept for the next '
                  'submit',
        error: error,
        stackTrace: stackTrace,
      );
      emit(const CreateEventFailure());
      return;
    }

    // From here the event is written and queued, so every outcome below but
    // a refusal is a success; only `sync` varies.
    final localId = created.event.id;
    final queued = CreateEventSuccess(
      eventId: localId,
      sync: CreateEventSync.queued,
    );

    // The op exactly as the repository queued it, so this send carries what
    // a drain's retry would.
    final delivery = await _sender.sendNow(
      created.syncQueueId,
      created.operation,
      onClaimFailed: (error, stackTrace) => _logger.error(
        'Could not claim the queued event create; left queued',
        error: error,
        stackTrace: stackTrace,
      ),
    );

    // Not a refused one (#976): the form keeps it to be corrected and sent
    // again, which would count it twice. Nor one that takes the place of a
    // create counted when it was first queued (#590).
    if (delivery is! SyncParked && !_counted) {
      _analytics.record(
        () => EventCreated(
          type: created.event.type,
          schedulingMode: created.event.schedulingMode,
        ),
      );
    }

    switch (delivery) {
      case SyncDelivered(:final eventId):
        emit(
          CreateEventSuccess(
            eventId: eventId ?? localId,
            sync: CreateEventSync.synced,
          ),
        );
      case SyncParked(:final error):
        _parked = (syncQueueId: created.syncQueueId, localId: localId);
        if (error case EventCreateRefusedException(statusCode: 403)
            when created.operation.draft.householdId != null) {
          _refresh();
        }
        emit(
          CreateEventRefused(
            statusCode: error is RemoteFailure ? error.statusCode : null,
            // The draft as the op carries it: what the server judged.
            inviteeId: error is EventCreateRefusedException
                ? error.refusedInvitee(created.operation.draft.inviteUserIds)
                : null,
            quota: quotaRefusalOf(error),
          ),
        );
      case SyncNotClaimed() || SyncFailed():
        emit(queued);
    }
  }

  void _refresh() {
    final onRefresh = _onRefresh;
    if (onRefresh == null) return;
    unawaited(_runRefresh(onRefresh));
  }

  Future<void> _runRefresh(Future<void> Function() onRefresh) async {
    try {
      await onRefresh();
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Household refresh after a refused event create failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
