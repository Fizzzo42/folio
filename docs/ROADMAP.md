# Folio roadmap

Folio aims at a personal-use ledger that can open a Portfolio Performance file and answer the same everyday questions: what is held, what happened, and what the return was. Parity here means the same results for the same inputs, reimplemented in Dart. It does not mean copying the Eclipse RCP application.

Shipped work is marked. Later phases stay out of the product until they can be tested against the original fixtures.

## Shipped

### Phase 1 — File and domain

- Client, securities, prices, accounts, portfolios, transactions, units, taxonomies, classifications, assignments, watchlists, bookmarks, and investment plans.
- XStream XML, including id references and relative XPath references. Portfolios and accounts that exist only inside a cross entry are recovered. Account-transaction stubs are resolved rather than dropped.
- Protobuf binary (`PPPBV1`), raw or inside a ZIP (`data.portfolio`). Zipped XML (`data.xml`) is read as well.
- Historical scale upgrades for file versions before the current money (2 dp), share (8 dp), and quote (8 dp) scales. A shared price object is scaled once.
- Versions before 29 are forced to EUR, matching the original upgrade.
- Password-protected files open and save. The wrapping is Portfolio Performance’s: a `PORTFOLIO` signature, PBKDF2-HMAC-SHA1 (65536 rounds), and AES-CBC. AES-128 and AES-256 both open. Saving uses AES-256 around an XML payload. The password is not stored.
- Dashboards, custom attribute types, and saved configuration sets are imported. The structure page draws each dashboard as a live grid. TTWROR, IRR, absolute change, delta, drawdown, volatility, and the calculation widget use the reporting-period code on the widget or the dashboard (`L1Y0`, `T1`, `D5`). The window is measured from the ledger’s last valuation. Percent, amount, quote, share, and boolean attribute values are formatted from the converter. A typed XML value (`double`, `long`) is kept through export.

### Phase 2 — Figures

- Account balances and signed holdings.
- Moving-average cost in the security currency, and market value from shares times the quote on or before the reporting day. A day before the first historic quote uses that first quote.
- Dividend totals, gross of tax and fees on a credit.
- True time-weighted rate of return, annualized return, and maximum drawdown. The window runs from the day before the first event through the last event. External flows are deposits, removals, and inbound or outbound deliveries. A transfer between two accounts in the same ledger is not an external flow. The first day of a window is a valuation, so a transaction on that day is not a flow.
- Internal rate of return by Newton iteration on the same external-flow series.
- Client performance snapshot categories for a half-open interval: initial value, unrealized and realized capital gains, earnings, fees, taxes, transfers, currency gains on foreign cash, and final value. Capital gains value the position at the start of the interval, then match sales to those lots using gross proceeds. The 2 January to 14 January 2015 fixture matches Portfolio Performance to the cent, including unrealized 21.35 and realized 4.69. Those published categories sum to 285,431, one cent under the final value of 285,432. That is the split Portfolio Performance prints. `categoryResidual` is that gap. No category is adjusted to force the sum.
- Per-currency series, plus a combined series that converts cash and holdings into the base currency with ECB euro reference rates. A missing rate is named and left out. The bundled history runs from 1999-01-04. A daily file can be merged from the ECB site.
- Activity list that pairs a buy or sell’s cash leg and share leg into one row.
- FIFO and moving-average realized gains. A sale consumes the oldest lots. A same-day portfolio transfer moves lots. The sale’s tax and fee stay on that realized row. A trade in another currency uses the gross-value unit’s rate, or the ECB rate when a rate table is supplied.
- Volatility and semi-volatility as the deviation of log returns, excluding weekends and the default exchange holidays (New Year, Good Friday, Easter Monday, Labour Day, and 24–26 December). Drawdown starts on the first non-zero valuation. Drawdown duration, the last day’s delta, and absolute change after external flows. The DELTA widget is the closing total minus invested capital, which starts at the opening valuation and then follows external flows. The volatility fixture matches the held-shares figure 0.141568791460, the client figure 0.200599730118 and the Basf figure 0.200573810778 through 31 January 2015, the rebought figure 0.202942041440 through 20 February 2015, and the Sap quote benchmark 0.193062749491 (quotes end 31 December 2014). A single-security series keeps that security’s buys, sells, deliveries, dividends, and fees, and drops account taxes. A date before the first exchange-rate observation uses that first rate. Exchange rates into the euro use the inverse at 10 decimal places, half-down, and the product is rounded half-down to the cent.
- Reporting periods: last years and months (`L1Y0`), calendar days (`D5`), trading days (`T1`), the previous calendar year (`Z`), year to date (`X`), and an explicit range (`F2014-01-31_2014-07-31`). The window is measured from the ledger’s last valuation.
- The missing-quote Basf record (delivery on 2 January 2014, first historic quote on 3 December) matches the published security figures: 100 shares, market value 7,288.00, cost 7,748.00, delta −460.00, TTWROR −0.05937016004130102, drawdown 0.010454854039375412 over 336 days, volatility 0.010509889956936377, and semi-volatility 0.01048769375484861. IRR is −0.064326, inside the published ±0.0001 band around −0.0643.
- Market-value chart beside the return chart.

### Phase 3 — Interface

