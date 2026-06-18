import '../../models/loan.dart';
import '../../models/payment.dart';

class InterestCalculator {
  /// Helper to calculate days between two dates
  static int _calculateDaysBetween(DateTime date1, DateTime date2) {
    // Strip hours/minutes to get clean date difference
    final d1 = DateTime(date1.year, date1.month, date1.day);
    final d2 = DateTime(date2.year, date2.month, date2.day);
    return d2.difference(d1).inDays;
  }

  /// Computes interest accrued for a single Loan up to calculationDate, taking partial repayments into account.
  static double calculateInterest(Loan loan, List<Payment> payments, {DateTime? calculationDate}) {
    final toDate = calculationDate ?? DateTime.now();
    final fromDate = loan.startDate;

    final daysElapsedTotal = _calculateDaysBetween(fromDate, toDate);
    if (daysElapsedTotal <= 0) {
      return 0.0;
    }

    final rate = loan.interestRate;
    final type = loan.interestType;
    final initialPrincipal = loan.principal;

    if (type == "flat") {
      // Flat interest is charged once on the initial principal
      final interest = initialPrincipal * (rate / 100.0);
      return double.parse(interest.toStringAsFixed(2));
    }

    // Sort payments chronologically
    final List<Payment> sortedPayments = List.from(payments)
      ..sort((a, b) => a.paymentDate.compareTo(b.paymentDate));

    double totalInterest = 0.0;
    DateTime currentDate = fromDate;
    double currentPrincipal = initialPrincipal;

    for (final pm in sortedPayments) {
      final pmDate = pm.paymentDate;
      // Only process payments after start date and before calculation date
      if (pmDate.isBefore(fromDate)) {
        continue;
      }
      if (pmDate.isAfter(toDate)) {
        break;
      }

      final daysElapsed = _calculateDaysBetween(currentDate, pmDate);
      if (daysElapsed > 0 && currentPrincipal > 0) {
        double intervalInterest = 0.0;
        if (type == "monthly_simple") {
          interval_interest: intervalInterest = currentPrincipal * (rate / 100.0) * (daysElapsed / 30.0);
        } else if (type == "annual_simple") {
          interval_interest: intervalInterest = currentPrincipal * (rate / 100.0) * (daysElapsed / 365.0);
        }
        totalInterest += intervalInterest;
      }

      currentDate = pmDate;
      currentPrincipal -= pm.amount;
      if (currentPrincipal < 0) {
        currentPrincipal = 0.0;
      }
    }

    // Calculate remaining interval to calculation date
    if (toDate.isAfter(currentDate) && currentPrincipal > 0) {
      final daysElapsed = _calculateDaysBetween(currentDate, toDate);
      if (daysElapsed > 0) {
        double intervalInterest = 0.0;
        if (type == "monthly_simple") {
          intervalInterest = currentPrincipal * (rate / 100.0) * (daysElapsed / 30.0);
        } else if (type == "annual_simple") {
          intervalInterest = currentPrincipal * (rate / 100.0) * (daysElapsed / 365.0);
        }
        totalInterest += intervalInterest;
      }
    }

    return double.parse(totalInterest.toStringAsFixed(2));
  }

  /// Calculates aggregated totals for a list of Loans and their payments map
  static Map<String, double> calculateLedgerSummary(List<Loan> loans, Map<String, List<Payment>> paymentsByLoan, {DateTime? calculationDate}) {
    double totalReceivablePrincipal = 0.0;
    double totalPayablePrincipal = 0.0;
    double totalReceivableInterest = 0.0;
    double totalPayableInterest = 0.0;

    for (final loan in loans) {
      final loanId = loan.loanId;
      final loanPayments = paymentsByLoan[loanId] ?? [];
      final interest = calculateInterest(loan, loanPayments, calculationDate: calculationDate);
      final remaining = loan.remainingPrincipal;

      if (loan.isLent) {
        totalReceivablePrincipal += remaining;
        totalReceivableInterest += interest;
      } else {
        totalPayablePrincipal += remaining;
        totalPayableInterest += interest;
      }
    }

    final runningBalance = totalReceivablePrincipal - totalPayablePrincipal;
    final netInterest = totalReceivableInterest - totalPayableInterest;

    return {
      "receivable_principal": totalReceivablePrincipal,
      "payable_principal": totalPayablePrincipal,
      "receivable_interest": totalReceivableInterest,
      "payable_interest": totalPayableInterest,
      "running_balance": runningBalance,
      "net_interest": netInterest,
      "total_receivable": totalReceivablePrincipal + totalReceivableInterest,
      "total_payable": totalPayablePrincipal + totalPayableInterest,
    };
  }

  /// Groups loans and interest metrics by Calendar Year
  static Map<int, ClientYearlyBreakdown> calculateYearlyBreakdown(List<Loan> loans, Map<String, List<Payment>> paymentsByLoan, {DateTime? calculationDate}) {
    final Map<int, ClientYearlyBreakdown> breakdown = {};

    for (final loan in loans) {
      final year = loan.startDate.year;
      final loanId = loan.loanId;
      final loanPayments = paymentsByLoan[loanId] ?? [];
      final interest = calculateInterest(loan, loanPayments, calculationDate: calculationDate);
      
      if (!breakdown.containsKey(year)) {
        breakdown[year] = ClientYearlyBreakdown(year: year);
      }

      final yearData = breakdown[year]!;
      yearData.loansCount++;
      yearData.loans.add(loan);

      if (loan.isLent) {
        yearData.lentPrincipal += loan.principal;
        yearData.interestAccruedLent += interest;
      } else {
        yearData.borrowedPrincipal += loan.principal;
        yearData.interestAccruedBorrowed += interest;
      }
    }

    return breakdown;
  }
}

class ClientYearlyBreakdown {
  final int year;
  double lentPrincipal;
  double borrowedPrincipal;
  double interestAccruedLent;
  double interestAccruedBorrowed;
  int loansCount;
  final List<Loan> loans;

  ClientYearlyBreakdown({
    required this.year,
    this.lentPrincipal = 0.0,
    this.borrowedPrincipal = 0.0,
    this.interestAccruedLent = 0.0,
    this.interestAccruedBorrowed = 0.0,
    this.loansCount = 0,
  }) : loans = [];

  double get netProfitLoss => (lentPrincipal + interestAccruedLent) - (borrowedPrincipal + interestAccruedBorrowed);
}
