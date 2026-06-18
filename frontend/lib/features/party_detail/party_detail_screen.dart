import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'dart:math' as math;
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/party.dart';
import '../../models/loan.dart';
import '../../models/ledger_entry.dart';
import '../../models/payment.dart';
import '../auth/auth_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../../core/utils/bi_engine.dart';
import '../manual_entry/manual_entry_screen.dart';
import '../manual_entry/repayment_workflow_screen.dart';
import 'loan_detail_screen.dart';

class PartyDetailScreen extends ConsumerWidget {
  final Party party;

  const PartyDetailScreen({Key? key, required this.party}) : super(key: key);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final firestoreService = ref.watch(firestoreServiceProvider);
    final userId = ref.watch(authServiceProvider).currentUserId ?? "anonymous_user";
    
    final partyStream = firestoreService.getPartyStream(userId, party.id);
    final loansStream = firestoreService.getLoansForPartyStream(userId, party.id);
    final ledgerStream = firestoreService.getLedgerEntriesForPartyStream(userId, party.id);
    final paymentsStream = firestoreService.getAllPaymentsStream(userId);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return StreamBuilder<Party>(
      stream: partyStream,
      initialData: party,
      builder: (context, partySnapshot) {
        final currentParty = partySnapshot.data ?? party;

        return StreamBuilder<List<Loan>>(
          stream: loansStream,
          builder: (context, loanSnapshot) {
            if (loanSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
              );
            }
            if (loanSnapshot.hasError) {
              return Scaffold(
                appBar: AppBar(title: Text(currentParty.name)),
                body: Center(child: Text("Error: ${loanSnapshot.error}")),
              );
            }

            final loans = loanSnapshot.data ?? [];
            
            return StreamBuilder<List<Payment>>(
              stream: paymentsStream,
              builder: (context, paymentSnapshot) {
                final payments = paymentSnapshot.data ?? [];
                
                // Group payments by loan ID
                final Map<String, List<Payment>> paymentsByLoan = {};
                for (final pm in payments) {
                  paymentsByLoan.putIfAbsent(pm.loanId, () => []).add(pm);
                }

                // Calculate aggregates dynamically using client-side InterestCalculator
                final summary = InterestCalculator.calculateLedgerSummary(loans, paymentsByLoan);
                final runningBalance = summary['running_balance'] ?? 0.0;
                final netInterest = summary['net_interest'] ?? 0.0;
                final outstandingTotal = runningBalance + netInterest;
                final isReceivable = runningBalance >= 0;
                final financials = BiEngine.calculatePartyFinancials(currentParty, loans, paymentsByLoan);

                return StreamBuilder<List<LedgerEntry>>(
                  stream: ledgerStream,
                  builder: (context, ledgerSnapshot) {
                    final timelineEntries = ledgerSnapshot.data ?? [];
                    final activeLoans = loans.where((l) => l.isActive).toList();
                    final closedLoans = loans.where((l) => !l.isActive).toList();

                    return DefaultTabController(
                      length: 4,
                      child: Scaffold(
                        backgroundColor: AppTheme.darkBg,
                        appBar: AppBar(
                          leading: IconButton(
                            icon: const Icon(Icons.arrow_back, color: Colors.white),
                            onPressed: () => Navigator.pop(context),
                          ),
                          title: Text(
                            currentParty.name,
                            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 20),
                          ),
                          actions: [
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                              onPressed: () => _handleDeleteParty(context, ref, userId, runningBalance, netInterest, outstandingTotal),
                              tooltip: "Delete Customer",
                            ),
                            IconButton(
                              icon: const Icon(Icons.share_outlined, color: AppTheme.accentTeal),
                              onPressed: () => _copyLedgerSummary(context, runningBalance, netInterest, outstandingTotal, isReceivable, currencyFormatter),
                              tooltip: "Share Summary",
                            ),
                          ],
                        ),
                        body: Column(
                          children: [
                            // Glassmorphic Hero Position Card
                            _buildHeroPositionCard(context, runningBalance, netInterest, outstandingTotal, isReceivable, currencyFormatter),
                            
                            // TabBar
                            TabBar(
                              indicatorColor: AppTheme.accentCyan,
                              labelColor: Colors.white,
                              unselectedLabelColor: AppTheme.textSecondary,
                              labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
                              tabs: const [
                                Tab(text: "Overview"),
                                Tab(text: "Loans"),
                                Tab(text: "Timeline"),
                                Tab(text: "Analytics"),
                              ],
                            ),
                            
                            // TabBarView
                            Expanded(
                              child: TabBarView(
                                children: [
                                  // Overview Tab
                                  _buildOverviewTab(context, ref, userId, currentParty, activeLoans, closedLoans, runningBalance, netInterest, financials, currencyFormatter),
                                  
                                  // Loans Tab
                                  _buildLoansTab(context, activeLoans, closedLoans, paymentsByLoan, currencyFormatter),
                                  
                                  // Ledger Timeline Tab
                                  _buildTimelineTab(timelineEntries, currencyFormatter),
                                  
                                  // Analytics Tab
                                  _buildAnalyticsTab(loans, paymentsByLoan, currencyFormatter),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildHeroPositionCard(
    BuildContext context,
    double balance,
    double interest,
    double total,
    bool isReceivable,
    NumberFormat formatter,
  ) {
    final glowColor = isReceivable ? AppTheme.receivableColor : AppTheme.payableColor;

    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withOpacity(0.04)),
        boxShadow: AppTheme.getGlowShadow(glowColor, opacity: 0.08),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: AppTheme.getAvatarGradient(party.name),
                  ),
                ),
                child: Center(
                  child: Text(
                    party.name.substring(0, 1).toUpperCase(),
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.white),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isReceivable ? "OWES YOU (RECEIVABLE)" : "YOU OWE THEM (PAYABLE)",
                      style: GoogleFonts.outfit(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: glowColor,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      party.phone.isNotEmpty ? party.phone : "No Phone Linked",
                      style: GoogleFonts.outfit(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: glowColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: glowColor.withOpacity(0.2)),
                ),
                child: Text(
                  isReceivable ? "Receivable" : "Payable",
                  style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: glowColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 16),
          Text(
            formatter.format(total.abs()),
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              fontSize: 32,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            "Total Outstanding Balance",
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(fontSize: 11, color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(
    BuildContext context,
    WidgetRef ref,
    String userId,
    Party party,
    List<Loan> activeLoans,
    List<Loan> closedLoans,
    double principal,
    double interest,
    PartyFinancials financials,
    NumberFormat formatter,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Trust Score Card
          _buildTrustScoreCard(financials),
          const SizedBox(height: 16),

          // Lending Guard Card (Safe/Caution/Reject Shield)
          _buildLendingGuardCard(financials, formatter),
          const SizedBox(height: 16),

          // Recovery Forecast Card (Probability, Success rate, expected date)
          _buildRecoveryForecastCard(financials, formatter),
          const SizedBox(height: 16),

          // Predictive Insights Card
          _buildPredictiveInsightsCard(financials),
          const SizedBox(height: 16),

          // Relationship History Card
          _buildRelationshipHistoryCard(financials, formatter),
          const SizedBox(height: 16),

          // Relationship Notes & Follow-Up Card
          _buildRelationshipFollowUpCard(financials, formatter),
          const SizedBox(height: 16),

          // Quick actions row
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.add, size: 18, color: Colors.black),
                  label: Text("NEW LOAN", style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentCyan,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => ManualEntryScreen(
                          prefilledPartyName: party.name,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.payment, size: 18, color: Colors.black),
                  label: Text("LOG PAYMENT", style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.receivableColor,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => RepaymentWorkflowScreen(
                          preselectedParty: party,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Tally Summary Cards
          Text(
            "FINANCIAL TALLY SUMMARY",
            style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
          ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.6,
            children: [
              _buildSummaryCard("Active Loans", activeLoans.length.toString(), Icons.folder_open, AppTheme.accentCyan),
              _buildSummaryCard("Closed Loans", closedLoans.length.toString(), Icons.folder_zip_outlined, AppTheme.closedColor),
              _buildSummaryCard("Net Principal", formatter.format(principal.abs()), Icons.currency_rupee, principal >= 0 ? AppTheme.receivableColor : AppTheme.payableColor),
              _buildSummaryCard("Interest Due", formatter.format(interest.abs()), Icons.percent, AppTheme.interestColor),
            ],
          ),
          const SizedBox(height: 24),

          // WhatsApp Reminder Presets
          _buildWhatsAppReminderPresets(context, party, financials, formatter),

          // Profile Details Card
          _buildProfileDetailsCard(context, ref, userId, party),
        ],
      ),
    );
  }

  Widget _buildTrustScoreCard(PartyFinancials financials) {
    Color riskColor;
    String riskLabel;
    
    switch (financials.riskLevel) {
      case RiskLevel.low:
        riskColor = AppTheme.receivableColor;
        riskLabel = "LOW RISK";
        break;
      case RiskLevel.medium:
        riskColor = AppTheme.interestColor;
        riskLabel = "MEDIUM RISK";
        break;
      case RiskLevel.high:
        riskColor = AppTheme.payableColor;
        riskLabel = "HIGH RISK";
        break;
      case RiskLevel.critical:
        riskColor = AppTheme.overdueColor;
        riskLabel = "CRITICAL RISK";
        break;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "CUSTOMER TRUST & RISK PROFILE",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: riskColor.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: riskColor.withOpacity(0.2)),
                ),
                child: Text(
                  riskLabel,
                  style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: riskColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 60,
                height: 60,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 54,
                        height: 54,
                        child: CircularProgressIndicator(
                          value: financials.trustScore / 100.0,
                          color: riskColor,
                          backgroundColor: const Color(0xFF1E293B),
                          strokeWidth: 5,
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        financials.trustScore.toStringAsFixed(0),
                        style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    )
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Trust Index Score",
                      style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      "Based on repayment delay times, success rates, and outstanding overdues.",
                      style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                    )
                  ],
                ),
              )
            ],
          ),
          if (financials.trustDeductions.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Divider(color: Color(0xFF1E293B), height: 1),
            const SizedBox(height: 12),
            Text(
              "TRUST DEDUCTION BREAKDOWN:",
              style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
            ),
            const SizedBox(height: 8),
            ...financials.trustDeductions.map((deduction) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 12, color: AppTheme.payableColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      deduction,
                      style: GoogleFonts.outfit(fontSize: 11, color: Colors.white.withOpacity(0.85)),
                    ),
                  ),
                ],
              ),
            )),
          ],
        ],
      ),
    );
  }

  Widget _buildPredictiveInsightsCard(PartyFinancials financials) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.accentTeal.withOpacity(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, color: AppTheme.accentCyan, size: 16),
              const SizedBox(width: 8),
              Text(
                "PREDICTIVE AI BEHAVIOUR RECOMMENDATION",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.accentCyan, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            financials.predictiveInsight,
            style: GoogleFonts.outfit(fontSize: 12, color: Colors.white, height: 1.35),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Average Repayment Cycle:", style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
              Text(
                "${financials.averageRepaymentTimeDays} Days",
                style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Loan Completion Success Rate:", style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
              Text(
                "${(financials.loanSuccessRate * 100).toStringAsFixed(0)}%",
                style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRelationshipHistoryCard(PartyFinancials financials, NumberFormat formatter) {
    final now = DateTime.now();
    final difference = now.difference(financials.customerSince).inDays;
    String tenureText = "";
    if (difference < 30) {
      tenureText = "$difference Days";
    } else if (difference < 365) {
      final months = (difference / 30).floor();
      tenureText = "$months Month(s)";
    } else {
      final years = (difference / 365).floor();
      final months = ((difference % 365) / 30).floor();
      tenureText = "$years Yr $months Mo";
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.handshake_outlined, color: AppTheme.accentTeal, size: 16),
              const SizedBox(width: 8),
              Text(
                "RELATIONSHIP HISTORY METRICS",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Tenure", style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                    const SizedBox(height: 4),
                    Text(tenureText, style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                  ],
                ),
              ),
              Container(width: 1, height: 30, color: AppTheme.dividerColor),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Total Credit", style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                    const SizedBox(height: 4),
                    Text(formatter.format(financials.totalCreditExtended), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.receivableColor)),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Container(width: 1, height: 30, color: AppTheme.dividerColor),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Interest Earned", style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
                    const SizedBox(height: 4),
                    Text(formatter.format(financials.totalInterestEarned), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.interestColor)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLendingGuardCard(PartyFinancials financials, NumberFormat formatter) {
    Color shieldColor;
    IconData shieldIcon;
    switch (financials.lendingRecommendation) {
      case "Safe":
        shieldColor = AppTheme.receivableColor;
        shieldIcon = Icons.gpp_good;
        break;
      case "Caution":
        shieldColor = AppTheme.interestColor;
        shieldIcon = Icons.gpp_maybe;
        break;
      default:
        shieldColor = AppTheme.payableColor;
        shieldIcon = Icons.gpp_bad;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: shieldColor.withOpacity(0.15), width: 1.5),
        boxShadow: AppTheme.getGlowShadow(shieldColor, opacity: 0.03),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(shieldIcon, color: shieldColor, size: 20),
              const SizedBox(width: 8),
              Text(
                "LENDING GUARD SHIELD",
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  color: shieldColor,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            "Should I lend more money to this customer?",
            style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Recommendation:",
                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: shieldColor.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: shieldColor.withOpacity(0.2)),
                ),
                child: Text(
                  financials.lendingRecommendation.toUpperCase(),
                  style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: shieldColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Recommended Credit Limit:",
                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.9)),
              ),
              Text(
                financials.lendingRecommendation == "Reject" 
                    ? "₹ 0 (Lending Blocked)"
                    : formatter.format(financials.recommendedCreditLimit),
                style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: shieldColor),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 10),
          Text(
            financials.lendingRecommendationReason,
            style: GoogleFonts.outfit(fontSize: 11, color: Colors.white.withOpacity(0.85), height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildRecoveryForecastCard(PartyFinancials financials, NumberFormat formatter) {
    final double recoveryProb = financials.recoveryProbability;
    Color probColor = recoveryProb >= 75
        ? AppTheme.receivableColor
        : recoveryProb >= 50
            ? AppTheme.interestColor
            : AppTheme.payableColor;

    final String dateStr = DateFormat('dd MMM yyyy').format(financials.expectedRecoveryDate);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.analytics_outlined, color: AppTheme.accentTeal, size: 16),
              const SizedBox(width: 8),
              Text(
                "LOAN RECOVERY FORECAST",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              SizedBox(
                width: 60,
                height: 60,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 52,
                        height: 52,
                        child: CircularProgressIndicator(
                          value: recoveryProb / 100.0,
                          color: probColor,
                          backgroundColor: const Color(0xFF1E293B),
                          strokeWidth: 5,
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        "${recoveryProb.toStringAsFixed(0)}%",
                        style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    )
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Recovery Probability Score",
                      style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Answers: \"Will I recover my money?\" "
                      "${recoveryProb >= 75 ? 'Highly likely recovery.' : recoveryProb >= 50 ? 'Moderate recovery delays expected.' : 'High probability of payment default.'}",
                      style: TextStyle(fontSize: 9, color: AppTheme.textSecondary, height: 1.25),
                    )
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Expected Recovery Date", style: TextStyle(fontSize: 9, color: AppTheme.textSecondary)),
                  const SizedBox(height: 2),
                  Text(dateStr, style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text("Collection Success Rate", style: TextStyle(fontSize: 9, color: AppTheme.textSecondary)),
                  const SizedBox(height: 2),
                  Text(
                    "${financials.collectionSuccessRate.toStringAsFixed(0)}% Repaid",
                    style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.receivableColor),
                  ),
                ],
              ),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildRelationshipFollowUpCard(PartyFinancials financials, NumberFormat formatter) {
    final String followUpDateStr = DateFormat('dd MMM yyyy').format(financials.nextScheduledFollowUpDate);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.history_edu_outlined, color: AppTheme.accentTeal, size: 16),
              const SizedBox(width: 8),
              Text(
                "CUSTOMER RELATIONSHIP & BEHAVIOR NOTES",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            financials.relationshipNotes,
            style: GoogleFonts.outfit(fontSize: 11, color: Colors.white.withOpacity(0.9), height: 1.35),
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.calendar_month, color: AppTheme.accentCyan, size: 16),
              const SizedBox(width: 8),
              Text(
                "SMART FOLLOW-UP SCHEDULE",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.accentCyan, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("Next Follow-up Date:", style: TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              Text(
                followUpDateStr,
                style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            "Suggested Recovery Action:\n${financials.nextScheduledFollowUpAction}",
            style: GoogleFonts.outfit(fontSize: 11, color: Colors.white.withOpacity(0.95), height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildWhatsAppReminderPresets(BuildContext context, Party party, PartyFinancials financials, NumberFormat formatter) {
    if (party.phone.isEmpty) {
      return const SizedBox.shrink();
    }

    // Presets definitions
    final friendlyMsg = "Gentle Greetings ${party.name},\n"
        "Hope your business is running smoothly. This is a friendly update regarding your active accounts with us. "
        "Total outstanding is ${formatter.format(financials.outstandingAmount)}. "
        "Whenever convenient, please verify your ledger statements in the app. Let us know if you need any adjustments. Thank you!";

    final dueMsg = "Reminder: Account Payment Due\n"
        "Dear ${party.name},\n"
        "We are writing to remind you that payments on your active loan balances are approaching their scheduled due date. "
        "Outstanding: ${formatter.format(financials.outstandingAmount)}.\n"
        "Please arrange for settlement or reach out to us if you need to coordinate repayment terms. Thank you!";

    final urgentMsg = "URGENT Recovery Action Required\n"
        "Dear ${party.name},\n"
        "Your account is currently flagged as having past due loans. Total overdue outstanding balance is ${formatter.format(financials.outstandingAmount)}.\n"
        "Please process the repayment immediately to prevent trust index deductions and suspension of additional credit facilities. "
        "Contact us immediately to confirm payment completion.";

    void copyAndAlert(String text, String presetName) async {
      if (party.phone.isEmpty) {
        Clipboard.setData(ClipboardData(text: text));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("$presetName reminder copied! Paste on WhatsApp chat."),
            backgroundColor: AppTheme.receivableColor,
          ),
        );
        return;
      }

      final cleanPhone = party.phone.replaceAll(RegExp(r'[^0-9]'), '');
      final Uri whatsappSchemeUri = Uri.parse("whatsapp://send?phone=$cleanPhone&text=${Uri.encodeComponent(text)}");
      final Uri whatsappWebUri = Uri.parse("https://wa.me/$cleanPhone?text=${Uri.encodeComponent(text)}");

      try {
        bool launched = await launchUrl(whatsappSchemeUri);
        if (!launched) {
          launched = await launchUrl(whatsappWebUri, mode: LaunchMode.externalApplication);
        }
        
        if (launched) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Opening WhatsApp with $presetName reminder..."),
              backgroundColor: AppTheme.receivableColor,
            ),
          );
        } else {
          throw Exception("Launch failed");
        }
      } catch (e) {
        Clipboard.setData(ClipboardData(text: text));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Could not launch WhatsApp. Copied $presetName template instead."),
            backgroundColor: AppTheme.payableColor,
          ),
        );
      }
    }

    return Container(
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sms_outlined, color: AppTheme.accentTeal, size: 16),
              const SizedBox(width: 8),
              Text(
                "WHATSAPP REMINDER PRESETS",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            "What should the merchant do next?\n"
            "Select and copy a communication template to follow up on outstanding receivables via WhatsApp.",
            style: GoogleFonts.outfit(fontSize: 11, color: AppTheme.textSecondary, fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => copyAndAlert(friendlyMsg, "Friendly"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentTeal.withOpacity(0.15),
                    foregroundColor: AppTheme.accentCyan,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: Text("FRIENDLY", style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => copyAndAlert(dueMsg, "Due"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentTeal.withOpacity(0.15),
                    foregroundColor: AppTheme.accentCyan,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: Text("DUE DATE", style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => copyAndAlert(urgentMsg, "Urgent"),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.payableColor.withOpacity(0.15),
                    foregroundColor: AppTheme.payableColor,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: Text("URGENT", style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildSummaryCard(String title, String val, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title.toUpperCase(),
                style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, fontWeight: FontWeight.w600, letterSpacing: 0.5),
              ),
              Icon(icon, size: 16, color: color),
            ],
          ),
          const Spacer(),
          Text(
            val,
            style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileDetailsCard(BuildContext context, WidgetRef ref, String userId, Party party) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.contact_phone_outlined, size: 16, color: AppTheme.accentTeal),
                  const SizedBox(width: 8),
                  Text(
                    "CONTACT & PROFILE INFO",
                    style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 18, color: AppTheme.accentCyan),
                onPressed: () => _showEditProfileModal(context, ref, userId, party),
                tooltip: "Edit Profile Info",
                constraints: const BoxConstraints(),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildProfileInfoItem("Name", party.name, Icons.person_outline),
          const Divider(color: Color(0xFF1E293B), height: 24),
          _buildProfileInfoItem("Phone", party.phone.isNotEmpty ? party.phone : "No Phone Linked", Icons.phone_android_outlined),
          if (party.address.isNotEmpty) ...[
            const Divider(color: Color(0xFF1E293B), height: 24),
            _buildProfileInfoItem("Address", party.address, Icons.location_on_outlined),
          ],
          if (party.notes.isNotEmpty) ...[
            const Divider(color: Color(0xFF1E293B), height: 24),
            _buildProfileInfoItem("Notes", party.notes, Icons.notes_outlined),
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    if (party.phone.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("No phone number linked to this customer."), backgroundColor: Colors.redAccent),
                      );
                      return;
                    }
                    final cleanPhone = party.phone.replaceAll(RegExp(r'[^0-9+]'), '');
                    final Uri launchUri = Uri(scheme: 'tel', path: cleanPhone);
                    try {
                      if (await canLaunchUrl(launchUri)) {
                        await launchUrl(launchUri);
                      } else {
                        throw Exception();
                      }
                    } catch (e) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text("Could not open dialer automatically: ${party.phone}"), backgroundColor: Colors.redAccent),
                      );
                    }
                  },
                  icon: const Icon(Icons.phone, size: 16, color: AppTheme.accentTeal),
                  label: Text("CALL CUSTOMER", style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AppTheme.accentTeal.withOpacity(0.3)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showEditProfileModal(BuildContext context, WidgetRef ref, String userId, Party party) {
    final formKey = GlobalKey<FormState>();
    final phoneController = TextEditingController(text: party.phone);
    final addressController = TextEditingController(text: party.address);
    final notesController = TextEditingController(text: party.notes);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
            top: 20,
            left: 20,
            right: 20,
          ),
          decoration: const BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    "Edit Customer Profile",
                    style: GoogleFonts.outfit(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  
                  // Phone input
                  TextFormField(
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                    style: GoogleFonts.outfit(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: "Phone Number",
                      prefixIcon: Icon(Icons.phone, color: AppTheme.accentTeal),
                    ),
                    validator: (val) {
                      if (val != null && val.isNotEmpty && val.length < 10) {
                        return "Please enter a valid phone number";
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  
                  // Address input
                  TextFormField(
                    controller: addressController,
                    maxLines: 2,
                    style: GoogleFonts.outfit(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: "Address",
                      prefixIcon: Icon(Icons.location_on, color: AppTheme.accentTeal),
                    ),
                  ),
                  const SizedBox(height: 16),
                  
                  // Notes input
                  TextFormField(
                    controller: notesController,
                    maxLines: 2,
                    style: GoogleFonts.outfit(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: "Notes / Business details",
                      prefixIcon: Icon(Icons.notes, color: AppTheme.accentTeal),
                    ),
                  ),
                  const SizedBox(height: 24),
                  
                  // Actions row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(
                          "Cancel",
                          style: GoogleFonts.outfit(color: AppTheme.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.accentCyan,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () async {
                          if (formKey.currentState!.validate()) {
                            final phone = phoneController.text.trim();
                            final address = addressController.text.trim();
                            final notes = notesController.text.trim();
                            
                            // Show loading dialog
                            showDialog(
                              context: context,
                              barrierDismissible: false,
                              builder: (context) => const Center(
                                child: CircularProgressIndicator(color: AppTheme.accentTeal),
                              ),
                            );

                            try {
                              final firestoreService = ref.read(firestoreServiceProvider);
                              await firestoreService.updatePartyDetails(
                                userId,
                                party.id,
                                phone: phone,
                                address: address,
                                notes: notes,
                              );
                              
                              // Pop loading
                              if (context.mounted) Navigator.pop(context);
                              // Pop modal
                              if (context.mounted) Navigator.pop(context);
                              
                              // Show success snackbar
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text("Profile for '${party.name}' updated successfully!"),
                                    backgroundColor: AppTheme.receivableColor,
                                  ),
                                );
                              }
                            } catch (e) {
                              // Pop loading
                              if (context.mounted) Navigator.pop(context);
                              
                              // Show error snackbar
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text("Error updating profile: $e"),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            }
                          }
                        },
                        child: Text(
                          "Save Profile",
                          style: GoogleFonts.outfit(
                            fontWeight: FontWeight.bold,
                            color: Colors.black,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProfileInfoItem(String title, String val, IconData icon) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppTheme.textSecondary),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(fontSize: 10, color: AppTheme.textSecondary)),
            const SizedBox(height: 2),
            Text(val, style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
          ],
        )
      ],
    );
  }

  Widget _buildLoansTab(
    BuildContext context,
    List<Loan> activeLoans,
    List<Loan> closedLoans,
    Map<String, List<Payment>> paymentsByLoan,
    NumberFormat formatter,
  ) {
    if (activeLoans.isEmpty && closedLoans.isEmpty) {
      return _buildEmptyState(
        "No Active or Closed Loans",
        "Tap the button below to register a new money lending or borrowing entry.",
        Icons.folder_off_outlined,
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => ManualEntryScreen(
                prefilledPartyName: party.name,
              ),
            ),
          );
        },
        buttonText: "Create New Loan",
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (activeLoans.isNotEmpty) ...[
          _buildTabSectionHeader("Active Loans", "${activeLoans.length} active"),
          const SizedBox(height: 8),
          ...activeLoans.map((loan) => _buildLoanCard(context, loan, paymentsByLoan[loan.loanId] ?? [], formatter)),
          const SizedBox(height: 20),
        ],
        if (closedLoans.isNotEmpty) ...[
          _buildTabSectionHeader("Closed / Settled Loans", "${closedLoans.length} closed"),
          const SizedBox(height: 8),
          ...closedLoans.map((loan) => _buildLoanCard(context, loan, paymentsByLoan[loan.loanId] ?? [], formatter)),
        ],
      ],
    );
  }

  Widget _buildTabSectionHeader(String title, String subtitle) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(subtitle, style: GoogleFonts.outfit(fontSize: 11, color: AppTheme.textSecondary)),
      ],
    );
  }

  Widget _buildLoanCard(BuildContext context, Loan loan, List<Payment> payments, NumberFormat formatter) {
    final interest = InterestCalculator.calculateInterest(loan, payments);
    final totalDue = loan.remainingPrincipal + interest;
    final startStr = DateFormat('dd MMM yy').format(loan.startDate);
    
    Color statusColor;
    if (!loan.isActive) {
      statusColor = AppTheme.closedColor;
    } else {
      statusColor = loan.isLent ? AppTheme.receivableColor : AppTheme.payableColor;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => LoanDetailScreen(loan: loan, party: party)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.08),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  loan.isLent ? Icons.arrow_upward : Icons.arrow_downward,
                  color: statusColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Principal: ${formatter.format(loan.principal)}",
                      style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Start: $startStr • ${loan.interestRate}% (${loan.interestType == 'monthly_simple' ? 'Monthly' : loan.interestType == 'flat' ? 'Flat' : 'Annual'})",
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    if (loan.isActive) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Builder(
                            builder: (context) {
                              final health = BiEngine.calculateLoanHealthScore(loan, payments);
                              final double healthScore = health['score'] as double;
                              final String healthLabel = health['label'] as String;
                              final String healthColorKey = health['color'] as String;
                              
                              Color healthColor;
                              if (healthColorKey == 'emerald') {
                                healthColor = AppTheme.receivableColor;
                              } else if (healthColorKey == 'teal') {
                                healthColor = AppTheme.accentTeal;
                              } else if (healthColorKey == 'amber') {
                                healthColor = AppTheme.interestColor;
                              } else if (healthColorKey == 'coral') {
                                healthColor = AppTheme.payableColor;
                              } else {
                                healthColor = AppTheme.closedColor;
                              }
                              
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: healthColor.withOpacity(0.08),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: healthColor.withOpacity(0.2)),
                                ),
                                child: Text(
                                  "Health: ${healthScore.toStringAsFixed(0)} ($healthLabel)",
                                  style: GoogleFonts.outfit(fontSize: 8, fontWeight: FontWeight.bold, color: healthColor),
                                ),
                              );
                            }
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatter.format(totalDue),
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "+${formatter.format(interest)} Int",
                    style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.interestColor, fontWeight: FontWeight.bold),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineTab(List<LedgerEntry> entries, NumberFormat formatter) {
    if (entries.isEmpty) {
      return _buildEmptyState(
        "Timeline is Empty",
        "There are no transaction records or loan creations listed for this customer.",
        Icons.history_toggle_off,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        
        IconData icon;
        Color color;
        if (entry.type == "loan_created") {
          icon = Icons.add_circle_outline;
          color = AppTheme.accentTeal;
        } else if (entry.type == "repayment") {
          icon = Icons.check_circle_outline;
          color = AppTheme.receivableColor;
        } else if (entry.type == "loan_closed") {
          icon = Icons.assignment_turned_in;
          color = AppTheme.payableColor;
        } else {
          icon = Icons.swap_horiz;
          color = AppTheme.accentCyan;
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.08),
                    shape: BoxShape.circle,
                    border: Border.all(color: color.withOpacity(0.2), width: 1.5),
                  ),
                  child: Icon(icon, color: color, size: 16),
                ),
                if (index < entries.length - 1)
                  Container(
                    width: 2,
                    height: 48,
                    color: const Color(0xFF1E293B),
                  ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.darkCard,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withOpacity(0.02)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry.description, style: GoogleFonts.outfit(fontSize: 13, color: Colors.white, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 2),
                          Text(
                            "${entry.type.replaceAll('_', ' ').toUpperCase()} • ${DateFormat('dd MMM yyyy').format(entry.createdAt)}",
                            style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    if (entry.amount > 0)
                      Text(
                        formatter.format(entry.amount),
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: entry.type == "repayment" ? AppTheme.receivableColor : Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAnalyticsTab(
    List<Loan> loans,
    Map<String, List<Payment>> paymentsByLoan,
    NumberFormat formatter,
  ) {
    if (loans.isEmpty) {
      return _buildEmptyState(
        "Analytics Unavailable",
        "We need active or closed loans to compute distributions and payment curves.",
        Icons.analytics_outlined,
      );
    }

    // 1. Calculate active vs closed counts
    final activeCount = loans.where((l) => l.isActive).length.toDouble();
    final closedCount = loans.where((l) => !l.isActive).length.toDouble();
    
    // 2. Calculate Receivable vs Payable Principal
    double lentPrincipal = 0;
    double borrowedPrincipal = 0;
    for (final l in loans) {
      if (l.isLent) {
        lentPrincipal += l.principal;
      } else {
        borrowedPrincipal += l.principal;
      }
    }

    // 3. Compute interest breakdowns
    double totalInterest = 0;
    for (final l in loans) {
      final payments = paymentsByLoan[l.loanId] ?? [];
      totalInterest += InterestCalculator.calculateInterest(l, payments);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Donut Chart: Loan Distribution
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppTheme.darkCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(0.02)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("LOAN STATUS DISTRIBUTION", style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8)),
                const SizedBox(height: 24),
                Row(
                  children: [
                    SizedBox(
                      width: 110,
                      height: 110,
                      child: CustomPaint(
                        painter: DonutChartPainter(
                          values: [activeCount, closedCount],
                          colors: const [AppTheme.accentCyan, AppTheme.closedColor],
                          labels: const ["Active", "Closed"],
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildLegendRow("Active Loans", activeCount.toInt().toString(), AppTheme.accentCyan),
                          const SizedBox(height: 12),
                          _buildLegendRow("Closed Loans", closedCount.toInt().toString(), AppTheme.closedColor),
                        ],
                      ),
                    )
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Bar Chart: Interest vs Principal Breakdown
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppTheme.darkCard,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(0.02)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("FINANCIAL COMPONENT ANALYSIS", style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8)),
                const SizedBox(height: 24),
                SizedBox(
                  height: 160,
                  child: CustomPaint(
                    painter: BarChartPainter(
                      values: [lentPrincipal, borrowedPrincipal, totalInterest],
                      labels: const ["Lent", "Borrowed", "Interest Accrued"],
                      barColor: AppTheme.accentTeal,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Divider(color: Color(0xFF1E293B), height: 1),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text("Total Interest Accrued", style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                    Text(formatter.format(totalInterest), style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.interestColor)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendRow(String title, String count, Color color) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: const TextStyle(fontSize: 12, color: Colors.white))),
        Text(count, style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white)),
      ],
    );
  }

  Widget _buildEmptyState(String title, String subtitle, IconData icon, {VoidCallback? onPressed, String? buttonText}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 48.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 48, color: AppTheme.textSecondary.withOpacity(0.5)),
          const SizedBox(height: 16),
          Text(title, style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
          if (onPressed != null && buttonText != null) ...[
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: onPressed,
              child: Text(buttonText),
            ),
          ],
        ],
      ),
    );
  }

  void _copyLedgerSummary(
    BuildContext context,
    double balance,
    double interest,
    double total,
    bool isReceivable,
    NumberFormat formatter,
  ) {
    final text = "Smart Vyapaar Ledger AI Report\n"
        "--------------------------------\n"
        "Party: ${party.name}\n"
        "Principal Balance: ${formatter.format(balance.abs())} (${isReceivable ? 'Receivable' : 'Payable'})\n"
        "Accrued Interest: ${formatter.format(interest.abs())}\n"
        "--------------------------------\n"
        "Total Outstanding: ${formatter.format(total.abs())}\n\n"
        "Please clear the outstanding balance. Thank you!";
    
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Ledger summary copied to clipboard! Share on WhatsApp."),
        backgroundColor: AppTheme.receivableColor,
      ),
    );
  }

  void _handleDeleteParty(
    BuildContext context,
    WidgetRef ref,
    String userId,
    double runningBalance,
    double netInterest,
    double outstandingTotal,
  ) {
    // Epsilon comparison for floating points to check if outstandingTotal is effectively zero
    final isSettled = outstandingTotal.abs() < 0.01;

    if (!isSettled) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppTheme.darkCard,
          title: Text(
            "Cannot Delete Customer",
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white),
          ),
          content: Text(
            "This customer has an outstanding balance of ₹ ${outstandingTotal.toStringAsFixed(2)}. The outstanding balance must be fully settled (₹0) before deleting the customer.",
            style: GoogleFonts.outfit(color: AppTheme.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                "OK",
                style: GoogleFonts.outfit(color: AppTheme.accentCyan, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
      return;
    }

    // Confirm deletion
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.darkCard,
        title: Text(
          "Delete Customer?",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white),
        ),
        content: Text(
          "Are you sure you want to delete ${party.name}? This will permanently delete this customer along with all their active/closed loans, payments, and ledger entries. This action cannot be undone.",
          style: GoogleFonts.outfit(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              "Cancel",
              style: GoogleFonts.outfit(color: AppTheme.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              // Close confirmation dialog
              Navigator.pop(context);

              // Show loading dialog
              showDialog(
                context: context,
                barrierDismissible: false,
                builder: (context) => const Center(
                  child: CircularProgressIndicator(color: AppTheme.accentTeal),
                ),
              );

              try {
                final firestoreService = ref.read(firestoreServiceProvider);
                await firestoreService.deleteParty(userId, party.id);
                
                // Close loading dialog
                if (context.mounted) Navigator.pop(context);
                // Close PartyDetailScreen
                if (context.mounted) Navigator.pop(context);
                
                // Show success snackbar
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: AppTheme.receivableColor,
                      content: Text(
                        "Customer '${party.name}' deleted successfully.",
                        style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  );
                }
              } catch (e) {
                // Close loading dialog
                if (context.mounted) Navigator.pop(context);
                
                // Show error snackbar
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: Colors.redAccent,
                      content: Text(
                        "Error deleting customer: $e",
                        style: GoogleFonts.outfit(color: Colors.white),
                      ),
                    ),
                  );
                }
              }
            },
            child: Text(
              "Delete",
              style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}