- Overview with cash, holdings, return, IRR, dividends, the return chart, and previews.
- Holdings, filterable activity, accounts, securities search, and a quote chart for a security.
- Classifications, watchlists, bookmarks, and investment plans, including on a narrow layout.
- Samples menu, open-file import, and local persistence of the working ledger. Exchange rates are loaded from the bundled CSV and are not stored in the session snapshot.
- Recording a deposit, withdrawal, dividend, buy, sell, security, or account. A sale cannot exceed the shares in that portfolio. A buy requires the account currency to match the security.
- More menu: CSV import, XML export, protobuf export (ZIP with `data.portfolio`), quote refresh, and an ECB daily-rate merge. Structure can book due investment plans.
- Quote refresh tries Yahoo Finance chart JSON, then Stooq daily CSV, then CoinGecko’s public market chart for BTC and ETH. Finnhub candles and Alpha Vantage daily prices run when a key is saved under **More → Quote source keys**. The keys stay in local preferences and are not written into the portfolio file. Live calls can fail when a source refuses the network; the ledger stays as it was.
- Broker CSV with English or German headers, Portfolio Performance’s account-transaction export (comma or semicolon, including `Datum;Typ;Wert` and German decimals), a Trade Republic transaction export, and an XTB cash-operations export (8 or 10 columns). A buy’s cash amount includes the fee; a sale’s cash amount is the proceeds after the fee; an inpayment fee is its own fee transaction. XTB internal transfers that cancel are left out, a free-funds interest tax is folded into the interest, and a CFD close or swap is cash only. The currency is the `EUR_` prefix of the file name, or the ledger currency. A sample statement is in the Samples menu.
- Portfolio Performance’s securities, portfolio-transaction, and historical-quote CSV files. English and German headers are recognized. A file with no header uses that extractor’s column order. An existing security is matched by ISIN, then by the ticker before the first dot (`SAP` matches `SAP.DE`), then by WKN, then by name. A new security with a ticker uses the Yahoo feed. A ticker-only or ISIN-only row is named `Imported security: …`. A delivery has no cash leg. A transfer writes an outbound and an inbound booking and ignores fees and taxes. A buy or sell in another currency stores the gross-value unit: a quoted gross is kept when the rate fits, otherwise the forex amount is the gross divided by the rate, half-even; a rate without a gross is applied to the gross and then inverted, half-down, to 10 decimals. A negative value with no type is a buy. Historical quotes land on one security named Historical Quotes.
- Comdirect, Trade Republic, Scalable Capital, ING, DKB, Consorsbank, flatex, Commerzbank, Deutsche Bank, Postbank, onvista, Baader Bank, DAB, and GENO Broker statements. **More → Import statement** reads a PDF with a text layer (FlateDecode streams) or the extracted text, in UTF-8 or Latin-1. Each broker’s first purchase fixture, and the first sale and dividend fixture, books the same ISIN, shares, settlement, fees, and taxes. Postbank’s first purchase and onvista’s first sale book both trades in the file. A sale can be imported before the shares are held. A Scalable Capital account statement books the interest credit. Comdirect trade dates use the Geschäftstag. Commerzbank’s letter-spaced PDFBox text is collapsed before it is read. A Commerzbank tax voucher books the withheld tax, with the shares, on the security. A Trade Republic tax statement books the refund, with the holding when the statement names one. A Trade Republic account statement books accepted pay-ins and leaves the trades and dividends for their own documents. A Consorsbank inbound or outbound transfer books a delivery at zero cash. An onvista name-registration fee books the fee on the security.
- Investment-plan preview and booking. A purchase uses the quote on that date. Rows without a quote, or with a currency mismatch, are shown and not written.

### Phase 4 — Proof

- Unit tests for the importer, scale upgrades, reference resolution, protobuf parity, TTWROR, IRR, moving-average cost, the sell guard, ECB conversion, FIFO, volatility, quote parsers, CSV import, plan booking, and XML and protobuf round trips (including a zipped protobuf).
- Widget tests for the sample balance, holdings, quote dialog, a recorded deposit, the protobuf sample, classifications on a narrow window, the dashboard and attribute list, and the sample broker CSV.
- Web and Linux release builds.
- XML and protobuf writers. The round trip preserves balances, holdings, the sample dividend, dashboards, and attribute types. It is a semantic match, not a byte-identical XStream document. Encrypted files round-trip, and files written by Java’s AES-128 and AES-256 paths open with the same password.

## Still open

- Broker PDF import covers purchases, sales, and dividends for the brokers above, plus a Scalable Capital interest credit, a Commerzbank sale-tax voucher, Trade Republic tax refunds, the first Trade Republic account statement’s pay-ins, Consorsbank share transfers, and an onvista registration fee. Other brokers, the later Trade Republic account-statement layouts, cash transfers between accounts, and scanned PDFs are not read. CSV dialects beyond the Folio header, the Portfolio Performance account-transaction, securities, portfolio-transaction, and historical-quote files, the Trade Republic transaction export, and the XTB cash-operations export are not read. Custom security-attribute columns are not read.
- Quote feeds beyond Yahoo, Stooq, CoinGecko (BTC and ETH), Finnhub, and Alpha Vantage.
- Windows, macOS, and iOS release builds on a machine with those SDKs. GitHub Actions workflows in `.github/workflows/native.yml` build them. An Android release APK builds in this environment. The Android emulator in this environment has not reached a booted system.
