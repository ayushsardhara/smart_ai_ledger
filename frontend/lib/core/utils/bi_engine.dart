import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../models/party.dart';
import 'interest_calculator.dart';
import 'dart:math' as math;

enum RiskLevel { low, medium, high, critical }

class PartyFinancials {
  final Party party;
  final int totalLoans;
  final double totalRepaid;
  final double outstandingAmount;
  final int overdueLoansCount;
  final int averageRepaymentTimeDays;
  final double loanSuccessRate;
  final double trustScore; // 0 to 100
  final RiskLevel riskLevel;
  final String predictiveInsight;
  
  // Relationship History Metrics
  final DateTime customerSince;
  final double totalCreditExtended;
  final double totalInterestEarned;
  
  // Detailed Trust score explanation
  final List<String> trustDeductions;

  // Recovery Intelligence Metrics
  final double recoveryProbability; // 0.0 to 100.0
  final double recommendedCreditLimit;
  final String lendingRecommendation; // "Safe" | "Caution" | "Reject"
  final String lendingRecommendationReason;
  final DateTime nextScheduledFollowUpDate;
  final String nextScheduledFollowUpAction;
  final String relationshipNotes;
  final double collectionSuccessRate; // percentage
  final double recoveryPriorityScore;
  final DateTime expectedRecoveryDate;
  final double expectedInterestRecovered;

  PartyFinancials({
    required this.party,
    required this.totalLoans,
    required this.totalRepaid,
    required this.outstandingAmount,
    required this.overdueLoansCount,
    required this.averageRepaymentTimeDays,
    required this.loanSuccessRate,
    required this.trustScore,
    required this.riskLevel,
    required this.predictiveInsight,
    required this.customerSince,
    required this.totalCreditExtended,
    required this.totalInterestEarned,
    required this.trustDeductions,
    required this.recoveryProbability,
    required this.recommendedCreditLimit,
    required this.lendingRecommendation,
    required this.lendingRecommendationReason,
    required this.nextScheduledFollowUpDate,
    required this.nextScheduledFollowUpAction,
    required this.relationshipNotes,
    required this.collectionSuccessRate,
    required this.recoveryPriorityScore,
    required this.expectedRecoveryDate,
    required this.expectedInterestRecovered,
  });
}

