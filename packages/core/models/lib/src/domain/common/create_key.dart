/// The key a create was sent with, and who sent it. Keys are unique per
/// creator only, so neither says anything alone (#599).
///
/// The key is the id the creating device gave its local copy, so a server
/// copy that carries it names the local one it was made from.
typedef CreateKey = ({String clientRequestId, String createdById});
