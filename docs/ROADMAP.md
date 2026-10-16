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
- Encrypted files are detected and rejected. Password decryption is not implemented.
- Dashboards, custom attribute types, and saved configuration sets are imported. Attribute values on a security, account, portfolio, or plan are kept as strings. The structure page lists dashboard widgets and attribute definitions. It does not recompute each Portfolio Performance widget type; the overview already shows those measures.

### Phase 2 — Figures

- Account balances and signed holdings.
- Moving-average cost in the security currency, and market value from shares times the latest quote on or before the reporting day.
- Dividend totals, gross of tax and fees on a credit.
- True time-weighted rate of return, annualized return, and maximum drawdown. The window runs from the day before the first event through the last event.
- Internal rate of return by Newton iteration on the same external-flow series.
- Per-currency series, plus a combined series that converts cash and holdings into the base currency with ECB euro reference rates. A missing rate is named and left out. The bundled history runs from 1999-01-04. A daily file can be merged from the ECB site.
- Activity list that pairs a buy or sell’s cash leg and share leg into one row.
- FIFO and moving-average realized gains. A sale consumes the oldest lots. A same-day portfolio transfer moves lots. Trades whose currency is not the security currency are left out of the gain report.
- Volatility and semi-volatility (sample and downside deviation of daily returns, scaled by √365), drawdown duration, the last day’s delta, and absolute change after external flows.
- Market-value chart beside the return chart.

### Phase 3 — Interface

- Overview with cash, holdings, return, IRR, dividends, the return chart, and previews.
- Holdings, filterable activity, accounts, securities search, and a quote chart for a security.
- Classifications, watchlists, bookmarks, and investment plans, including on a narrow layout.
- Samples menu, open-file import, and local persistence of the working ledger. Exchange rates are loaded from the bundled CSV and are not stored in the session snapshot.
- Recording a deposit, withdrawal, dividend, buy, sell, security, or account. A sale cannot exceed the shares in that portfolio. A buy requires the account currency to match the security.
- More menu: CSV import, XML export, protobuf export (ZIP with `data.portfolio`), quote refresh, and an ECB daily-rate merge. Structure can book due investment plans.
- Quote refresh tries Yahoo Finance chart JSON, then Stooq daily CSV. Neither needs a key. Live calls can fail when the source refuses the network; the ledger stays as it was.
- Broker CSV with English or German headers. A sample statement is in the Samples menu.
- Investment-plan preview and booking. A purchase uses the quote on that date. Rows without a quote, or with a currency mismatch, are shown and not written.

### Phase 4 — Proof

- Unit tests for the importer, scale upgrades, reference resolution, protobuf parity, TTWROR, IRR, moving-average cost, the sell guard, ECB conversion, FIFO, volatility, quote parsers, CSV import, plan booking, and XML and protobuf round trips (including a zipped protobuf).
- Widget tests for the sample balance, holdings, quote dialog, a recorded deposit, the protobuf sample, classifications on a narrow window, the dashboard and attribute list, and the sample broker CSV.
- Web and Linux release builds.
- XML and protobuf writers. The round trip preserves balances, holdings, the sample dividend, dashboards, and attribute types. It is a semantic match, not a byte-identical XStream document. Encrypted files are still not written.

## Still open

- Password decryption and writing encrypted files.
- Taxes attached to a specific FIFO lot, and foreign-currency trades inside the gain report.
- A certified match of the combined return against Portfolio Performance’s own number for the sample file. The per-currency series follows the published linking rule; the combined series uses the same rule after ECB conversion.
- Dashboard widgets as a live grid. The structure page lists the saved widgets; the overview computes the measures.
- Percent and amount attribute converters. Values stay strings.
- PDF broker import, and broker-specific CSV dialects beyond the Folio header and its German aliases.
- Quote feeds beyond Yahoo and Stooq, and any source that requires a key.
- Windows, macOS, iOS, and Android release builds. The projects are in the tree; this environment compiles web and Linux.
