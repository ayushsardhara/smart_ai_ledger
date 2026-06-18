import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'dart:math' as math;
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../models/party.dart';
import '../../core/utils/bi_engine.dart';
import '../auth/auth_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../manual_entry/repayment_workflow_screen.dart';

class LoanDetailScreen extends ConsumerWidget {
  final Loan loan;
  final Party party;

  const LoanDetailScreen({Key? key, required this.loan, required this.party}) : super(key: key);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final firestoreService = ref.watch(firestoreServiceProvider);
    final userId = ref.watch(authServiceProvider).currentUserId ?? '';
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Text(
          "Loan Information",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
        ),
      ),
      body: StreamBuilder<List<Payment>>(
        stream: firestoreService.getPaymentsForLoanStream(userId, loan.loanId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal));
          }

          final payments = snapshot.data ?? [];
          final interestAccrued = InterestCalculator.calculateInterest(loan, payments);
          final double amountPaid = loan.principal - loan.remainingPrincipal;
          final double totalOutstanding = loan.remainingPrincipal + interestAccrued;
          final percentSettled = loan.principal > 0 ? (amountPaid / loan.principal) : 0.0;

          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Premium Interactive Progress Ring & Stats Header
                _buildSummaryInteractiveHeader(interestAccrued, totalOutstanding, percentSettled, amountPaid, payments, currencyFormatter),
                const SizedBox(height: 24),

                // Loan details parameters list
                Text(
                  "Loan Configuration Parameters",
                  style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const SizedBox(height: 12),
                _buildParametersList(currencyFormatter),
                const SizedBox(height: 28),

                // Repayments Timeline
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "Applied Repayments Timeline",
                      style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    if (loan.isActive)
                      TextButton.icon(
                        icon: const Icon(Icons.add, size: 16, color: AppTheme.accentCyan),
                        label: Text(
                          "Add Repayment",
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: AppTheme.accentCyan, fontSize: 12),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => RepaymentWorkflowScreen(
                                preselectedParty: party,
                                preselectedLoan: loan,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildPaymentsTimeline(payments, currencyFormatter),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSummaryInteractiveHeader(
    double interest,
    double outstanding,
    double percent,
    double amountPaid,
    List<Payment> payments,
    NumberFormat formatter,
  ) {
    final health = BiEngine.calculateLoanHealthScore(loan, payments);
    final double healthScore = health['score'] as double;
    final String healthLabel = health['label'] as String;
    final String healthColorKey = health['color'] as String;
    final String healthAction = health['action'] as String;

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

    Color statusColor;
    if (!loan.isActive) {
      statusColor = AppTheme.closedColor;
    } else {
      statusColor = loan.isLent ? AppTheme.receivableColor : AppTheme.payableColor;
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withOpacity(0.04)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("LENT PRINCIPAL", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, letterSpacing: 0.5)),
                  const SizedBox(height: 4),
                  Text(
                    formatter.format(loan.principal),
                    style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: statusColor.withOpacity(0.2)),
                ),
                child: Text(
                  loan.status.toUpperCase(),
                  style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: statusColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          
          // Repayment Progress Ring Wrapper
          Row(
            children: [
              SizedBox(
                width: 120,
                height: 120,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 110,
                        height: 110,
                        child: CustomPaint(
                          painter: RepaymentProgressRingPainter(
                            percentage: percent,
                            baseColor: const Color(0xFF1E293B),
                            progressColor: AppTheme.accentTeal,
                          ),
                        ),
                      ),
                    ),
                    Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            "${(percent * 100).toStringAsFixed(0)}%",
                            style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white),
                          ),
                          Text(
                            "Paid",
                            style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("TOTAL OUTSTANDING DUE", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, letterSpacing: 0.5)),
                    const SizedBox(height: 4),
                    Text(
                      formatter.format(outstanding),
                      style: GoogleFonts.outfit(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: loan.isLent ? AppTheme.receivableColor : AppTheme.payableColor,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text("Paid Principal:", style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                        Text(formatter.format(amountPaid), style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text("Interest Accrued:", style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
                        Text(formatter.format(interest), style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.accentCyan)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF1E293B), height: 1),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  children: [
                    Center(
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: CircularProgressIndicator(
                          value: healthScore / 100.0,
                          color: healthColor,
                          backgroundColor: const Color(0xFF1E293B),
                          strokeWidth: 4,
                        ),
                      ),
                    ),
                    Center(
                      child: Text(
                        healthScore.toStringAsFixed(0),
                        style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    )
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          "LOAN HEALTH: ",
                          style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                        ),
                        Text(
                          healthLabel.toUpperCase(),
                          style: GoogleFonts.outfit(fontSize: 9, color: healthColor, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      healthAction,
                      style: GoogleFonts.outfit(fontSize: 11, color: Colors.white.withOpacity(0.9), height: 1.3),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildParametersList(NumberFormat formatter) {
    final startStr = DateFormat('dd MMM yyyy').format(loan.startDate);
    final dueStr = loan.dueDate != null ? DateFormat('dd MMM yyyy').format(loan.dueDate!) : "No Due Date";

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        children: [
          _buildParamTile("Interest Rate", "${loan.interestRate}%", Icons.percent),
          const Divider(color: Color(0xFF1E293B), height: 1),
          _buildParamTile("Interest Calculation", loan.interestType.replaceAll('_', ' ').toUpperCase(), Icons.calculate),
          const Divider(color: Color(0xFF1E293B), height: 1),
          _buildParamTile("Start Date (Given)", startStr, Icons.calendar_today),
          const Divider(color: Color(0xFF1E293B), height: 1),
          _buildParamTile("Due Date", dueStr, Icons.lock_clock),
          const Divider(color: Color(0xFF1E293B), height: 1),
          _buildParamTile("Flow Direction", loan.isLent ? "We Lent (Receivable)" : "We Borrowed (Payable)", Icons.compare_arrows),
          if (loan.notes.isNotEmpty) ...[
            const Divider(color: Color(0xFF1E293B), height: 1),
            _buildParamTile("Notes", loan.notes, Icons.description_outlined),
          ],
        ],
      ),
    );
  }

  Widget _buildParamTile(String title, String val, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppTheme.textSecondary),
          const SizedBox(width: 12),
          Text(title, style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
          const Spacer(),
          Text(val, style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
        ],
      ),
    );
  }

  Widget _buildPaymentsTimeline(List<Payment> payments, NumberFormat formatter) {
    if (payments.isEmpty) {
      return Container(
        height: 120,
        decoration: BoxDecoration(
          color: AppTheme.darkCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.01)),
        ),
        child: const Center(
          child: Text(
            "No repayments recorded for this loan yet.",
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: payments.length,
      itemBuilder: (context, index) {
        final pm = payments[index];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: AppTheme.receivableColor.withOpacity(0.08),
              child: const Icon(Icons.arrow_downward, color: AppTheme.receivableColor, size: 18),
            ),
            title: Text(
              formatter.format(pm.amount),
              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
            ),
            subtitle: Text(
              "Paid on ${DateFormat('dd MMM yyyy').format(pm.paymentDate)}",
              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
            trailing: pm.notes.isNotEmpty 
                ? Tooltip(
                    message: pm.notes,
                    child: const Icon(Icons.info_outline, size: 18, color: AppTheme.textSecondary),
                  )
                : null,
          ),
        );
      },
    );
  }
}

// Repayment Progress Ring Custom Painter
class RepaymentProgressRingPainter extends CustomPainter {
  final double percentage;
  final Color baseColor;
  final Color progressColor;

  RepaymentProgressRingPainter({
    required this.percentage,
    required this.baseColor,
    required this.progressColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 6;
    
    final basePaint = Paint()
      ..color = baseColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8.0;

    final progressPaint = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8.0
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, basePaint);

    final sweepAngle = percentage.clamp(0.0, 1.0) * 2 * math.pi;
    if (sweepAngle > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant RepaymentProgressRingPainter oldDelegate) {
    return oldDelegate.percentage != percentage ||
        oldDelegate.baseColor != baseColor ||
        oldDelegate.progressColor != progressColor;
  }
}