// Donut Chart Custom Painter
class DonutChartPainter extends CustomPainter {
  final List<double> values;
  final List<Color> colors;
  final List<String> labels;

  DonutChartPainter({
    required this.values,
    required this.colors,
    required this.labels,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double total = values.fold(0, (sum, val) => sum + val);
    if (total == 0) {
      // Paint an empty grey donut if values are 0
      final center = Offset(size.width / 2, size.height / 2);
      final radius = math.min(size.width, size.height) / 2;
      final strokeWidth = radius * 0.3;
      final paintRadius = radius - (strokeWidth / 2);
      final paint = Paint()
        ..color = const Color(0xFF1E293B)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawCircle(center, paintRadius, paint);
      return;
    }

    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;
    final strokeWidth = radius * 0.3;
    final paintRadius = radius - (strokeWidth / 2);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.butt;

    double startAngle = -math.pi / 2;

    for (int i = 0; i < values.length; i++) {
      if (values[i] == 0) continue;
      final sweepAngle = (values[i] / total) * 2 * math.pi;
      paint.color = colors[i];
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: paintRadius),
        startAngle,
        sweepAngle,
        false,
        paint,
      );
      startAngle += sweepAngle;
    }
  }

  @override
  bool shouldRepaint(covariant DonutChartPainter oldDelegate) => true;
}

