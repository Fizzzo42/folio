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
- Dashboards and custom attribute types are skipped, with a warning.

### Phase 2 — Figures

- Account balances and signed holdings.
- Moving-average cost in the security currency, and market value from shares times the latest quote on or before the reporting day.
- Dividend totals, gross of tax and fees on a credit.
- True time-weighted rate of return, annualized return, and maximum drawdown. The window runs from the day before the first event through the last event.
- Internal rate of return by Newton iteration on the same external-flow series.
- Per-currency series. Other currencies are excluded rather than converted.
- Activity list that pairs a buy or sell’s cash leg and share leg into one row.

### Phase 3 — Interface

- Overview with cash, holdings, return, IRR, dividends, the return chart, and previews.
- Holdings, filterable activity, accounts, securities search, and a quote chart for a security.
- Classifications, watchlists, bookmarks, and investment plans, including on a narrow layout.
- Samples menu, open-file import, and local persistence of the working ledger.
- Recording a deposit, withdrawal, dividend, buy, sell, security, or account. A sale cannot exceed the shares in that portfolio. A buy requires the account currency to match the security.

### Phase 4 — Proof

- Unit tests for the importer, scale upgrades, reference resolution, protobuf parity, TTWROR, IRR, moving-average cost, and the sell guard.
- Widget tests for the sample balance, holdings, quote dialog, a recorded deposit, the protobuf sample, and classifications on a narrow window.
- Web and Linux release builds.

## Next, in order

Each phase is worth doing only with fixtures that lock the numbers.

### Historical exchange rates

Load a rate series (the European Central Bank rates Portfolio Performance ships are the obvious source) and convert holdings and external flows into the base currency. Until then the overview keeps one series per currency and says so. Do not display a combined return that pretends the currencies are equal.

### Trade matching

FIFO and the original’s moving-average capital-gains report, including partial sales and same-day lots. Folio already has moving-average cost for the open position. Realized gains, and the taxes that attach to a specific lot, need their own tests.

### Volatility and asset history

Standard deviation of the daily time-weighted returns, and a chart of market value beside the return chart. Skip these until the exchange-rate phase, or they will describe a single currency and look like a whole-portfolio number.

### Quote feeds

Read-only refresh from a public price source the user configures, stored as ordinary price points. No background daemon in the first cut. The bookmark patterns already imported from the file are labels, not a license to scrape.

### Broker statements

CSV import for a small set of brokers, mapped into the existing buy, sell, dividend, and fee types. PDF import waits until a CSV path is boring and tested.

### Investment plans

The file already stores plan name, amount, interval, and start. Generating the future bookings is a ledger feature, not a new model. It needs a preview before anything is written.

### Writing files

Export Folio’s own JSON is already the local session. Writing Portfolio Performance XML, then protobuf, comes after the model covers every field those writers emit. Round-trip tests against the fixtures are the bar. Encryption stays unsupported.

### Everything else

Dashboards, the full attribute-type system, and mobile-store packaging are useful later. They do not change a holding or a return, so they wait.
