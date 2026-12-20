# Annotation migration golden

The same saved entries go through two id-space updates in Flutter and
CouncilCore. This covers a skipped release, an unmatched passage, a bookmark
whose destination is already bookmarked, and running startup twice. Both apps
read the replacement passage and let their existing quote anchor adjust
UTF-16 offsets. The old user database is opened at schema version 2 before
upgrading. An old library copy with its own extra unit is replaced at the
id-space boundary even though its core version is unchanged.

The input is hand-written. Regenerate the output with:

```sh
flutter test test/unit_id_migrations_test.dart --dart-define=UPDATE_GOLDENS=true
flutter test test/unit_id_migrations_test.dart
swift test --package-path apple/CouncilCore --filter UnitIdMigrationsTests
```
