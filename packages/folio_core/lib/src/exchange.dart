import 'package:xml/xml.dart';

import 'money.dart';

/// One ECB observation: how many units of [currency] one euro bought that day.
class ExchangeObservation {
  ExchangeObservation(this.date, this.perEuro);

  final DateTime date;

  /// Scaled with [quoteScale]. `1.0785` USD per euro is `107850000`.
  final int perEuro;
}

/// Euro foreign-exchange reference rates, as published by the European Central Bank.
///
/// A rate is quoted as units of foreign currency for one euro. Weekends and
/// holidays keep the previous observation. Conversion between two non-euro
/// currencies goes through the euro.
class ExchangeRates {
  ExchangeRates(Map<String, List<ExchangeObservation>> rates)
    : ratesByCurrency = {
        for (final entry in rates.entries)
          entry.key: (List<ExchangeObservation>.of(entry.value)
            ..sort((a, b) => a.date.compareTo(b.date))),
      };

  ExchangeRates.empty() : ratesByCurrency = const {};

  final Map<String, List<ExchangeObservation>> ratesByCurrency;

  bool get isEmpty => ratesByCurrency.isEmpty;

  static ExchangeRates parseCsv(String csv) {
    final lines = csv
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return ExchangeRates.empty();
    final header = lines.first.split(',');
    final columns = <int, String>{};
    for (var i = 1; i < header.length; i++) {
      final code = header[i].trim().toUpperCase();
      if (code.length == 3) columns[i] = code;
    }
    final built = <String, List<ExchangeObservation>>{};
    for (final line in lines.skip(1)) {
      final cells = line.split(',');
      if (cells.isEmpty) continue;
      final date = DateTime.tryParse(cells.first.trim());
      if (date == null) continue;
      final day = DateTime.utc(date.year, date.month, date.day);
      for (final entry in columns.entries) {
        if (entry.key >= cells.length) continue;
        final raw = cells[entry.key].trim();
        if (raw.isEmpty) continue;
        built
            .putIfAbsent(entry.value, () => [])
            .add(ExchangeObservation(day, parseScaled(raw, quoteScale)));
      }
    }
    return ExchangeRates(built);
  }

  /// ECB `eurofxref` XML, daily or historical. Namespaces are ignored.
  static ExchangeRates parseEcbXml(String xmlText) {
    final document = XmlDocument.parse(xmlText);
    final built = <String, List<ExchangeObservation>>{};
    for (final element in document.descendantElements) {
      final time = element.getAttribute('time');
      if (time == null) continue;
      final date = DateTime.tryParse(time);
      if (date == null) continue;
      final day = DateTime.utc(date.year, date.month, date.day);
      for (final child in element.childElements) {
        final code = child.getAttribute('currency');
        final rate = child.getAttribute('rate');
        if (code == null || rate == null || code.length != 3) continue;
        built
            .putIfAbsent(code.toUpperCase(), () => [])
            .add(ExchangeObservation(day, parseScaled(rate, quoteScale)));
      }
    }
    return ExchangeRates(built);
  }

  ExchangeRates merge(ExchangeRates later) {
    final combined = <String, List<ExchangeObservation>>{};
    for (final entry in ratesByCurrency.entries) {
      combined[entry.key] = [...entry.value];
    }
    for (final entry in later.ratesByCurrency.entries) {
      final list = combined.putIfAbsent(entry.key, () => []);
      final byDay = {
        for (final observation in list) observation.date: observation,
      };
      for (final observation in entry.value) {
        byDay[observation.date] = observation;
      }
      combined[entry.key] = byDay.values.toList();
    }
    return ExchangeRates(combined);
  }

  /// Units of [currency] per euro, scaled, on or before [day].
  int? perEuro(String currency, DateTime day) {
    if (currency == 'EUR') return quoteFactor;
    final series = ratesByCurrency[currency];
    if (series == null || series.isEmpty) return null;
    final target = DateTime.utc(day.year, day.month, day.day);
    var low = 0;
    var high = series.length - 1;
    var found = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final date = series[mid].date;
      if (date.isAfter(target)) {
        high = mid - 1;
      } else {
        found = mid;
        low = mid + 1;
      }
    }
    // A date before the first observation uses that first rate, matching
    // Portfolio Performance's exchange-rate lookup.
    if (found < 0) return series.first.perEuro;
    return series[found].perEuro;
  }

  /// Convert [cents] from [from] to [to]. Returns null when a rate is missing.
  ///
  /// Portfolio Performance multiplies by the rate and rounds half-down to the
  /// cent. A rate into the euro is the inverse of the published euro rate,
  /// taken at 10 decimal places and also rounded half-down. A cross rate
  /// multiplies that inverse by the destination's euro rate.
  int? convert(int cents, String from, String to, DateTime day) {
    if (from == to || cents == 0) return cents;
    final fromRate = perEuro(from, day);
    final toRate = perEuro(to, day);
    if (fromRate == null || toRate == null || fromRate == 0) return null;
    if (from == 'EUR') {
      return divideHalfDownBig(
        BigInt.from(cents) * BigInt.from(toRate),
        BigInt.from(quoteFactor),
      ).toInt();
    }
    final inverse = _inverseTen(fromRate);
    if (to == 'EUR') {
      return divideHalfDownBig(
        inverse * BigInt.from(cents),
        BigInt.from(10).pow(10),
      ).toInt();
    }
    return divideHalfDownBig(
      inverse * BigInt.from(toRate) * BigInt.from(cents),
      BigInt.from(10).pow(10) * BigInt.from(quoteFactor),
    ).toInt();
  }

  /// `1 / (perEuro / 1e8)` at 10 decimal places, half-down, scaled by 1e10.
  BigInt _inverseTen(int perEuro) {
    return divideHalfDownBig(BigInt.from(10).pow(18), BigInt.from(perEuro));
  }
}
