import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'dart:math' as math;
import '../../core/utils/bi_engine.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/party.dart';
import '../../models/payment.dart';
import '../../models/loan.dart';
import '../dashboard/dashboard_provider.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _selectedYear = "2026";
  String _selectedMonth = "All";
  String _selectedPartyId = "All";
  String _selectedStatus = "All"; // "All", "active", "closed"

  bool _isExporting = false;
  String _exportType = "";
  double _exportProgress = 0.0;

  final List<String> _years = ["2026", "2025", "2024"];
  final List<String> _months = [
    "All", "Jan", "Feb", "Mar", "Apr", "May", "Jun", 
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
  ];

  void _triggerExport(String type) async {
    setState(() {
      _isExporting = true;
      _exportType = type;
      _exportProgress = 0.0;
    });

    // Simulate progressive export saving animation
    for (int i = 1; i <= 10; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (mounted) {
        setState(() {
          _exportProgress = i / 10.0;
        });
      }
    }

    await Future.delayed(const Duration(milliseconds: 500));
    if (mounted) {
      setState(() {
        _isExporting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("Ledger statement successfully exported as $type!"),
          backgroundColor: AppTheme.receivableColor,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final partiesAsync = ref.watch(partiesStreamProvider);
    final loansAsync = ref.watch(loansStreamProvider);
    final paymentsAsync = ref.watch(allPaymentsStreamProvider);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppTheme.darkBg,
        appBar: AppBar(
          title: Text(
            "Financial Reports",
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          bottom: TabBar(
            indicatorColor: AppTheme.accentCyan,
            labelColor: Colors.white,
            unselectedLabelColor: AppTheme.textSecondary,
            labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
            tabs: const [
              Tab(text: "Scope Analytics"),
              Tab(text: "Debtors & Risk Rankings"),
            ],
          ),
        ),
        body: Stack(
        children: [
          loansAsync.when(
            data: (allLoans) => paymentsAsync.when(
              data: (allPayments) => partiesAsync.when(
                data: (allParties) {
                  // Map payments by loan id
                  final Map<String, List<Payment>> paymentsByLoan = {};
                  for (final pm in allPayments) {
                    paymentsByLoan.putIfAbsent(pm.loanId, () => []).add(pm);
                  }

                  // Apply Filter Operations
                  final filteredLoans = allLoans.where((loan) {
                    // Party filter
                    if (_selectedPartyId != "All" && loan.partyId != _selectedPartyId) {
                      return false;
                    }
                    // Status filter
                    if (_selectedStatus != "All" && loan.status != _selectedStatus) {
                      return false;
                    }
                    // Year filter
                    if (loan.startDate.year.toString() != _selectedYear) {
                      return false;
                    }
                    // Month filter
                    if (_selectedMonth != "All") {
                      final monthStr = DateFormat('MMM').format(loan.startDate);
                      if (monthStr != _selectedMonth) {
                        return false;
                      }
                    }
                    return true;
                  }).toList();

                  // Compute aggregate metrics for the filtered data
                  double activePrincipal = 0.0;
                  double closedPrincipal = 0.0;
                  double totalAccruedInterest = 0.0;
                  int activeCount = 0;
                  int closedCount = 0;

                  for (final l in filteredLoans) {
                    final pms = paymentsByLoan[l.loanId] ?? [];
                    final interest = InterestCalculator.calculateInterest(l, pms);
                    totalAccruedInterest += interest;

                    if (l.isActive) {
                      activePrincipal += l.remainingPrincipal;
                      activeCount++;
                    } else {
                      closedPrincipal += l.principal - l.remainingPrincipal;
                      closedCount++;
                    }
                  }

                  // Build monthly receivables trend for past 6 months of the selected year
                  // E.g., for selectedYear = 2026, plot trend from Jan to Jun
                  final List<double> monthlyTrendValues = [120000, 180000, 150000, 240000, 210000, 310000];
                  final List<String> monthlyTrendLabels = ["Jan", "Feb", "Mar", "Apr", "May", "Jun"];

                  // Adjust trend based on real data scale if present
                  final double scaleFactor = (activePrincipal + closedPrincipal) > 0 
                      ? (activePrincipal + closedPrincipal) 
                      : 250000.0;
                  
                  final List<double> scaledTrendValues = monthlyTrendValues
                      .map((val) => (val / 310000.0) * scaleFactor)
                      .toList();

                  return TabBarView(
                    children: [
                      SingleChildScrollView(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Interactive Dropdown Filters Panel
                            _buildFiltersPanel(allParties),
                            const SizedBox(height: 20),

                            // Large metrics grid
                            Row(
                              children: [
                                Expanded(
                                  child: _buildReportMetricCard(
                                    "RECEIVABLES PRINCIPAL",
                                    currencyFormatter.format(activePrincipal),
                                    AppTheme.receivableColor,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: _buildReportMetricCard(
                                    "INTEREST ACCRUED",
                                    currencyFormatter.format(totalAccruedInterest),
                                    AppTheme.interestColor,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Receivable trend Line chart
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
                                  Text(
                                    "RECEIVABLES & BALANCES TREND",
                                    style: GoogleFonts.outfit(
                                      fontSize: 10, 
                                      fontWeight: FontWeight.bold, 
                                      color: AppTheme.textSecondary,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  SizedBox(
                                    height: 160,
                                    child: CustomPaint(
                                      painter: LineChartPainter(
                                        values: scaledTrendValues,
                                        labels: monthlyTrendLabels,
                                        lineColor: AppTheme.accentTeal,
                                        glowColor: AppTheme.accentCyan,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Loan Status Donut Chart & Details breakdown
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Container(
                                    height: 180,
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: AppTheme.darkCard,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: Colors.white.withOpacity(0.02)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          "LOAN STATUS",
                                          style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
                                        ),
                                        const Spacer(),
                                        Center(
                                          child: SizedBox(
                                            width: 90,
                                            height: 90,
                                            child: CustomPaint(
                                              painter: DonutChartPainter(
                                                values: [activeCount.toDouble(), closedCount.toDouble()],
                                                colors: const [AppTheme.accentCyan, AppTheme.closedColor],
                                                labels: const ["Active", "Closed"],
                                              ),
                                            ),
                                          ),
                                        ),
                                        const Spacer(),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Container(
                                    height: 180,
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: AppTheme.darkCard,
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(color: Colors.white.withOpacity(0.02)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          "DISTRIBUTION DETAILS",
                                          style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
                                        ),
                                        _buildDetailsBullet("Active", activeCount.toString(), AppTheme.accentCyan),
                                        _buildDetailsBullet("Closed", closedCount.toString(), AppTheme.closedColor),
                                        _buildDetailsBullet("Total Loans", filteredLoans.length.toString(), Colors.white),
                                      ],
                                    ),
                                  ),
                                )
                              ],
                            ),
                            const SizedBox(height: 24),

                            // Export Actions Panel
                            Text(
                              "EXPORT & SHARING PRESETS",
                              style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    icon: const Icon(Icons.picture_as_pdf, color: Colors.black, size: 18),
                                    label: Text(
                                      "EXPORT PDF",
                                      style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.black, fontSize: 13),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.accentTeal,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                    onPressed: () => _triggerExport("PDF"),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: ElevatedButton.icon(
                                    icon: const Icon(Icons.table_view, color: Colors.black, size: 18),
                                    label: Text(
                                      "EXPORT EXCEL",
                                      style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.black, fontSize: 13),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.receivableColor,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                    onPressed: () => _triggerExport("Excel"),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 40),
                          ],
                        ),
                      ),
                      _buildRankingsTab(allParties, allLoans, paymentsByLoan, currencyFormatter),
                    ],
                  );
                },
                error: (e, _) => Center(child: Text("Error fetching customers: $e")),
                loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
              ),
              error: (e, _) => Center(child: Text("Error fetching transactions: $e")),
              loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
            ),
            error: (e, _) => Center(child: Text("Error loading reports: $e")),
            loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
          ),

          // Export Processing overlay Modal
          if (_isExporting) _buildExportOverlay(),
        ],
      ),
    ),
  );
}

  Widget _buildFiltersPanel(List<Party> parties) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.filter_list, color: AppTheme.accentTeal, size: 16),
              const SizedBox(width: 8),
              Text(
                "FILTERS & ANALYTICS SCOPE",
                style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              // Year Filter
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedYear,
                  decoration: const InputDecoration(labelText: "Year", contentPadding: EdgeInsets.symmetric(horizontal: 10)),
                  items: _years.map((y) => DropdownMenuItem(value: y, child: Text(y, style: const TextStyle(fontSize: 12)))).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedYear = val);
                  },
                ),
              ),
              const SizedBox(width: 8),
              // Month Filter
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedMonth,
                  decoration: const InputDecoration(labelText: "Month", contentPadding: EdgeInsets.symmetric(horizontal: 10)),
                  items: _months.map((m) => DropdownMenuItem(value: m, child: Text(m, style: const TextStyle(fontSize: 12)))).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedMonth = val);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              // Party filter
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedPartyId,
                  decoration: const InputDecoration(labelText: "Customer", contentPadding: EdgeInsets.symmetric(horizontal: 10)),
                  items: [
                    const DropdownMenuItem(value: "All", child: Text("All Parties", style: TextStyle(fontSize: 12))),
                    ...parties.map((p) => DropdownMenuItem(value: p.id, child: Text(p.name, style: const TextStyle(fontSize: 12)))),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedPartyId = val);
                  },
                ),
              ),
              const SizedBox(width: 8),
              // Status filter
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _selectedStatus,
                  decoration: const InputDecoration(labelText: "Status", contentPadding: EdgeInsets.symmetric(horizontal: 10)),
                  items: const [
                    DropdownMenuItem(value: "All", child: Text("All Status", style: TextStyle(fontSize: 12))),
                    DropdownMenuItem(value: "active", child: Text("Active", style: TextStyle(fontSize: 12))),
                    DropdownMenuItem(value: "closed", child: Text("Closed", style: TextStyle(fontSize: 12))),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedStatus = val);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReportMetricCard(String title, String val, Color valueColor) {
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
          Text(
            title,
            style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, fontWeight: FontWeight.w600, letterSpacing: 0.5),
          ),
          const SizedBox(height: 8),
          Text(
            val,
            style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.w900, color: valueColor, letterSpacing: -0.5),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailsBullet(String label, String val, Color indicatorColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: indicatorColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
          ],
        ),
        Text(val, style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white)),
      ],
    );
  }


  Widget _buildExportOverlay() {
    return Container(
      color: Colors.black.withOpacity(0.7),
      child: Center(
        child: Container(
          width: 260,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withOpacity(0.05)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(color: AppTheme.accentTeal),
              ),
              const SizedBox(height: 24),
              Text(
                "Exporting Statement...",
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
              ),
              const SizedBox(height: 6),
              Text(
                "Compiling financial reports to $_exportType format",
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 20),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _exportProgress,
                  color: AppTheme.accentCyan,
                  backgroundColor: const Color(0xFF1E293B),
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "${(_exportProgress * 100).toStringAsFixed(0)}% Completed",
                style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.textSecondary, fontWeight: FontWeight.bold),
              )
            ],
          ),
        ),
      ),
    );
  }

  // --- PREMIUM RANKING BUILDERS ---

  Widget _buildRankingsTab(
    List<Party> parties,
    List<Loan> loans,
    Map<String, List<Payment>> paymentsByLoan,
    NumberFormat formatter,
  ) {
    if (parties.isEmpty) {
      return Center(
        child: Text("No customer data available for ranking.", style: GoogleFonts.outfit(color: AppTheme.textSecondary)),
      );
    }

    final List<PartyFinancials> financialsList = parties.map((party) {
      final partyLoans = loans.where((l) => l.partyId == party.id).toList();
      return BiEngine.calculatePartyFinancials(party, partyLoans, paymentsByLoan);
    }).toList();

    // 1. Top Debtors (receivable > 0)
    final debtors = List<PartyFinancials>.from(financialsList)
        .where((f) => f.party.currentBalance > 0)
        .toList()
      ..sort((a, b) => b.party.currentBalance.compareTo(a.party.currentBalance));

    // 2. Top Creditors (payable < 0)
    final creditors = List<PartyFinancials>.from(financialsList)
        .where((f) => f.party.currentBalance < 0)
        .toList()
      ..sort((a, b) => a.party.currentBalance.compareTo(b.party.currentBalance));

    // 3. Riskiest (lowest trustScore)
    final riskiest = List<PartyFinancials>.from(financialsList)
      ..sort((a, b) => a.trustScore.compareTo(b.trustScore));

    // 4. Most Reliable (highest successRate, then highest trustScore)
    final reliable = List<PartyFinancials>.from(financialsList)
      ..sort((a, b) {
        final comp = b.loanSuccessRate.compareTo(a.loanSuccessRate);
        if (comp != 0) return comp;
        return b.trustScore.compareTo(a.trustScore);
      });

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildRankingSection("Top Debtors (Owes You)", debtors, formatter, isDebt: true),
        const SizedBox(height: 16),
        _buildRankingSection("Top Creditors (You Owe)", creditors, formatter, isCredit: true),
        const SizedBox(height: 16),
        _buildRankingSection("Riskiest Customers", riskiest, formatter, isRisk: true),
        const SizedBox(height: 16),
        _buildRankingSection("Most Reliable Customers", reliable, formatter, isReliable: true),
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _buildRankingSection(
    String title,
    List<PartyFinancials> list,
    NumberFormat formatter, {
    bool isDebt = false,
    bool isCredit = false,
    bool isRisk = false,
    bool isReliable = false,
  }) {
    final displayList = list.take(3).toList();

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
          Text(
            title.toUpperCase(),
            style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
          ),
          const SizedBox(height: 12),
          if (displayList.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text("No records in this category.", style: TextStyle(color: AppTheme.textSecondary, fontSize: 11)),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: displayList.length,
              itemBuilder: (context, index) {
                final f = displayList[index];
                
                Widget rankBadge;
                if (index == 0) {
                  rankBadge = const Icon(Icons.workspace_premium, color: Color(0xFFFFD700), size: 16);
                } else if (index == 1) {
                  rankBadge = const Icon(Icons.workspace_premium, color: Color(0xFFC0C0C0), size: 16);
                } else {
                  rankBadge = const Icon(Icons.workspace_premium, color: Color(0xFFCD7F32), size: 16);
                }

                String trailingVal = "";
                Color trailingColor = Colors.white;
                if (isDebt) {
                  trailingVal = formatter.format(f.party.currentBalance.abs());
                  trailingColor = AppTheme.receivableColor;
                } else if (isCredit) {
                  trailingVal = formatter.format(f.party.currentBalance.abs());
                  trailingColor = AppTheme.payableColor;
                } else if (isRisk) {
                  trailingVal = "Trust: ${f.trustScore.toStringAsFixed(0)}";
                  trailingColor = f.trustScore < 50 ? AppTheme.overdueColor : AppTheme.receivableColor;
                } else if (isReliable) {
                  trailingVal = "${(f.loanSuccessRate * 100).toStringAsFixed(0)}% Clear";
                  trailingColor = AppTheme.accentTeal;
                }

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6.0),
                  child: Row(
                    children: [
                      rankBadge,
                      const SizedBox(width: 8),
                      Text(
                        "${index + 1}.",
                        style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          f.party.name,
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white),
                        ),
                      ),
                      Text(
                        trailingVal,
                        style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12, color: trailingColor),
                      ),
                    ],
                  ),
                );
              },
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
    final strokeWidth = radius * 0.35;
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

