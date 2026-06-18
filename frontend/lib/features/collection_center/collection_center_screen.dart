import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/loan.dart';
import '../../models/party.dart';
import '../../models/payment.dart';
import '../dashboard/dashboard_provider.dart';
import '../party_detail/loan_detail_screen.dart';

class CollectionCenterScreen extends ConsumerStatefulWidget {
  const CollectionCenterScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<CollectionCenterScreen> createState() => _CollectionCenterScreenState();
}

class _CollectionCenterScreenState extends ConsumerState<CollectionCenterScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loansAsync = ref.watch(loansStreamProvider);
    final paymentsAsync = ref.watch(allPaymentsStreamProvider);
    final partiesAsync = ref.watch(partiesStreamProvider);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Text(
          "Collection Command Center",
          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppTheme.accentCyan,
          labelColor: Colors.white,
          unselectedLabelColor: AppTheme.textSecondary,
          labelStyle: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13),
          tabs: const [
            Tab(text: "Overdue Today"),
            Tab(text: "Due This Week"),
            Tab(text: "Due This Month"),
          ],
        ),
      ),
      body: loansAsync.when(
        data: (loans) => paymentsAsync.when(
          data: (payments) => partiesAsync.when(
            data: (parties) {
              // Group payments by loan ID
              final Map<String, List<Payment>> paymentsByLoan = {};
              for (final pm in payments) {
                paymentsByLoan.putIfAbsent(pm.loanId, () => []).add(pm);
              }

              // Map parties by ID for easy lookup
              final Map<String, Party> partyMap = {for (var p in parties) p.id: p};

              final now = DateTime.now();
              final today = DateTime(now.year, now.month, now.day);
              final endOfWeek = today.add(const Duration(days: 7));
              final endOfMonth = today.add(const Duration(days: 30));

              // Filter active loans
              final activeLoans = loans.where((l) => l.isActive).toList();

              // 1. Overdue Today: due date is in the past
              final overdueLoans = activeLoans.where((l) {
                if (l.dueDate == null) return false;
                final dueClean = DateTime(l.dueDate!.year, l.dueDate!.month, l.dueDate!.day);
                return dueClean.isBefore(today);
              }).toList();

              // 2. Due This Week: due date is between today (inclusive) and end of week (inclusive)
              final dueThisWeekLoans = activeLoans.where((l) {
                if (l.dueDate == null) return false;
                final dueClean = DateTime(l.dueDate!.year, l.dueDate!.month, l.dueDate!.day);
                return (dueClean.isAtSameMomentAs(today) || dueClean.isAfter(today)) && dueClean.isBefore(endOfWeek);
              }).toList();

              // 3. Due This Month: due date is between end of week (inclusive) and end of month (inclusive)
              final dueThisMonthLoans = activeLoans.where((l) {
                if (l.dueDate == null) return false;
                final dueClean = DateTime(l.dueDate!.year, l.dueDate!.month, l.dueDate!.day);
                return (dueClean.isAtSameMomentAs(endOfWeek) || dueClean.isAfter(endOfWeek)) && dueClean.isBefore(endOfMonth);
              }).toList();

              return TabBarView(
                controller: _tabController,
                children: [
                  _buildLoanCollectionList(overdueLoans, partyMap, paymentsByLoan, currencyFormatter, "overdue"),
                  _buildLoanCollectionList(dueThisWeekLoans, partyMap, paymentsByLoan, currencyFormatter, "week"),
                  _buildLoanCollectionList(dueThisMonthLoans, partyMap, paymentsByLoan, currencyFormatter, "month"),
                ],
              );
            },
            error: (e, _) => Center(child: Text("Error fetching customers: $e", style: const TextStyle(color: Colors.redAccent))),
            loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
          ),
          error: (e, _) => Center(child: Text("Error fetching payments: $e", style: const TextStyle(color: Colors.redAccent))),
          loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
        ),
        error: (e, _) => Center(child: Text("Error fetching loans: $e", style: const TextStyle(color: Colors.redAccent))),
        loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
      ),
    );
  }

  Widget _buildLoanCollectionList(
    List<Loan> filteredLoans,
    Map<String, Party> partyMap,
    Map<String, List<Payment>> paymentsByLoan,
    NumberFormat formatter,
    String type,
  ) {
    if (filteredLoans.isEmpty) {
      String title = "All Clear!";
      String sub = "No loans are currently overdue.";
      IconData icon = Icons.check_circle_outline;
      Color iconColor = AppTheme.receivableColor;

      if (type == "week") {
        title = "No collections due";
        sub = "No loans are due within the next 7 days.";
        icon = Icons.calendar_today_outlined;
        iconColor = AppTheme.accentCyan;
      } else if (type == "month") {
        title = "Monthly list empty";
        sub = "No loans are due in this monthly interval.";
        icon = Icons.date_range_outlined;
        iconColor = AppTheme.textSecondary;
      }

      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 54, color: iconColor.withOpacity(0.5)),
            const SizedBox(height: 16),
            Text(title, style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 6),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: filteredLoans.length,
      itemBuilder: (context, index) {
        final loan = filteredLoans[index];
        final party = partyMap[loan.partyId] ?? Party(
          id: '', name: 'Unknown', phone: '', currentBalance: 0, 
          totalInterestEarned: 0, lastTransactionAt: DateTime.now(), 
          createdAt: DateTime.now()
        );
        final loanPayments = paymentsByLoan[loan.loanId] ?? [];
        final interest = InterestCalculator.calculateInterest(loan, loanPayments);
        final totalDue = loan.remainingPrincipal + interest;
        final dueStr = loan.dueDate != null ? DateFormat('dd MMM yyyy').format(loan.dueDate!) : "N/A";
        
        final isOverdue = type == "overdue";
        final glowColor = isOverdue ? AppTheme.overdueColor : AppTheme.accentCyan;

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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: AppTheme.getAvatarGradient(party.name)),
                        ),
                        child: Center(
                          child: Text(party.name.substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              party.name,
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                            ),
                            Text(
                              "Due Date: $dueStr",
                              style: TextStyle(fontSize: 10, color: isOverdue ? AppTheme.overdueColor : AppTheme.textSecondary, fontWeight: isOverdue ? FontWeight.bold : FontWeight.normal),
                            ),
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
                              color: loan.isLent ? AppTheme.receivableColor : AppTheme.payableColor,
                            ),
                          ),
                          Text(
                            "Int: +${formatter.format(interest)}",
                            style: const TextStyle(fontSize: 8, color: AppTheme.accentCyan),
                          ),
                        ],
                      )
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(color: Color(0xFF1E293B), height: 1),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      // Direct Call button
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _callCustomer(context, party.phone),
                          icon: const Icon(Icons.phone, size: 14, color: AppTheme.accentTeal),
                          label: Text("CALL", style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: AppTheme.accentTeal.withOpacity(0.3)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      
                      // WhatsApp Reminder button
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _sendWhatsAppReminder(context, party, loan, totalDue, dueStr, isOverdue, formatter),
                          icon: const Icon(Icons.share, size: 14, color: Colors.black),
                          label: Text("REMINDER", style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.black)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.accentCyan,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                        ),
                      ),
                    ],
                  )
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _callCustomer(BuildContext context, String phone) {
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("No phone number linked for this customer."), backgroundColor: Colors.redAccent),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text("Calling $phone..."), backgroundColor: AppTheme.accentTeal),
    );
  }

  void _sendWhatsAppReminder(
    BuildContext context,
    Party party,
    Loan loan,
    double totalDue,
    String dueStr,
    bool isOverdue,
    NumberFormat formatter,
  ) {
    final startStr = DateFormat('dd MMM yy').format(loan.startDate);
    
    String message = "";
    if (isOverdue) {
      message = "Gentle Reminder from Smart Vyapaar Ledger:\n"
          "-----------------------------------------\n"
          "Dear ${party.name},\n"
          "Your loan principal of ${formatter.format(loan.principal)} started on $startStr was due on $dueStr.\n"
          "The current outstanding balance including interest is ${formatter.format(totalDue)}.\n"
          "Please clear this outstanding balance as soon as possible. Thank you!\n";
    } else {
      message = "Gentle Reminder from Smart Vyapaar Ledger:\n"
          "-----------------------------------------\n"
          "Dear ${party.name},\n"
          "This is a reminder that your loan started on $startStr is due on $dueStr.\n"
          "The outstanding due is ${formatter.format(totalDue)}.\n"
          "Please arrange for repayment. Thank you!\n";
    }

    Clipboard.setData(ClipboardData(text: message));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Reminder template copied! Paste on WhatsApp chat."),
        backgroundColor: AppTheme.receivableColor,
      ),
    );
  }
}
