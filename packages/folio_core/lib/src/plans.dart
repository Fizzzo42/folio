import 'calculations.dart';
import 'ledger.dart';
import 'model.dart';
import 'money.dart';

/// One generated booking that has not been written yet.
class PlanBooking {
  PlanBooking({
    required this.plan,
    required this.date,
    required this.amount,
    required this.kind,
    this.shares,
    this.blocked,
  });

  final InvestmentPlan plan;
  final DateTime date;
  final int amount;

  /// `buy` or `deposit`.
  final String kind;
  final int? shares;

  /// Why this row cannot be written. Null when it can.
  final String? blocked;
}

/// Bookings from each plan's start through [today], skipping dates already booked.
///
/// A purchase uses the quote on that date to choose the share count. The cash
/// amount stays the plan amount; fees and taxes are recorded inside it.
List<PlanBooking> duePlanBookings(Client client, {DateTime? today, int limit = 240}) {
  final end = dateOnly(today ?? DateTime.now());
  final rows = <PlanBooking>[];
  for (final plan in client.plans) {
    final start = plan.start;
    if (start == null || plan.amount <= 0 || plan.interval <= 0) continue;
    var date = dateOnly(start);
    var produced = 0;
    while (!date.isAfter(end) && produced < limit) {
      if (!_alreadyBooked(client, plan, date)) {
        rows.add(_booking(client, plan, date));
      }
      date = _addMonths(date, plan.interval);
      produced++;
    }
  }
  rows.sort((a, b) => a.date.compareTo(b.date));
  return rows;
}

void bookPlan(Client client, PlanBooking booking) {
  if (booking.blocked != null) throw LedgerException(booking.blocked!);
  final plan = booking.plan;
  final account = client.account(plan.accountId);
  if (account == null) throw LedgerException('The plan has no account.');
  final note = 'Plan: ${plan.name ?? 'investment plan'}';
  if (booking.kind == 'buy') {
    final portfolio = client.portfolio(plan.portfolioId);
    final security = client.security(plan.securityId);
    if (portfolio == null || security == null || booking.shares == null) {
      throw LedgerException('The purchase plan is missing a portfolio, security, or share count.');
    }
    addTrade(
      client,
      portfolio: portfolio,
      account: account,
      security: security,
      type: PortfolioTransactionType.buy,
      date: booking.date,
      shares: booking.shares!,
      amount: booking.amount,
      fees: plan.fees,
      taxes: plan.taxes,
      note: note,
    );
    return;
  }
  addCashTransaction(
    client,
    account: account,
    type: switch (plan.type) {
      'REMOVAL' => AccountTransactionType.removal,
      'INTEREST' => AccountTransactionType.interest,
      _ => AccountTransactionType.deposit,
    },
    date: booking.date,
    amount: booking.amount,
    note: note,
  );
}

PlanBooking _booking(Client client, InvestmentPlan plan, DateTime date) {
  final purchase = plan.securityId != null && plan.type != 'DEPOSIT' && plan.type != 'REMOVAL' && plan.type != 'INTEREST';
  if (!purchase) {
    final blocked = client.account(plan.accountId) == null ? 'Choose an account for this plan.' : null;
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'deposit', blocked: blocked);
  }
  final security = client.security(plan.securityId);
  final account = client.account(plan.accountId);
  final portfolio = client.portfolio(plan.portfolioId);
  if (security == null || account == null || portfolio == null) {
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', blocked: 'The plan needs an account, a portfolio, and a security.');
  }
  if (account.currency != security.currency) {
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', blocked: 'The account and the security use different currencies.');
  }
  final quote = priceOn(security, date);
  if (quote == null || quote.value == 0) {
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', blocked: 'No quote on ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}.');
  }
  final net = plan.amount - plan.fees - plan.taxes;
  if (net <= 0) {
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', blocked: 'Fees and taxes use up the plan amount.');
  }
  final shares = divideHalfUpBig(
    BigInt.from(net) * BigInt.from(shareFactor) * BigInt.from(quoteFactor) ~/ BigInt.from(moneyFactor),
    BigInt.from(quote.value),
  ).toInt();
  if (shares <= 0) {
    return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', blocked: 'The quote is too high for even one share at this amount.');
  }
  return PlanBooking(plan: plan, date: date, amount: plan.amount, kind: 'buy', shares: shares);
}

bool _alreadyBooked(Client client, InvestmentPlan plan, DateTime date) {
  final note = 'Plan: ${plan.name ?? 'investment plan'}';
  final account = client.account(plan.accountId);
  if (account == null) return false;
  for (final tx in account.transactions) {
    if (dateOnly(tx.date) == date && tx.note == note && tx.amount == plan.amount) return true;
  }
  return false;
}

DateTime _addMonths(DateTime date, int months) {
  final slot = date.month - 1 + months;
  final year = date.year + slot ~/ 12;
  final month = slot % 12 + 1;
  final last = DateTime.utc(year, month + 1, 0).day;
  final day = date.day > last ? last : date.day;
  return DateTime.utc(year, month, day);
}
