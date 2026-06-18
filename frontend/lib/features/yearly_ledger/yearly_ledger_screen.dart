import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../dashboard/dashboard_provider.dart';

class YearlyLedgerScreen extends ConsumerStatefulWidget {
  const YearlyLedgerScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<YearlyLedgerScreen> createState() => _YearlyLedgerScreenState();
}

class _YearlyLedgerScreenState extends ConsumerState<YearlyLedgerScreen> {
  int? _selectedYear;

  @override
  Widget build(BuildContext context) {
    final loansAsync = ref.watch(loansStreamProvider);
    final paymentsAsync = ref.watch(allPaymentsStreamProvider);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      appBar: AppBar(
        title: Text("Yearly Ledger Reports", style: GoogleFonts.outfit(fontWeight: FontWeight.bold)),
      ),
      body: loansAsync.when(
        data: (loansList) {
          return paymentsAsync.when(
            data: (paymentsList) {
              if (loansList.isEmpty) {
                return _buildEmptyState();
              }

              // Group payments by loan ID
              final Map<String, List<Payment>> paymentsByLoan = {};
              for (final pm in paymentsList) {
                paymentsByLoan.putIfAbsent(pm.loanId, () => []).add(pm);
              }

              // Calculate yearly breakdown maps
              final breakdownMap = InterestCalculator.calculateYearlyBreakdown(loansList, paymentsByLoan);
              final availableYears = breakdownMap.keys.toList()..sort((a, b) => b.compareTo(a)); // Sort descending

              // Set default selected year to highest year if not set
              if (_selectedYear == null && availableYears.isNotEmpty) {
                _selectedYear = availableYears.first;
              }

              final currentBreakdown = _selectedYear != null ? breakdownMap[_selectedYear!] : null;

              return Column(
                children: [
                  // Horizontal Year Selector Tabs
                  _buildYearSelector(availableYears),
                  
                  if (currentBreakdown != null) ...[
                    // Yearly Summary Card
                    _buildYearlySummaryCard(currentBreakdown, currencyFormatter),
                    
                    // Timeline List Header
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          "Loans Timeline for Year $_selectedYear",
                          style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),

                    // Financial Timeline list
                    Expanded(
                      child: _buildTimelineList(currentBreakdown.loans, paymentsByLoan, currencyFormatter),
                    ),
                  ] else ...[
                    const Expanded(
                      child: Center(child: Text("Select a year to see history")),
                    )
                  ]
                ],
              );
            },
            loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
            error: (e, _) => Center(child: Text("Error loading payments: $e")),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
        error: (e, _) => Center(child: Text("Error loading yearly ledger: $e")),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.history_toggle_off, size: 64, color: AppTheme.textSecondary),
          const SizedBox(height: 16),
          Text(
            "No historical ledger records found.",
            style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _buildYearSelector(List<int> years) {
    return Container(
      height: 60,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: years.length,
        itemBuilder: (context, index) {
          final year = years[index];
          final isSelected = year == _selectedYear;
          
          return GestureDetector(
            onTap: () => setState(() => _selectedYear = year),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: isSelected ? AppTheme.accentTeal.withOpacity(0.2) : AppTheme.darkCard,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(
                  color: isSelected ? AppTheme.accentTeal : Colors.white.withOpacity(0.05),
                ),
              ),
              child: Center(
                child: Text(
                  year.toString(),
                  style: GoogleFonts.outfit(
                    fontWeight: FontWeight.bold,
                    color: isSelected ? AppTheme.accentCyan : Colors.white,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildYearlySummaryCard(ClientYearlyBreakdown data, NumberFormat formatter) {
    final netGain = data.netProfitLoss;
    final isPositive = netGain >= 0;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "YEARLY NET LEDGER MOVEMENT",
            style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 1),
          ),
          const SizedBox(height: 6),
          Text(
            formatter.format(netGain.abs()),
            style: GoogleFonts.outfit(
              fontSize: 28, 
              fontWeight: FontWeight.w900, 
              color: isPositive ? AppTheme.receivableColor : AppTheme.payableColor
            ),
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF334155), height: 1),
          const SizedBox(height: 16),

          // Principal & Interest breakdown grid
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("PRINCIPAL LENT", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary)),
                    Text(formatter.format(data.lentPrincipal), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 8),
                    Text("INTEREST ACCRUED (LENT)", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary)),
                    Text(formatter.format(data.interestAccruedLent), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.receivableColor)),
                  ],
                ),
              ),
              Container(width: 1, height: 70, color: const Color(0xFF334155)),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("PRINCIPAL BORROWED", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary)),
                    Text(formatter.format(data.borrowedPrincipal), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 8),
                    Text("INTEREST CHARGED (BORR.)", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary)),
                    Text(formatter.format(data.interestAccruedBorrowed), style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.payableColor)),
                  ],
                ),
              ),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildTimelineList(List<Loan> loans, Map<String, List<Payment>> paymentsByLoan, NumberFormat formatter) {
    // Sort loans chronologically for the timeline
    final sortedLoans = List<Loan>.from(loans)..sort((a, b) => b.startDate.compareTo(a.startDate));

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: sortedLoans.length,
      itemBuilder: (context, index) {
        final loan = sortedLoans[index];
        final isLent = loan.isLent;
        final loanPayments = paymentsByLoan[loan.loanId] ?? [];
        final interest = InterestCalculator.calculateInterest(loan, loanPayments);

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Vertical Timeline indicator
              Column(
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isLent ? AppTheme.receivableColor : AppTheme.payableColor,
                    ),
                  ),
                  Container(
                    width: 2,
                    height: 60,
                    color: const Color(0xFF334155),
                  )
                ],
              ),
              const SizedBox(width: 16),
              
              // Timeline details card
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.darkCard,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white.withOpacity(0.04)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Loan ID: ${loan.loanId.substring(0, 8)}...",
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              DateFormat('dd MMMM yyyy').format(loan.startDate),
                              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                            ),
                            if (loan.notes.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                "📝 ${loan.notes}",
                                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ]
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            formatter.format(loan.principal),
                            style: GoogleFonts.outfit(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: isLent ? AppTheme.receivableColor : AppTheme.payableColor,
                            ),
                          ),
                          Text(
                            interest > 0 ? "+${formatter.format(interest)} Int." : "Interest-Free",
                            style: TextStyle(
                              fontSize: 10, 
                              color: interest > 0 ? AppTheme.accentCyan : AppTheme.textSecondary
                            ),
                          )
                        ],
                      )
                    ],
                  ),
                ),
              )
            ],
          ),
        );
      },
    );
  }
}
