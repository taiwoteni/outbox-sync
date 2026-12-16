# outbox_sync_protocol

The wire format shared by [outbox_sync](https://pub.dev/packages/outbox_sync) and its reference server: plain Dart types with JSON codecs, and no dependencies.

You need this package directly only to write your own server or transport. Apps use `outbox_sync`.

## The protocol

- **Push.** The client sends its queued `Mutation`s in the order they were made. Each one carries the record version it builds on (`baseVersion`), or the id of the earlier mutation it follows (`follows`). The server applies a mutation only if the record is still at that version. It answers each one with `Applied`, `Duplicate` (already applied under the same id; here is the version it produced) or `Conflict` (with the server's current record).
- **Pull.** The client asks for the records changed after its cursor. The server returns them a page at a time, oldest change first, with the cursor for the next page. Versions come from one global sequence on the server, so the cursor is just the last version seen.
- **Resync.** If the cursor is older than the tombstones the server has pruned, the server answers `PullResponse.resync`. The client then pulls again from 0 and drops any synced record the full pull doesn't return.

Device clocks are never part of the protocol.

```dart
import 'package:outbox_sync_protocol/outbox_sync_protocol.dart';

final request = PushRequest([
  Mutation(
    id: '8d3c…',               // made by the client, unique per edit
    collection: 'tasks',
    recordId: 'a',
    kind: MutationKind.put,
    patch: {'done': true},
    baseVersion: 41,
  ),
]);
final json = request.toJson(); // send it; decode the answer with PushResponse.fromJson
```

The source, the reference server and the decision records are in the [repository](https://github.com/taiwoteni/outbox-sync).
