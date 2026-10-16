# Folio

Folio is a personal investment ledger. It opens Portfolio Performance files (XStream XML and the protobuf binary, including ZIP containers), shows accounts, securities, holdings, and transactions, and computes a true time-weighted rate of return and an internal rate of return. One Flutter codebase targets Linux, Windows, macOS, web, Android, and iOS.

Folio is not Portfolio Performance and is not affiliated with it. The calculations follow the published definitions (half-open time-weighted linking, Newton IRR, moving-average cost). See `NOTICE` for the license of the bundled sample files.

## Run

Flutter 3.35 or newer is required. This checkout was developed with Flutter 3.35.7.

```bash
flutter pub get
flutter test
flutter run -d linux
flutter run -d chrome
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 43123
```

Release builds:

```bash
flutter build web
flutter build linux
flutter build windows
flutter build macos
flutter build apk
```

Windows, macOS, and iOS builds need those SDKs. Android and iOS projects are in the tree; this environment can compile web and Linux.

The app opens a bundled performance snapshot on first launch. Use **Samples** to load the other fixtures, **Open** to import an `.xml` or `.portfolio` file, and **Record** to add a deposit, withdrawal, dividend, buy, sell, security, or account. The ledger is stored locally with `shared_preferences` (the browser’s local storage on web).

## Layout

- `packages/folio_core` is pure Dart: the domain model, file importer, ledger edits, and performance math. It does not depend on Flutter.
- `lib/` is the Flutter interface: Riverpod for session state, `shared_preferences` for the last opened ledger.
- `assets/samples` holds unmodified Portfolio Performance fixtures used by the tests and the Samples menu.
- `docs/ROADMAP.md` is the parity plan.

## What the numbers mean

Cash follows Portfolio Performance’s sign convention. Deposits, dividends, interest, sales, and refunds increase the balance. Purchases, fees, taxes, and withdrawals decrease it. Folio includes every transaction dated on or before the reporting day.

Holdings sum shares across portfolios. Cost is a moving average of the cash paid, reduced in proportion when shares are sold. Cost is omitted when a trade’s currency is not the security’s currency, because Folio does not invent an exchange rate.

Time-weighted return treats deposits, withdrawals, and deliveries of shares as external flows. Buys, sells, dividends, interest, fees, and taxes stay inside the portfolio. A same-day transfer between two accounts of the same currency and amount is internal. Each currency is a separate series.

Encrypted Portfolio Performance files (the `PORTFOLIO` signature) are rejected with an error. Folio does not write Portfolio Performance XML or protobuf back out.