class BiEngine {
  static PartyFinancials calculatePartyFinancials(
    Party party,
    List<Loan> partyLoans,
    Map<String, List<Payment>> paymentsByLoan,
  ) {
    final activeLoans = partyLoans.where((l) => l.isActive).toList();
    final closedLoans = partyLoans.where((l) => !l.isActive).toList();
    
    int totalLoans = partyLoans.length;
    int activeCount = activeLoans.length;
    int closedCount = closedLoans.length;

    // Calculate total repaid principal
    double totalRepaid = 0.0;
    for (final loan in partyLoans) {
      final payments = paymentsByLoan[loan.loanId] ?? [];
      for (final p in payments) {
        totalRepaid += p.amount;
      }
    }

    // Calculate outstanding principal + interest
    final summary = InterestCalculator.calculateLedgerSummary(partyLoans, paymentsByLoan);
    double outstandingAmount = summary['running_balance'] ?? 0.0;
    double netInterest = summary['net_interest'] ?? 0.0;
    double netOutstandingTotal = outstandingAmount.abs() + netInterest.abs();

    // Check overdue loans count (due date in the past and still active)
    final now = DateTime.now();
    int overdueLoansCount = activeLoans.where((l) => 
      l.dueDate != null && l.dueDate!.isBefore(now)
    ).length;

    // Average repayment time calculation (days)
    int avgRepaymentTimeDays = 0;
    int repaymentCount = 0;
    double totalDays = 0;

    for (final loan in partyLoans) {
      final payments = paymentsByLoan[loan.loanId] ?? [];
      for (final p in payments) {
        final days = p.paymentDate.difference(loan.startDate).inDays;
        if (days >= 0) {
          totalDays += days;
          repaymentCount++;
        }
      }
    }
    if (repaymentCount > 0) {
      avgRepaymentTimeDays = (totalDays / repaymentCount).round();
    } else {
      avgRepaymentTimeDays = 30; // default baseline
    }

    // Success rate (closed loans / total loans)
    double loanSuccessRate = 1.0;
    if (totalLoans > 0) {
      loanSuccessRate = closedCount / totalLoans;
    }

    // Trust Score calculation (starts at 100, drops on penalties)
    double penalty = 0.0;
    final List<String> trustDeductions = [];

    // 1. Overdue penalty
    if (overdueLoansCount > 0) {
      final double overduePenalty = overdueLoansCount * 25.0;
      penalty += overduePenalty; // 25 points penalty per overdue loan
      trustDeductions.add("-$overduePenalty pts: $overdueLoansCount active loan(s) overdue");
    }

    // 2. Outstanding volume penalty (if receivable, large outstanding relative to standard business limits)
    if (netOutstandingTotal > 0) {
      // Scale penalty based on outstanding amount (e.g. ₹50,000 threshold)
      final double volPenalty = ((netOutstandingTotal / 50000.0) * 10.0).clamp(0.0, 20.0);
      penalty += volPenalty;
      if (volPenalty > 0) {
        trustDeductions.add("-${volPenalty.toStringAsFixed(1)} pts: High outstanding balance (₹${netOutstandingTotal.toStringAsFixed(0)})");
      }
    }

    // 3. Average repayment time penalty
    if (avgRepaymentTimeDays > 30) {
      final double delayPenalty = (((avgRepaymentTimeDays - 30) / 15.0) * 8.0).clamp(0.0, 20.0);
      penalty += delayPenalty;
      if (delayPenalty > 0) {
        trustDeductions.add("-${delayPenalty.toStringAsFixed(1)} pts: Average repayment cycle is $avgRepaymentTimeDays days");
      }
    }

    // 4. Success rate penalty
    if (loanSuccessRate < 1.0) {
      final double successPenalty = (1.0 - loanSuccessRate) * 30.0;
      penalty += successPenalty;
      trustDeductions.add("-${successPenalty.toStringAsFixed(0)} pts: Unsettled loan ratio is ${((1.0 - loanSuccessRate) * 100).toStringAsFixed(0)}%");
    }

    double trustScore = 100.0 - penalty;
    trustScore = trustScore.clamp(0.0, 100.0);

    // Risk level classification
    RiskLevel riskLevel = RiskLevel.low;
    if (trustScore >= 80) {
      riskLevel = RiskLevel.low;
    } else if (trustScore >= 55) {
      riskLevel = RiskLevel.medium;
    } else if (trustScore >= 30) {
      riskLevel = RiskLevel.high;
    } else {
      riskLevel = RiskLevel.critical;
    }

    // Predictive Recommendations
    String predictiveInsight = "";
    if (riskLevel == RiskLevel.low) {
      if (avgRepaymentTimeDays <= 30 && repaymentCount > 0) {
        predictiveInsight = "Highly reliable customer. Average repayment cycle is $avgRepaymentTimeDays days. Suitable for extension of credit.";
      } else {
        predictiveInsight = "Consistent and healthy track record. Zero overdue loans. Safe borrower profile.";
      }
    } else if (riskLevel == RiskLevel.medium) {
      predictiveInsight = "Moderate profile. Average repayment time is $avgRepaymentTimeDays days. Consider requesting shorter repayment durations.";
    } else if (riskLevel == RiskLevel.high) {
      predictiveInsight = "High Risk. Customer has delayed repayments. Outstanding balance is increasing. Monitor closely.";
    } else {
      predictiveInsight = "Critical Risk! Customer has $overdueLoansCount overdue loans. Avoid extending new credit and initiate active collection reminders immediately.";
    }

    // Relationship metrics
    DateTime customerSince = party.createdAt;
    double totalCreditExtended = 0.0;
    double totalInterestEarned = 0.0;

    for (final l in partyLoans) {
      if (l.startDate.isBefore(customerSince)) {
        customerSince = l.startDate;
      }
      totalCreditExtended += l.principal;
      final pms = paymentsByLoan[l.loanId] ?? [];
      totalInterestEarned += InterestCalculator.calculateInterest(l, pms);
    }

    // --- Phase 3.6 Recovery Intelligence Calculations ---

    // 1. Recovery Probability (Will I recover my money?)
    double recoveryProbability = trustScore;
    if (overdueLoansCount > 0) {
      recoveryProbability -= overdueLoansCount * 15.0;
    }
    // Age of oldest overdue loan penalty
    int maxOverdueDays = 0;
    for (final l in activeLoans) {
      if (l.dueDate != null && l.dueDate!.isBefore(now)) {
        final days = now.difference(l.dueDate!).inDays;
        if (days > maxOverdueDays) maxOverdueDays = days;
      }
    }
    if (maxOverdueDays > 0) {
      recoveryProbability -= (maxOverdueDays * 0.5);
    }
    recoveryProbability = recoveryProbability.clamp(0.0, 100.0);

    // 2. Lending Recommendation & Credit Limit (Should I lend more?)
    String lendingRecommendation = "Safe";
    double recommendedCreditLimit = 0.0;
    String lendingRecommendationReason = "";

    if (trustScore >= 80) {
      lendingRecommendation = "Safe";
      recommendedCreditLimit = (totalRepaid * 0.5).clamp(50000.0, 500000.0);
      lendingRecommendationReason = "Merchant holds high trust. Safe to extend credit up to ₹${recommendedCreditLimit.toStringAsFixed(0)}. Average repayment is within $avgRepaymentTimeDays days.";
    } else if (trustScore >= 55) {
      lendingRecommendation = "Caution";
      recommendedCreditLimit = (totalRepaid * 0.25).clamp(20000.0, 150000.0);
      lendingRecommendationReason = "Moderate risk. Restrict credit limit to ₹${recommendedCreditLimit.toStringAsFixed(0)}. Repayment delay averages $avgRepaymentTimeDays days.";
    } else {
      lendingRecommendation = "Reject";
      recommendedCreditLimit = 0.0;
      lendingRecommendationReason = "DO NOT LEND. Overdue accounts or critical trust index of ${trustScore.toStringAsFixed(0)}. Settle existing outstanding before new credit.";
    }

    // Adjust limit based on active outstanding debt
    if (lendingRecommendation != "Reject") {
      recommendedCreditLimit = (recommendedCreditLimit - netOutstandingTotal).clamp(0.0, double.infinity);
    }

    // 3. Collection Success Rate
    double collectionSuccessRate = 0.0;
    if (totalCreditExtended > 0) {
      collectionSuccessRate = (totalRepaid / totalCreditExtended * 100.0).clamp(0.0, 100.0);
    } else {
      collectionSuccessRate = 100.0;
    }

    // 4. Smart Follow-up Scheduling
    DateTime nextScheduledFollowUpDate = now;
    String nextScheduledFollowUpAction = "Routine follow-up to maintain relationship.";

    if (overdueLoansCount > 0) {
      nextScheduledFollowUpDate = now.add(const Duration(days: 1)); // Tomorrow
      nextScheduledFollowUpAction = "Send Urgent WhatsApp reminder and place direct recovery phone call.";
    } else if (activeLoans.isNotEmpty) {
      // Find closest due date
      DateTime? closestDueDate;
      for (final l in activeLoans) {
        if (l.dueDate != null) {
          if (closestDueDate == null || l.dueDate!.isBefore(closestDueDate)) {
            closestDueDate = l.dueDate;
          }
        }
      }
      if (closestDueDate != null) {
        if (closestDueDate.isBefore(now)) {
          nextScheduledFollowUpDate = now.add(const Duration(days: 1));
          nextScheduledFollowUpAction = "Account past due! Settle balance immediately.";
        } else {
          final daysToDue = closestDueDate.difference(now).inDays;
          if (daysToDue <= 3) {
            nextScheduledFollowUpDate = now; // Today
            nextScheduledFollowUpAction = "Upcoming due date in $daysToDue days. Send friendly payment confirmation.";
          } else {
            nextScheduledFollowUpDate = closestDueDate.subtract(const Duration(days: 2));
            nextScheduledFollowUpAction = "Scheduled pre-due reminder 2 days before deadline.";
          }
        }
      } else {
        nextScheduledFollowUpDate = now.add(const Duration(days: 5));
        nextScheduledFollowUpAction = "Standard check-in for active interest accumulation.";
      }
    } else {
      nextScheduledFollowUpDate = now.add(const Duration(days: 14)); // 2 weeks
      nextScheduledFollowUpAction = "Nurture relationship. Pitch new loan facility.";
    }

    // Ensure follow-up date isn't in the past relative to midnight today
    final midnightToday = DateTime(now.year, now.month, now.day);
    if (nextScheduledFollowUpDate.isBefore(midnightToday)) {
      nextScheduledFollowUpDate = midnightToday;
    }

    // 5. Relationship Notes
    final tenureDays = now.difference(customerSince).inDays;
    String relationshipNotes = "Customer relationship established $tenureDays days ago. ";
    if (closedCount > 0) {
      relationshipNotes += "Successfully settled $closedCount loans historically. ";
    } else {
      relationshipNotes += "No settled loans on record. ";
    }
    if (overdueLoansCount > 0) {
      relationshipNotes += "Warning: currently holding $overdueLoansCount overdue account(s). ";
    } else {
      relationshipNotes += "Repayment cycle is healthy at $avgRepaymentTimeDays days. ";
    }
    if (trustScore < 60) {
      relationshipNotes += "Extending more credit poses significant default risk.";
    } else {
      relationshipNotes += "Lending profile is overall stable.";
    }

    // 6. Recovery Priority Score (higher score = higher ranking)
    double recoveryPriorityScore = netOutstandingTotal * (overdueLoansCount * 2.5 + 1.0) * (1.1 - recoveryProbability / 100.0);

    // 7. Expected Recovery Date & Expected Interest
    DateTime expectedRecoveryDate = now.add(Duration(days: avgRepaymentTimeDays));
    for (final l in activeLoans) {
      if (l.dueDate != null && l.dueDate!.isAfter(now)) {
        if (l.dueDate!.isBefore(expectedRecoveryDate)) {
          expectedRecoveryDate = l.dueDate!;
        }
      }
    }
    double expectedInterestRecovered = netInterest;

    return PartyFinancials(
      party: party,
      totalLoans: totalLoans,
      totalRepaid: totalRepaid,
      outstandingAmount: netOutstandingTotal,
      overdueLoansCount: overdueLoansCount,
      averageRepaymentTimeDays: avgRepaymentTimeDays,
      loanSuccessRate: loanSuccessRate,
      trustScore: trustScore,
      riskLevel: riskLevel,
      predictiveInsight: predictiveInsight,
      customerSince: customerSince,
      totalCreditExtended: totalCreditExtended,
      totalInterestEarned: totalInterestEarned,
      trustDeductions: trustDeductions,
      recoveryProbability: recoveryProbability,
      recommendedCreditLimit: recommendedCreditLimit,
      lendingRecommendation: lendingRecommendation,
      lendingRecommendationReason: lendingRecommendationReason,
      nextScheduledFollowUpDate: nextScheduledFollowUpDate,
      nextScheduledFollowUpAction: nextScheduledFollowUpAction,
      relationshipNotes: relationshipNotes,
      collectionSuccessRate: collectionSuccessRate,
      recoveryPriorityScore: recoveryPriorityScore,
      expectedRecoveryDate: expectedRecoveryDate,
      expectedInterestRecovered: expectedInterestRecovered,
    );
  }