// Bar Chart Custom Painter
class BarChartPainter extends CustomPainter {
  final List<double> values;
  final List<String> labels;
  final Color barColor;

  BarChartPainter({
    required this.values,
    required this.labels,
    required this.barColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final maxVal = values.reduce(math.max);
    if (maxVal == 0) return;

    final double width = size.width;
    final double height = size.height;
    final double padding = 20.0;
    final double chartHeight = height - padding - 10.0;
    
    final int barCount = values.length;
    final double spacing = 20.0;
    final double totalSpacing = spacing * (barCount - 1);
    final double barWidth = (width - totalSpacing) / barCount;

    final paint = Paint()
      ..color = barColor
      ..style = PaintingStyle.fill;

    final linePaint = Paint()
      ..color = Colors.white.withOpacity(0.08)
      ..strokeWidth = 1.0;

    // Draw horizontal grid lines
    for (int i = 1; i <= 4; i++) {
      final double y = chartHeight * (1 - i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(width, y), linePaint);
    }

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
    );

    for (int i = 0; i < barCount; i++) {
      final double val = values[i];
      final double normalizedHeight = (val / maxVal) * chartHeight;
      final double x = i * (barWidth + spacing);
      final double y = chartHeight - normalizedHeight;

      // Draw rounded bar
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, y, barWidth, normalizedHeight),
        topLeft: const Radius.circular(6),
        topRight: const Radius.circular(6),
      );
      canvas.drawRRect(rect, paint);

      // Draw label
      textPainter.text = TextSpan(
        text: labels[i],
        style: TextStyle(
          color: Colors.white.withOpacity(0.5),
          fontSize: 9,
          fontFamily: GoogleFonts.outfit().fontFamily,
        ),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(x + (barWidth - textPainter.width) / 2, chartHeight + 4),
      );
    }
  }

  @override
  bool shouldRepaint(covariant BarChartPainter oldDelegate) => true;
}