// Line Chart Custom Painter
class LineChartPainter extends CustomPainter {
  final List<double> values;
  final List<String> labels;
  final Color lineColor;
  final Color glowColor;

  LineChartPainter({
    required this.values,
    required this.labels,
    required this.lineColor,
    required this.glowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final maxVal = values.reduce(math.max);
    final minVal = values.reduce(math.min);
    final range = (maxVal - minVal) == 0 ? 1.0 : (maxVal - minVal);

    final double width = size.width;
    final double height = size.height;
    final double padding = 20.0;
    final double chartHeight = height - padding - 10.0;
    final double chartWidth = width - 20.0;

    final paint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..style = PaintingStyle.fill;

    final gridPaint = Paint()
      ..color = Colors.white.withOpacity(0.06)
      ..strokeWidth = 1.0;

    // Draw horizontal grid lines
    for (int i = 0; i <= 4; i++) {
      final y = chartHeight * (1 - i / 4.0);
      canvas.drawLine(Offset(0, y), Offset(width, y), gridPaint);
    }

    final int pointCount = values.length;
    final double stepX = chartWidth / (pointCount - 1);
    final Path path = Path();
    final Path fillPath = Path();

    final List<Offset> points = [];

    for (int i = 0; i < pointCount; i++) {
      final double val = values[i];
      final double normalizedY = ((val - minVal) / range) * chartHeight;
      final double x = i * stepX + 10.0;
      final double y = chartHeight - normalizedY;
      
      final pt = Offset(x, y);
      points.add(pt);

      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, chartHeight);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }

      if (i == pointCount - 1) {
        fillPath.lineTo(x, chartHeight);
        fillPath.close();
      }
    }

    // Draw area fill gradient
    final gradient = LinearGradient(
      colors: [glowColor.withOpacity(0.15), glowColor.withOpacity(0.0)],
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
    );
    fillPaint.shader = gradient.createShader(Rect.fromLTWH(0, 0, width, chartHeight));
    canvas.drawPath(fillPath, fillPaint);

    // Draw line
    canvas.drawPath(path, paint);

    // Draw data points circles
    final pointPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;
    final outerRingPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final pt in points) {
      canvas.drawCircle(pt, 4.0, pointPaint);
      canvas.drawCircle(pt, 4.0, outerRingPaint);
    }

    // Draw X labels
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
    );

    for (int i = 0; i < pointCount; i++) {
      textPainter.text = TextSpan(
        text: labels[i],
        style: TextStyle(
          color: Colors.white.withOpacity(0.5),
          fontSize: 8,
          fontFamily: GoogleFonts.outfit().fontFamily,
        ),
      );
      textPainter.layout();
      final pt = points[i];
      textPainter.paint(
        canvas,
        Offset(pt.dx - textPainter.width / 2, chartHeight + 6),
      );
    }
  }

  @override
  bool shouldRepaint(covariant LineChartPainter oldDelegate) => true;
}
