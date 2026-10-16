# Folio

Folio is a personal investment ledger. It opens Portfolio Performance files (XStream XML and the protobuf binary, including ZIP containers), shows accounts, securities, holdings, and transactions, and computes a true time-weighted rate of return and an internal rate of return in the base currency using European Central Bank reference rates. One Flutter codebase targets Linux, Windows, macOS, web, Android, and iOS.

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

The app opens a bundled performance snapshot on first launch. Use **Samples** to load the other fixtures, including a small broker CSV. **Open** imports an `.xml` or `.portfolio` file. **Record** adds a deposit, withdrawal, dividend, buy, sell, security, or account. **More** imports a CSV, exports Portfolio Performance XML or a zipped protobuf, refreshes quotes from Yahoo Finance and then Stooq, and merges the latest ECB daily rates. The ledger is stored locally with `shared_preferences` (the browser’s local storage on web). The ECB history in `assets/ecb/eurofxref.csv` is loaded on startup and is not copied into that snapshot.

CSV columns are `Date,Type,Ticker,ISIN,Shares,Amount,Currency,Fees,Taxes,Note`. German headers (`Datum`, `Typ`, `Stück`, `Betrag`, `Währung`, `Gebühren`, `Steuern`) work too. Amounts are the cash that moved. Fees and taxes are stored on the transaction and are not added on top.

## Layout

- `packages/folio_core` is pure Dart: the domain model, file importer, ledger edits, and performance math. It does not depend on Flutter.
- `lib/` is the Flutter interface: Riverpod for session state, `shared_preferences` for the last opened ledger.
- `assets/samples` holds Portfolio Performance fixtures used by the tests and the Samples menu, plus `broker.csv`.
- `assets/ecb/eurofxref.csv` is the ECB euro foreign-exchange history used for combined totals.
- `docs/ROADMAP.md` is the parity plan.

## What the numbers mean

Cash follows Portfolio Performance’s sign convention. Deposits, dividends, interest, sales, and refunds increase the balance. Purchases, fees, taxes, and withdrawals decrease it. Folio includes every transaction dated on or before the reporting day.

Holdings sum shares across portfolios. Cost is a moving average of the cash paid, reduced in proportion when shares are sold. Cost is omitted when a trade’s currency is not the security’s currency. Realized gains use FIFO (oldest lots first) and, beside that, the moving average. A same-day transfer between portfolios moves the lots. Foreign-currency trades are left out of the gain report.

Time-weighted return treats deposits, withdrawals, and deliveries of shares as external flows. Buys, sells, dividends, interest, fees, and taxes stay inside the portfolio. A same-day transfer between two accounts of the same currency and amount is internal. The overview’s primary series converts every currency into the base currency with ECB rates (units of foreign currency per euro; weekends keep the previous observation). Each original currency is still shown on its own.

Volatility is the sample standard deviation of daily returns, multiplied by the square root of 365. Semi-volatility uses only the negative days.

Encrypted Portfolio Performance files (the `PORTFOLIO` signature) are rejected with an error. **More → Export XML** and **Export protobuf** write a file Folio can read back. The protobuf export is a ZIP containing `data.portfolio`. Encryption is not written. The XML is a semantic round trip, not a byte-identical copy of the original XStream document.
