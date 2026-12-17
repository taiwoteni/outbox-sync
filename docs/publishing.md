# Publishing to pub.dev

Two packages are published: `packages/outbox_sync_protocol/` and `packages/outbox_sync/`. The protocol package goes first, because `outbox_sync` depends on it. The workspace root, the server, the bench and the example app are not published (`publish_to: none`).

Both packages share one version and one tag, `vX.Y.Z`.

## Every release

1. Move the entries under `Unreleased` in the repo `CHANGELOG.md` to the new version, and write the lines that matter to users in each package's `CHANGELOG.md` (those are shown on pub.dev).
2. Set `version:` in both packages' `pubspec.yaml`, and the constraint `outbox_sync` has on `outbox_sync_protocol`. Follow semantic versioning: before 1.0.0, a breaking change bumps the minor version.
3. Run the dry run and read every warning:

   ```sh
   make publish-check
   ```

   Each package must end with "Package has 0 warnings." CI runs the same check on every push.
4. Commit, tag `vX.Y.Z`, push, and wait for CI to pass on the tag.
5. Publish, from that clean checkout:

   ```sh
   make publish
   ```

   It publishes the protocol package, then `outbox_sync`, in one container with the pinned SDK, and asks before each one. Publishing can't be undone: a version can be retracted within 7 days, but never deleted or replaced.
6. Check both pages on pub.dev: the score, the README, and the Example tab.

## Signing in from the container

The first publish asks you to sign in with Google. Open the link it prints and allow access. Your browser is then sent to `http://localhost:<port>/?code=…` and shows an error: that address is inside the container, not on your machine. Copy the whole address from the browser's address bar, and in a second terminal run:

```sh
docker exec outbox-sync-publish curl -s '<the address you copied>'
```

The publish carries on. The sign-in lives only in that container, which is removed when the command ends, so nothing is left on your machine.

## Publishing from CI instead (optional)

Once both packages exist, pub.dev can accept releases from GitHub Actions with no stored secret, through OIDC. On each package's admin page, enable automated publishing for this repository with the tag pattern `v{{version}}`, then add a workflow that runs `dart pub publish --force` for both packages on tag pushes.