  /// Calculates the Loan Health Score of an individual loan
  static Map<String, dynamic> calculateLoanHealthScore(Loan loan, List<Payment> payments) {
    if (loan.status == 'closed') {
      return {
        'score': 100.0,
        'label': 'Settled',
        'color': 'closed',
        'action': 'Loan fully settled and closed. No actions needed.',
        'overdueDays': 0,
        'ageDays': 0,
      };
    }

    double score = 100.0;
    final now = DateTime.now();

    // 1. Overdue days penalty
    int overdueDays = 0;
    if (loan.dueDate != null && loan.dueDate!.isBefore(now)) {
      overdueDays = now.difference(loan.dueDate!).inDays;
      if (overdueDays > 0) {
        final double overduePenalty = 10.0 + (1.5 * overdueDays);
        score -= overduePenalty.clamp(0.0, 70.0);
      }
    }

    // 2. Loan age penalty (active for > 90 days without repayment)
    final ageDays = now.difference(loan.startDate).inDays;
    if (ageDays > 90 && payments.isEmpty) {
      score -= 20.0;
    }

    // 3. Outstanding relative to original principal penalty
    final interestAccrued = InterestCalculator.calculateInterest(loan, payments);
    final totalOutstanding = loan.remainingPrincipal + interestAccrued;
    if (totalOutstanding > loan.principal) {
      score -= 15.0;
    }

    score = score.clamp(0.0, 100.0);

    String label;
    String color;
    String action;

    if (score >= 80) {
      label = 'Good';
      color = 'emerald';
      action = 'Healthy loan. Collect next interest on schedule.';
    } else if (score >= 60) {
      label = 'Fair';
      color = 'teal';
      action = 'Normal performance. Monitor next due date.';
    } else if (score >= 35) {
      label = 'Warning';
      color = 'amber';
      action = 'Approaching overdue patterns. Contact customer to confirm payment date.';
    } else {
      label = 'Critical';
      color = 'coral';
      action = 'High default risk. Suspend additional credit and initiate recovery reminder.';
    }

    return {
      'score': score,
      'label': label,
      'color': color,
      'action': action,
      'overdueDays': overdueDays,
      'ageDays': ageDays,
    };
  }
}
