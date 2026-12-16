# Publishing to pub.dev

The package in `packages/outbox_sync/` is what gets published. The workspace root, the
server and the example app are not (`publish_to: none`).

## Before the first release

- [ ] The name in `packages/outbox_sync/pubspec.yaml` is free: `https://pub.dev/packages/<name>` shows "not found".
- [ ] `description` is 60 to 180 characters and says what the package does, not how.
- [ ] `repository` and `issue_tracker` point at this repo.
- [ ] Up to five `topics`, lowercase, from words people search for.
- [ ] The package `README.md` opens with what it does, then install and a short example that compiles.
- [ ] Every public API has a doc comment (`dart doc` shows no "undocumented" warnings you care about).
- [ ] The package `LICENSE` matches the repo's.
- [ ] The example app in `example/` runs and shows the package doing its main job.

## Every release

1. Move the entries under `Unreleased` in the repo `CHANGELOG.md` to the new version, and add the
   same lines to `packages/outbox_sync/CHANGELOG.md` (that one is shown on pub.dev).
2. Set `version:` in `packages/outbox_sync/pubspec.yaml`. Follow semantic versioning: before
   1.0.0, a breaking change bumps the minor version.
3. Run the dry run and read every warning:

   ```sh
   make publish-check
   ```

   It must end with "Package has 0 warnings." CI runs the same check on every push.
4. Commit, tag `vX.Y.Z`, push, and wait for CI to pass on the tag.
5. Publish from a clean checkout of the tag:

   ```sh
   cd packages/outbox_sync && dart pub publish
   ```

   The first publish asks you to sign in to pub.dev in a browser. Publishing can't be undone:
   a version can be retracted within 7 days, but never deleted or replaced.
6. Once it's live, check the package's pub.dev page: the score, the README rendering and the
   example tab.

## Publishing from CI instead (optional)

pub.dev can accept releases from GitHub Actions with no stored secret, through OIDC. On the
package's admin page, enable automated publishing for this repository and a tag pattern such as
`v{{version}}`, then add a workflow that runs `dart pub publish --force` on tag pushes. Keep the
manual route above until the first release is out.
