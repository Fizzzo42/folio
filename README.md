# Folio

A personal investment ledger: a modern rewrite of Portfolio Performance. Open a Portfolio Performance file and see what you hold.

**Live:** https://folio.coolsolutions.ch · Part of the AI projects on [CoolSolutions.ch](https://coolsolutions.ch) · This repository is the source of truth.

## Setup & Secrets

No secrets, environment variables or databases are needed. The only Worker binding is `ASSETS` (Static Assets). Deploying needs a Cloudflare account (`npx wrangler login`).

Optional quote-provider API keys (Twelve Data, EOD Historical Data, Finnhub, Alpha Vantage, Quandl, Leeway) are typed into the app under **More → Quote source keys** and stay on the device. None belong in this repository.

## Build & deploy

Flutter 3.35 or newer (developed with 3.35.7).

```bash
flutter pub get
flutter test
flutter build web
npx wrangler deploy
```

## Project notes

Folio is a personal investment ledger. It opens Portfolio Performance files (XStream XML and the protobuf binary, including ZIP containers), shows accounts, securities, holdings, and transactions, and computes a true time-weighted rate of return and an internal rate of return in the base currency using European Central Bank reference rates. One Flutter codebase targets Linux, Windows, macOS, web, Android, and iOS.

Folio is not Portfolio Performance and is not affiliated with it. The calculations follow the published definitions (half-open time-weighted linking, Newton IRR, moving-average cost). See `NOTICE` for the license of the bundled sample files.

### Run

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

Windows, macOS, and iOS builds need those SDKs. `.github/workflows/native.yml` builds them on GitHub-hosted runners. `flutter build apk` produces `build/app/outputs/flutter-apk/app-release.apk`.

Home shows the portfolio value, the chart, and holdings. Activity is the second tab. Insights holds reports, and More holds accounts, securities, prices, and structure. The look is described in `docs/DESIGN.md`. The web build is installable. The first launch asks whether to try a bundled performance snapshot, start an empty portfolio, or import a file. A ledger already saved on the device opens directly. Use **Samples** to load the other fixtures, including a small broker CSV. **Open** imports an `.xml` or `.portfolio` file, and asks for a password when the file is encrypted. **Record** adds a deposit, withdrawal, cash transfer, dividend, buy, sell, security, or account. **More** imports a CSV (Folio, a Portfolio Performance account-transaction, securities, portfolio-transaction, or historical-quote file, a Trade Republic transaction export, or an XTB cash-operations export, and a Portfolio Performance CSV preset such as comdirect Musterdepot, Finpension, a headerless Consorsbank watchlist, or Targobank bank transactions) or a purchase, sale, dividend, tax, fee, transfer, or account statement from comdirect, Trade Republic, Scalable Capital, ING, DKB, Consorsbank, flatex, Commerzbank, Deutsche Bank, Postbank, onvista, Baader Bank, DAB, GENO Broker, Tradegate, including an account-statement deposit or withdrawal, a Revolut trade confirmation, or Swissquote, Yuh, and PostFinance, and UBS, and neon, and a DEGIRO deposit, dividend note, or transaction overview, and a Saxo trade-details purchase or cash-transfer slip, including a foreign-currency dividend from Trade Republic, Tradegate, or Swissquote (PDF or the extracted text), exports Portfolio Performance XML, a zipped protobuf, or an AES-256 file, refreshes quotes from Kraken, Binance, Eurostat HICP, an HTML price table, Twelve Data, or EOD Historical Data when that is the security’s feed, then Yahoo Finance, then Stooq, then CoinGecko for BTC and ETH. A slash ticker is also asked of Kraken, and a USDT, USDC, or BUSD ticker of Binance. Twelve Data, EOD Historical Data, Finnhub, Alpha Vantage, Quandl, and Leeway run when a key is saved under **More → Quote source keys**. Quandl uses the security’s QUANDLCODE property. It also merges the latest ECB daily rates. Structure draws the saved dashboards as a live grid and formats custom attributes with their converters. **Assets** is the statement of assets, **Allocation** is the taxonomy pie and rebalancing table, **Payments** is the earnings calendar, **Trades** lists realized gain on each closed sale and outbound delivery, and **Prices** edits historic quotes. The ledger is stored locally with `shared_preferences` (the browser’s local storage on web). The ECB history in `assets/ecb/eurofxref.csv` is loaded on startup and is not copied into that snapshot.

CSV columns are `Date,Type,Ticker,ISIN,Shares,Amount,Currency,Fees,Taxes,Note`. German headers (`Datum`, `Typ`, `Stück`, `Betrag`, `Währung`, `Gebühren`, `Steuern`) work too. Amounts are the cash that moved. Fees and taxes are stored on the transaction and are not added on top.

### Layout

- `packages/folio_core` is pure Dart: the domain model, file importer, ledger edits, and performance math. It does not depend on Flutter.
- `lib/` is the Flutter interface: Riverpod for session state, `shared_preferences` for the last opened ledger.
- `assets/samples` holds Portfolio Performance fixtures used by the tests and the Samples menu, plus `broker.csv`.
- `assets/ecb/eurofxref.csv` is the ECB euro foreign-exchange history used for combined totals.
- `docs/ROADMAP.md` is the parity plan.

### What the numbers mean

Cash follows Portfolio Performance’s sign convention. Deposits, dividends, interest, sales, and refunds increase the balance. Purchases, fees, taxes, and withdrawals decrease it. Folio includes every transaction dated on or before the reporting day.

Holdings sum shares across portfolios. Cost is a moving average of the cash paid, reduced in proportion when shares are sold. Realized gains use FIFO (oldest lots first) and, beside that, the moving average. A same-day transfer between portfolios moves the lots. A sale’s tax and fee stay on that realized row. A trade in another currency is converted with the rate recorded on the trade, or with the ECB rate.

Time-weighted return treats deposits, withdrawals, and deliveries of shares as external flows. Buys, sells, dividends, interest, fees, and taxes stay inside the portfolio. A same-day transfer between two accounts of the same currency and amount is internal. The overview’s primary series converts every currency into the base currency with ECB rates (units of foreign currency per euro; weekends keep the previous observation). A conversion into the euro inverts that rate at 10 decimal places, half-down, and rounds the product half-down to the cent. Each original currency is still shown on its own.

Volatility is the standard deviation of log daily returns, on days the default exchange calendar is open. The sample factor is count / (count − 1), and the figure is not annualized. Semi-volatility uses that same mean and only the days below it. Maximum drawdown starts on the first day with a non-zero valuation. Its duration is the longest calendar stretch since a previous peak. A date before a security’s first historic quote uses that quote.

Opening a password-protected file asks for the password and does not store it. **More → Export encrypted** writes AES-256 in Portfolio Performance’s format. **Export XML** and **Export protobuf** stay unencrypted. The protobuf export is a ZIP containing `data.portfolio`. The XML is a semantic round trip, not a byte-identical copy of the original XStream document.

## Testing & CI

```bash
flutter analyze --no-fatal-infos
flutter test
npm ci && npx playwright install chromium
npm test   # everything, including the web build and browser smoke test
```

GitHub Actions (`.github/workflows/ci.yml`) runs these checks on every push to `main` and every pull request. No secrets are needed. Dependabot (`.github/dependabot.yml`) checks for updates monthly, groups minor and patch updates into one PR and keeps major updates separate.
