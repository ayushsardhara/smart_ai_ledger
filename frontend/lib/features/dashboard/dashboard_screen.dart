import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'dart:math' as math;
import '../../core/theme/app_theme.dart';
import '../../models/party.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../models/ledger_entry.dart';
import '../../core/utils/bi_engine.dart';
import '../../core/utils/interest_calculator.dart';
import '../auth/auth_provider.dart';
import '../chat/chat_screen.dart';
import '../manual_entry/manual_entry_screen.dart';
import '../manual_entry/repayment_workflow_screen.dart';
import '../ocr/ocr_import_screen.dart';
import '../party_detail/party_detail_screen.dart';
import '../yearly_ledger/yearly_ledger_screen.dart';
import '../reports/reports_screen.dart';
import '../collection_center/collection_center_screen.dart';
import 'dashboard_provider.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";
  int _activeTab = 0; // 0 = Customers, 1 = Recent Logs
  int _selectedFolder = 0; // 0 = Receivables, 1 = Payables, 2 = Settled
  bool _isFabExpanded = false;

  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dashboardState = ref.watch(dashboardProvider);
    final partiesAsync = ref.watch(partiesStreamProvider);
    final loansAsync = ref.watch(loansStreamProvider);
    final paymentsAsync = ref.watch(allPaymentsStreamProvider);
    final phone = ref.watch(authServiceProvider).currentUserPhone ?? "Merchant Account";
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.wallet, color: AppTheme.accentCyan, size: 22),
            const SizedBox(width: 8),
            Text(
              "SMART LEDGER",
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w900,
                fontSize: 18,
                letterSpacing: 1.5,
                color: Colors.white,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.analytics_outlined, color: AppTheme.accentTeal),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const ReportsScreen()),
              );
            },
            tooltip: "Analytics Reports",
          ),
          IconButton(
            icon: const Icon(Icons.power_settings_new, color: AppTheme.payableColor),
            onPressed: () {
              ref.read(authNotifierProvider.notifier).logout();
            },
            tooltip: "Logout",
          ),
        ],
      ),
      body: dashboardState.isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal))
          : Stack(
              children: [
                RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(loansStreamProvider);
                    ref.invalidate(allPaymentsStreamProvider);
                    ref.invalidate(ledgerEntriesStreamProvider);
                    ref.invalidate(partiesStreamProvider);
                  },
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Greeting, Date and Health Indicator
                        _buildBusinessHeader(dashboardState, phone),
                        const SizedBox(height: 20),

                        // Animated Summary metrics
                        _buildAnimatedMetricsSlider(dashboardState, currencyFormatter),
                        const SizedBox(height: 24),

                        // Today's Command Center
                        loansAsync.when(
                          data: (loansList) => partiesAsync.when(
                            data: (partiesList) => paymentsAsync.when(
                              data: (paymentsList) {
                                final Map<String, List<Payment>> paymentsByLoan = {};
                                for (final p in paymentsList) {
                                  paymentsByLoan.putIfAbsent(p.loanId, () => []).add(p);
                                }
                                return _buildMerchantCommandCenter(partiesList, loansList, paymentsByLoan, currencyFormatter);
                              },
                              loading: () => const SizedBox.shrink(),
                              error: (e, _) => const SizedBox.shrink(),
                            ),
                            loading: () => const SizedBox.shrink(),
                            error: (e, _) => const SizedBox.shrink(),
                          ),
                          loading: () => const SizedBox.shrink(),
                          error: (e, _) => const SizedBox.shrink(),
                        ),
                        const SizedBox(height: 24),

                        // Action Panel 2x2
                        _buildActionPanel2x2(),
                        const SizedBox(height: 20),

                        // Collection Center Quick Banner
                        _buildCollectionCenterBanner(),
                        const SizedBox(height: 24),

                        // Gamified Achievements
                        loansAsync.when(
                          data: (loansList) => partiesAsync.when(
                            data: (partiesList) => _buildAchievementsSlider(loansList, partiesList),
                            loading: () => const SizedBox.shrink(),
                            error: (e, _) => const SizedBox.shrink(),
                          ),
                          loading: () => const SizedBox.shrink(),
                          error: (e, _) => const SizedBox.shrink(),
                        ),
                        const SizedBox(height: 28),

                        // Alert if overdue loans exist
                        if (dashboardState.overduePaymentsCount > 0) ...[
                          _buildOverdueAlert(dashboardState.overduePaymentsCount),
                          const SizedBox(height: 24),
                        ],

                        // Search box
                        _buildSearchBox(),
                        const SizedBox(height: 20),

                        // Tab selectors if search query is empty
                        if (_searchQuery.isEmpty) ...[
                          _buildTabSelector(),
                          const SizedBox(height: 20),
                        ],

                        // Content Tab
                        partiesAsync.when(
                          data: (partiesList) {
                            if (_searchQuery.isNotEmpty) {
                              final filtered = partiesList
                                  .where((p) => p.name.toLowerCase().contains(_searchQuery.toLowerCase()))
                                  .toList();
                              return _buildPartiesSearchResults(filtered, currencyFormatter);
                            }

                            if (_activeTab == 0) {
                              return _buildAllPartiesSection(partiesList, currencyFormatter);
                            }

                            return const SizedBox.shrink();
                          },
                          loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
                          error: (e, _) => Text("Error loading parties: $e", style: const TextStyle(color: Colors.redAccent)),
                        ),

                        if (_searchQuery.isEmpty && _activeTab == 1) ...[
                          // Recent activity timeline
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                "Timeline Ledger Logs",
                                style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                              TextButton(
                                onPressed: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(builder: (context) => const YearlyLedgerScreen()),
                                  );
                                },
                                child: const Text("Yearly Summary", style: TextStyle(color: AppTheme.accentCyan, fontSize: 13)),
                              )
                            ],
                          ),
                          const SizedBox(height: 12),
                          _buildRecentLedgerList(dashboardState.recentLedgerEntries, currencyFormatter),
                        ],
                        const SizedBox(height: 80), // spacer for FAB
                      ],
                    ),
                  ),
                ),
                
                // Floating expandable FAB overlays
                if (_isFabExpanded) _buildFabOverlayMask(),
                _buildExpandableFabMenu(),
              ],
            ),
    );
  }

  Widget _buildBusinessHeader(DashboardState state, String phone) {
    final now = DateTime.now();
    final dateString = DateFormat('EEEE, dd MMMM yyyy').format(now);
    final isGoodHealth = state.runningBalance >= 0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Welcome Back,",
                style: GoogleFonts.outfit(fontSize: 13, color: AppTheme.textSecondary, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 2),
              Text(
                phone,
                style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 4),
              Text(
                dateString,
                style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
        
        // Business Health Pulsing widget
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withOpacity(0.04)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  return Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isGoodHealth ? AppTheme.receivableColor : AppTheme.overdueColor,
                      boxShadow: [
                        BoxShadow(
                          color: (isGoodHealth ? AppTheme.receivableColor : AppTheme.overdueColor)
                              .withOpacity(_pulseController.value * 0.6),
                          blurRadius: 10,
                          spreadRadius: _pulseController.value * 4,
                        )
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(width: 8),
              Text(
                isGoodHealth ? "HEALTH: EXCELLENT" : "HEALTH: ATTENTION",
                style: GoogleFonts.outfit(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  color: isGoodHealth ? AppTheme.receivableColor : AppTheme.overdueColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAnimatedMetricsSlider(DashboardState state, NumberFormat formatter) {
    final isReceivable = state.runningBalance >= 0;
    
    return Column(
      children: [
        // Net balance main glass card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: isReceivable 
                  ? AppTheme.receivableColor.withOpacity(0.15) 
                  : AppTheme.payableColor.withOpacity(0.15),
              width: 1.5,
            ),
            boxShadow: AppTheme.getGlowShadow(
              isReceivable ? AppTheme.receivableColor : AppTheme.payableColor,
              opacity: 0.03,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "NET POSITION BALANCE",
                    style: GoogleFonts.outfit(
                      fontSize: 10, 
                      fontWeight: FontWeight.bold, 
                      color: AppTheme.textSecondary, 
                      letterSpacing: 1.2
                    ),
                  ),
                  const Icon(Icons.query_stats, color: AppTheme.textSecondary, size: 16),
                ],
              ),
              const SizedBox(height: 8),
              
              // Dominant Financial Number
              Text(
                formatter.format(state.runningBalance.abs()),
                style: GoogleFonts.outfit(
                  fontSize: 34, 
                  fontWeight: FontWeight.w900, 
                  color: isReceivable ? AppTheme.receivableColor : AppTheme.payableColor,
                ),
              ),
              Text(
                isReceivable ? "Net surplus outstanding (receivable assets)" : "Net debt outstanding (payable liability)",
                style: GoogleFonts.outfit(fontSize: 11, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              const Divider(color: AppTheme.dividerColor, height: 1),
              const SizedBox(height: 16),
              
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("TOTAL RECEIVABLE", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, letterSpacing: 0.5)),
                        const SizedBox(height: 2),
                        Text(
                          formatter.format(state.totalReceivable), 
                          style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.receivableColor),
                        ),
                      ],
                    ),
                  ),
                  Container(width: 1, height: 30, color: AppTheme.dividerColor),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("TOTAL PAYABLE", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary, letterSpacing: 0.5)),
                        const SizedBox(height: 2),
                        Text(
                          formatter.format(state.totalPayable), 
                          style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.payableColor),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        
        // Secondary metrics: Interest Earnings
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withOpacity(0.02)),
          ),
          child: Row(
            children: [
              const CircleAvatar(
                radius: 14,
                backgroundColor: Color(0xFF2C2215),
                child: Icon(Icons.analytics, color: AppTheme.interestColor, size: 14),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("ACTIVE INTEREST ACCRUED", style: GoogleFonts.outfit(fontSize: 9, color: AppTheme.textSecondary)),
                    Text(
                      formatter.format(state.netInterest),
                      style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.interestColor),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 10, color: AppTheme.textSecondary),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActionPanel2x2() {
    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 2,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.6,
      children: [
        _buildDashboardActionCard(
          "AI Assistant",
          Icons.psychology_outlined,
          AppTheme.accentTeal,
          "Chat & voice bookkeeping",
          () => Navigator.push(context, MaterialPageRoute(builder: (context) => const ChatScreen())),
        ),
        _buildDashboardActionCard(
          "New Loan",
          Icons.add_card_outlined,
          AppTheme.accentCyan,
          "Register credit given/taken",
          () => Navigator.push(context, MaterialPageRoute(builder: (context) => const ManualEntryScreen())),
        ),
        _buildDashboardActionCard(
          "Log Repayment",
          Icons.receipt_long_outlined,
          AppTheme.receivableColor,
          "Manually settle loan balance",
          () => Navigator.push(context, MaterialPageRoute(builder: (context) => const RepaymentWorkflowScreen())),
        ),
        _buildDashboardActionCard(
          "OCR Scanner",
          Icons.document_scanner_outlined,
          AppTheme.interestColor,
          "Scan diary pages automatically",
          () => Navigator.push(context, MaterialPageRoute(builder: (context) => const OcrImportScreen())),
        ),
      ],
    );
  }

  Widget _buildDashboardActionCard(String title, IconData icon, Color color, String sub, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.darkCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(0.03)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: color.withOpacity(0.12),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            const SizedBox(height: 2),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9, color: AppTheme.textSecondary),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildOverdueAlert(int overdueCount) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.overdueColor.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.overdueColor.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          const Icon(Icons.notification_important_outlined, color: AppTheme.overdueColor, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Loans Overdue Detected", 
                  style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                ),
                Text(
                  "$overdueCount active loan(s) have passed their due dates. Settle outstanding balances immediately.",
                  style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 10),
                ),
              ],
            ),
          )
        ],
      ),
    );
  }

  Widget _buildSearchBox() {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.03)),
      ),
      child: TextField(
        controller: _searchController,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(
          hintText: "Search customer name...",
          hintStyle: const TextStyle(color: AppTheme.textSecondary, fontSize: 14),
          prefixIcon: const Icon(Icons.search, color: AppTheme.textSecondary),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          fillColor: Colors.transparent,
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, color: AppTheme.textSecondary, size: 18),
                  onPressed: () {
                    setState(() {
                      _searchController.clear();
                      _searchQuery = "";
                    });
                  },
                )
              : null,
        ),
        onChanged: (val) {
          setState(() {
            _searchQuery = val;
          });
        },
      ),
    );
  }

  Widget _buildTabSelector() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _activeTab = 0),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _activeTab == 0 ? const Color(0xFF1E293B) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    "All Customers",
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: _activeTab == 0 ? Colors.white : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _activeTab = 1),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _activeTab == 1 ? const Color(0xFF1E293B) : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: Text(
                    "Ledger Log Timeline",
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: _activeTab == 1 ? Colors.white : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPartiesSearchResults(List<Party> list, NumberFormat formatter) {
    if (list.isEmpty) {
      return _buildEmptyState("No matching customer found.");
    }
    return _buildPartiesList(list, formatter);
  }

  Widget _buildAllPartiesSection(List<Party> list, NumberFormat formatter) {
    if (list.isEmpty) {
      return _buildEmptyState("Register your first loan or customer.");
    }

    // Filter list dynamically based on balance
    final receivables = list.where((p) => p.currentBalance > 0.01).toList();
    final payables = list.where((p) => p.currentBalance < -0.01).toList();
    final settled = list.where((p) => p.currentBalance.abs() <= 0.01).toList();

    List<Party> filteredList = [];
    String emptyMessage = "";
    Color folderColor = AppTheme.receivableColor;

    if (_selectedFolder == 0) {
      filteredList = receivables;
      emptyMessage = "No receivable accounts. All money collected!";
      folderColor = AppTheme.receivableColor;
    } else if (_selectedFolder == 1) {
      filteredList = payables;
      emptyMessage = "No payable accounts. No outstanding debts!";
      folderColor = AppTheme.payableColor;
    } else {
      filteredList = settled;
      emptyMessage = "No fully settled accounts yet.";
      folderColor = AppTheme.closedColor;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Title Label
        Text(
          "CUSTOMERS BY FOLDER",
          style: GoogleFonts.outfit(
            fontWeight: FontWeight.bold,
            fontSize: 12,
            color: AppTheme.textSecondary,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 12),
        
        // Folder Selector Cards
        _buildFolderSelector(receivables.length, payables.length, settled.length),
        const SizedBox(height: 20),
        
        // Filtered List or Empty State
        filteredList.isEmpty
            ? _buildFolderEmptyState(emptyMessage, folderColor)
            : _buildPartiesList(filteredList, formatter),
      ],
    );
  }

  Widget _buildFolderSelector(int receivablesCount, int payablesCount, int settledCount) {
    return Row(
      children: [
        Expanded(child: _buildFolderCard(0, "Receivable", "Owes You", receivablesCount, AppTheme.receivableColor)),
        const SizedBox(width: 8),
        Expanded(child: _buildFolderCard(1, "Payable", "You Owe", payablesCount, AppTheme.payableColor)),
        const SizedBox(width: 8),
        Expanded(child: _buildFolderCard(2, "Settled", "Cleared", settledCount, AppTheme.closedColor)),
      ],
    );
  }

  Widget _buildFolderCard(int index, String title, String subtitle, int count, Color color) {
    final isSelected = _selectedFolder == index;
    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedFolder = index;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.08) : AppTheme.darkCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? color.withOpacity(0.6) : Colors.white.withOpacity(0.04),
            width: isSelected ? 1.5 : 1.0,
          ),
          boxShadow: isSelected ? AppTheme.getGlowShadow(color, opacity: 0.04) : [],
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(
                  isSelected ? Icons.folder_open : Icons.folder,
                  color: isSelected ? color : AppTheme.textSecondary,
                  size: 24,
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: isSelected ? color.withOpacity(0.18) : Colors.white.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    count.toString(),
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: isSelected ? color : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: GoogleFonts.outfit(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                subtitle,
                style: GoogleFonts.outfit(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderEmptyState(String message, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.03)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.folder_off_outlined,
            color: color.withOpacity(0.3),
            size: 48,
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.outfit(
              color: AppTheme.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPartiesList(List<Party> list, NumberFormat formatter) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      itemBuilder: (context, index) {
        final p = list[index];
        final double balance = p.currentBalance;
        final isReceivable = balance > 0.01;
        final isPayable = balance < -0.01;
        final Color glowColor = isReceivable 
            ? AppTheme.receivableColor 
            : (isPayable ? AppTheme.payableColor : AppTheme.closedColor);
        
        // Generate beautiful HSL gradients based on name
        final avatarGrad = AppTheme.getAvatarGradient(p.name);

        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: glowColor.withOpacity(0.14),
              width: 1,
            ),
            boxShadow: AppTheme.getGlowShadow(glowColor, opacity: 0.02),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: avatarGrad,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Center(
                  child: Text(
                    p.name.substring(0, 1).toUpperCase(),
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 20, color: Colors.white),
                  ),
                ),
              ),
              title: Text(
                p.name,
                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 17, color: Colors.white),
              ),
              subtitle: Text(
                p.phone.isNotEmpty ? p.phone : "No Phone Number",
                style: GoogleFonts.outfit(fontSize: 13, color: AppTheme.textSecondary),
              ),
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatter.format(balance.abs()),
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                      color: glowColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isReceivable 
                        ? "OWES YOU" 
                        : (isPayable ? "YOU OWE" : "SETTLED"),
                    style: GoogleFonts.outfit(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: glowColor,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  color: const Color(0xFF131722).withOpacity(0.5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "Last Activity: ${DateFormat('dd MMM yy').format(p.lastTransactionAt)}",
                        style: GoogleFonts.outfit(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                      Row(
                        children: [
                          if (p.phone.isNotEmpty) ...[
                            IconButton(
                              icon: const Icon(Icons.phone_in_talk, color: AppTheme.receivableColor),
                              onPressed: () => _callClientPhone(context, p.phone),
                              tooltip: "Call Customer",
                            ),
                            const SizedBox(width: 8),
                          ],
                          ElevatedButton(
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(builder: (context) => PartyDetailScreen(party: p)),
                              );
                            },
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                              backgroundColor: AppTheme.accentTeal.withOpacity(0.12),
                              foregroundColor: AppTheme.accentCyan,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            child: Text("VIEW LEDGER", style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      )
                    ],
                  ),
                )
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(String text) {
    return Container(
      height: 180,
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.03)),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.history_toggle_off, size: 40, color: AppTheme.textSecondary),
            const SizedBox(height: 12),
            Text(text, style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentLedgerList(List<LedgerEntry> entries, NumberFormat formatter) {
    if (entries.isEmpty) {
      return _buildEmptyState("No ledger entries logged yet.");
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: math.min(entries.length, 6),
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
          color = AppTheme.closedColor;
        } else {
          icon = Icons.swap_horiz;
          color = AppTheme.accentCyan;
        }

        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: color.withOpacity(0.1),
              child: Icon(icon, color: color, size: 18),
            ),
            title: Text(
              entry.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.outfit(fontSize: 12, color: Colors.white),
            ),
            subtitle: Text(
              "${entry.type.replaceAll('_', ' ').toUpperCase()} • ${DateFormat('dd MMM yy').format(entry.createdAt)}",
              style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
            ),
            trailing: entry.amount > 0 
                ? Text(
                    formatter.format(entry.amount),
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: entry.type == "repayment" ? AppTheme.receivableColor : Colors.white,
                    ),
                  )
                : null,
            onTap: () {
              final partiesAsync = ref.read(partiesStreamProvider);
              partiesAsync.whenData((list) {
                final partyIdx = list.indexWhere((p) => p.id == entry.partyId);
                if (partyIdx != -1) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => PartyDetailScreen(party: list[partyIdx])),
                  );
                }
              });
            },
          ),
        );
      },
    );
  }

  // Premium expandable FAB overlays and menus
  Widget _buildFabOverlayMask() {
    return GestureDetector(
      onTap: () => setState(() => _isFabExpanded = false),
      child: Container(
        color: Colors.black.withOpacity(0.6),
        width: double.infinity,
        height: double.infinity,
      ),
    );
  }

  Widget _buildExpandableFabMenu() {
    return Positioned(
      bottom: 20,
      right: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (_isFabExpanded) ...[
            _buildFabMenuItem("OCR Scanner", Icons.document_scanner, AppTheme.interestColor, () {
              setState(() => _isFabExpanded = false);
              Navigator.push(context, MaterialPageRoute(builder: (context) => const OcrImportScreen()));
            }),
            const SizedBox(height: 12),
            _buildFabMenuItem("Log Repayment", Icons.receipt_long, AppTheme.receivableColor, () {
              setState(() => _isFabExpanded = false);
              Navigator.push(context, MaterialPageRoute(builder: (context) => const RepaymentWorkflowScreen()));
            }),
            const SizedBox(height: 12),
            _buildFabMenuItem("New Loan", Icons.add_card, AppTheme.accentCyan, () {
              setState(() => _isFabExpanded = false);
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ManualEntryScreen()));
            }),
            const SizedBox(height: 12),
            _buildFabMenuItem("AI Assistant", Icons.psychology, AppTheme.accentTeal, () {
              setState(() => _isFabExpanded = false);
              Navigator.push(context, MaterialPageRoute(builder: (context) => const ChatScreen()));
            }),
            const SizedBox(height: 16),
          ],
          FloatingActionButton(
            onPressed: () {
              setState(() {
                _isFabExpanded = !_isFabExpanded;
              });
            },
            backgroundColor: AppTheme.accentTeal,
            child: AnimatedRotation(
              turns: _isFabExpanded ? 0.125 : 0.0, // 45 degree rotation to make + look like x
              duration: const Duration(milliseconds: 250),
              child: const Icon(Icons.add, color: Colors.black, size: 28),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFabMenuItem(String label, IconData icon, Color color, VoidCallback onTap) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white.withOpacity(0.04)),
          ),
          child: Text(
            label,
            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white),
          ),
        ),
        const SizedBox(width: 12),
        FloatingActionButton.small(
          heroTag: label,
          onPressed: onTap,
          backgroundColor: color,
          child: Icon(icon, color: Colors.black, size: 18),
        ),
      ],
    );
  }

  // --- BUSINESS INTELLIGENCE METHODS ---

  Widget _buildCollectionCenterBanner() {
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => const CollectionCenterScreen()),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF1E2638), Color(0xFF111726)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.accentTeal.withOpacity(0.15), width: 1),
          boxShadow: AppTheme.getGlowShadow(AppTheme.accentTeal, opacity: 0.05),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.accentTeal.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.notifications_active_outlined, color: AppTheme.accentTeal, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "COLLECTION CENTER",
                    style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.accentTeal, letterSpacing: 1.0),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "Track overdue payments and due dates",
                    style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    "Launch WhatsApp reminders & call clients",
                    style: TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                  )
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios, size: 14, color: AppTheme.textSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyBriefingCard(List<Map<String, dynamic>> points) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF1E293B).withOpacity(0.9),
            const Color(0xFF0F172A).withOpacity(0.95),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.accentTeal.withOpacity(0.15), width: 1.5),
        boxShadow: AppTheme.getGlowShadow(AppTheme.accentTeal, opacity: 0.04),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tips_and_updates_outlined, color: AppTheme.accentTeal, size: 18),
              const SizedBox(width: 8),
              Text(
                "30-SEC RECOVERY BRIEFING",
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.accentTeal,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...points.map((pt) => Padding(
            padding: const EdgeInsets.only(bottom: 8.0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(pt['icon'] as IconData, size: 14, color: pt['color'] as Color),
                const SizedBox(width: 10),
                Expanded(
                  child: RichText(
                    text: TextSpan(
                      style: GoogleFonts.outfit(fontSize: 12, color: Colors.white.withOpacity(0.9), height: 1.3),
                      children: [
                        TextSpan(
                          text: "[${pt['title']}] ",
                          style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: pt['color'] as Color),
                        ),
                        TextSpan(text: pt['text'] as String),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )),
        ],
      ),
    );
  }

  Widget _buildForecastCard(double amount, NumberFormat formatter) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.accentCyan.withOpacity(0.08),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.query_stats, color: AppTheme.accentCyan, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "EXPECTED COLLECTIONS FORECAST",
                  style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
                ),
                const SizedBox(height: 3),
                Text(
                  "₹${formatter.format(amount)} expected this month",
                  style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const SizedBox(height: 1),
                Text(
                  "Calculated using client recovery probabilities.",
                  style: TextStyle(fontSize: 9, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMerchantCommandCenter(
    List<Party> parties,
    List<Loan> loans,
    Map<String, List<Payment>> paymentsByLoan,
    NumberFormat formatter,
  ) {
    if (parties.isEmpty) {
      return const SizedBox.shrink();
    }

    final List<PartyFinancials> financialsList = parties.map((party) {
      final partyLoans = loans.where((l) => l.partyId == party.id).toList();
      return BiEngine.calculatePartyFinancials(party, partyLoans, paymentsByLoan);
    }).toList();

     // 1. Monthly Recovery Progress (Goal ₹3,00,000)
    const double recoveryGoal = 300000.0;
    double recoveredThisMonth = 0.0;
    final now = DateTime.now();
    final firstDayOfMonth = DateTime(now.year, now.month, 1);
    
    paymentsByLoan.forEach((loanId, paymentList) {
      for (final p in paymentList) {
        if (p.paymentDate.isAfter(firstDayOfMonth) || p.paymentDate.isAtSameMomentAs(firstDayOfMonth)) {
          recoveredThisMonth += p.amount;
        }
      }
    });

    final double recoveryPercent = (recoveredThisMonth / recoveryGoal).clamp(0.0, 1.0);

    // 2. High-Risk Customer Warning
    final highRiskParties = financialsList.where((f) => f.riskLevel == RiskLevel.high || f.riskLevel == RiskLevel.critical).toList();

    // 3. Expected Monthly Collections Forecast
    double expectedMonthlyCollections = 0.0;
    final firstDayOfNextMonth = DateTime(now.year, now.month + 1, 1);
    final activeLoans = loans.where((l) => l.isActive).toList();

    for (final loan in activeLoans) {
      final loanPayments = paymentsByLoan[loan.loanId] ?? [];
      final interest = InterestCalculator.calculateInterest(loan, loanPayments);
      final double totalDue = loan.remainingPrincipal + interest;
      if (totalDue <= 0) continue;

      final party = parties.firstWhere((p) => p.id == loan.partyId, orElse: () => parties.first);
      final financials = financialsList.firstWhere((f) => f.party.id == party.id, orElse: () => financialsList.first);

      if (loan.dueDate != null) {
        if (loan.dueDate!.isBefore(now)) {
          expectedMonthlyCollections += totalDue * (financials.recoveryProbability / 100.0);
        } else if (loan.dueDate!.isBefore(firstDayOfNextMonth)) {
          expectedMonthlyCollections += totalDue * (financials.recoveryProbability / 100.0);
        }
      } else {
        expectedMonthlyCollections += totalDue * 0.1 * (financials.recoveryProbability / 100.0);
      }
    }

    // 4. Smart Collection Priorities / Daily Follow-up Recommendations
    final List<Map<String, dynamic>> collectionPriorities = [];

    for (final loan in activeLoans) {
      final party = parties.firstWhere((p) => p.id == loan.partyId, orElse: () => parties.first);
      final financials = financialsList.firstWhere((f) => f.party.id == party.id, orElse: () => financialsList.first);
      final loanPayments = paymentsByLoan[loan.loanId] ?? [];
      final interest = InterestCalculator.calculateInterest(loan, loanPayments);
      final double totalDue = loan.remainingPrincipal + interest;

      if (totalDue <= 0) continue;

      int overdueDays = 0;
      if (loan.dueDate != null && loan.dueDate!.isBefore(now)) {
        overdueDays = now.difference(loan.dueDate!).inDays;
      }

      collectionPriorities.add({
        'loan': loan,
        'party': party,
        'financials': financials,
        'totalDue': totalDue,
        'overdueDays': overdueDays,
        'interest': interest,
      });
    }

    collectionPriorities.sort((a, b) => ((b['financials'] as PartyFinancials).recoveryPriorityScore).compareTo((a['financials'] as PartyFinancials).recoveryPriorityScore));
    final topPriorities = collectionPriorities.take(3).toList(); // Show top 3 collections

    // 5. Daily Briefing Card compilation
    final List<Map<String, dynamic>> briefingPoints = [];

    if (collectionPriorities.isNotEmpty) {
      final topCandidate = collectionPriorities.first;
      final partyName = topCandidate['party'].name;
      final totalDue = topCandidate['totalDue'] as double;
      final prob = (topCandidate['financials'] as PartyFinancials).recoveryProbability.toStringAsFixed(0);
      briefingPoints.add({
        'icon': Icons.flash_on,
        'color': AppTheme.accentTeal,
        'title': "COLLECT FIRST",
        'text': "Collect ₹${formatter.format(totalDue)} from $partyName ($prob% recovery probability). Rank #1 priority today.",
      });
    }

    final rejectedLendingProfiles = financialsList.where((f) => f.lendingRecommendation == "Reject").toList();
    if (rejectedLendingProfiles.isNotEmpty) {
      final rejectNames = rejectedLendingProfiles.map((f) => f.party.name).take(2).join(', ');
      briefingPoints.add({
        'icon': Icons.gpp_bad,
        'color': AppTheme.payableColor,
        'title': "LENDING GUARD",
        'text': "Do NOT extend new credit to $rejectNames (Lending Recommendation: REJECT).",
      });
    } else {
      briefingPoints.add({
        'icon': Icons.verified_user,
        'color': AppTheme.receivableColor,
        'title': "LENDING GUARD",
        'text': "All customers currently fit within safe credit limit policies.",
      });
    }

    briefingPoints.add({
      'icon': Icons.trending_up,
      'color': AppTheme.accentCyan,
      'title': "RECOVERY FORECAST",
      'text': "Expected collection this month is ₹${formatter.format(expectedMonthlyCollections)} based on customer risk weights.",
    });

    // 6. Largest Outstanding Accounts (Top 3)
    final sortedDebtors = List<PartyFinancials>.from(financialsList)
        .where((f) => f.party.currentBalance > 0)
        .toList()
      ..sort((a, b) => b.party.currentBalance.compareTo(a.party.currentBalance));
    final topOutstandingAccounts = sortedDebtors.take(3).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "MERCHANT COMMAND CENTER",
              style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.accentTeal.withOpacity(0.08),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.accentTeal.withOpacity(0.2)),
              ),
              child: Text(
                "DECISIONS & ACTIONS",
                style: GoogleFonts.outfit(fontSize: 8, fontWeight: FontWeight.bold, color: AppTheme.accentTeal),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // A. 30-Second Daily Briefing
        _buildDailyBriefingCard(briefingPoints),
        const SizedBox(height: 12),

        // B. Loan Recovery & Monthly Collection Forecast Card
        _buildForecastCard(expectedMonthlyCollections, formatter),
        const SizedBox(height: 12),

        // C. Recovery Target Progress Tracker Widget
        Container(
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
                    "Monthly Recovery Campaign Progress",
                    style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  Text(
                    "${(recoveryPercent * 100).toStringAsFixed(0)}% Target Met",
                    style: GoogleFonts.outfit(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.accentTeal),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                "Recovered: ${formatter.format(recoveredThisMonth)} of ${formatter.format(recoveryGoal)} goal",
                style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: recoveryPercent,
                  color: AppTheme.receivableColor,
                  backgroundColor: const Color(0xFF1E293B),
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                recoveryPercent >= 1.0 
                  ? "✓ Monthly recovery target fully achieved! Outstanding credit risk minimized."
                  : "Next step: Collect ${formatter.format(recoveryGoal - recoveredThisMonth)} to meet the monthly business safety target.",
                style: TextStyle(fontSize: 9, color: recoveryPercent >= 1.0 ? AppTheme.receivableColor : AppTheme.textSecondary, fontStyle: FontStyle.italic),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // B. High-Risk Warning Banners List
        if (highRiskParties.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.overdueColor.withOpacity(0.06),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.overdueColor.withOpacity(0.18)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.gpp_bad_outlined, color: AppTheme.overdueColor, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "CRITICAL RISK CUSTOMERS DETECTED",
                        style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.overdueColor, letterSpacing: 0.5),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        "${highRiskParties.take(2).map((h) => h.party.name).join(', ')} ${highRiskParties.length > 2 ? 'and ${highRiskParties.length - 2} others' : ''} have fallen below trust rating threshold.",
                        style: const TextStyle(fontSize: 11, color: Colors.white, height: 1.25),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Directive: Do NOT approve new manual loans for these profiles.",
                        style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // C. Today's Action Center & Follow-ups
        Text(
          "TODAY'S PRIORITY ACTIONS",
          style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
        ),
        const SizedBox(height: 8),
        if (topPriorities.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.darkCard,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Center(
              child: Text(
                "All portfolios are performing well. No follow-ups needed today.",
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
              ),
            ),
          )
        else
          Column(
            children: topPriorities.map((item) {
              final Loan loan = item['loan'];
              final Party party = item['party'];
              final PartyFinancials financials = item['financials'];
              final double totalDue = item['totalDue'];
              final int overdueDays = item['overdueDays'];
              final double recoveryProb = financials.recoveryProbability;
              final String followUpAction = financials.nextScheduledFollowUpAction;

              String actionText = "";

              if (overdueDays > 0) {
                actionText = "Overdue by $overdueDays day(s). Collect ${formatter.format(totalDue)} outstanding.";
              } else {
                final daysLeft = loan.dueDate != null ? loan.dueDate!.difference(now).inDays : 0;
                actionText = "Due in $daysLeft day(s). Follow up for collection of ${formatter.format(totalDue)}.";
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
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
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(colors: AppTheme.getAvatarGradient(party.name)),
                              ),
                              child: Center(
                                child: Text(party.name.substring(0,1).toUpperCase(), style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              party.name,
                              style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: recoveryProb >= 75
                                ? AppTheme.receivableColor.withOpacity(0.08)
                                : recoveryProb >= 50
                                    ? AppTheme.interestColor.withOpacity(0.08)
                                    : AppTheme.payableColor.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: recoveryProb >= 75
                                  ? AppTheme.receivableColor.withOpacity(0.2)
                                  : recoveryProb >= 50
                                      ? AppTheme.interestColor.withOpacity(0.2)
                                      : AppTheme.payableColor.withOpacity(0.2),
                            ),
                          ),
                          child: Text(
                            "Recovery Prob: ${recoveryProb.toStringAsFixed(0)}%",
                            style: GoogleFonts.outfit(
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                              color: recoveryProb >= 75
                                  ? AppTheme.receivableColor
                                  : recoveryProb >= 50
                                      ? AppTheme.interestColor
                                      : AppTheme.payableColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      actionText,
                      style: const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      "Suggested Next Step: $followUpAction",
                      style: GoogleFonts.outfit(fontSize: 10, color: AppTheme.accentTeal, fontStyle: FontStyle.italic),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _callClientPhone(context, party.phone),
                            icon: const Icon(Icons.phone, size: 12, color: AppTheme.accentTeal),
                            label: Text("CALL", style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(color: AppTheme.accentTeal.withOpacity(0.3)),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              padding: const EdgeInsets.symmetric(vertical: 6),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () => _sendQuickWhatsApp(context, party, loan, totalDue, overdueDays, formatter),
                            icon: const Icon(Icons.share, size: 12, color: Colors.black),
                            label: Text("WHATSAPP", style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.black)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.accentCyan,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              padding: const EdgeInsets.symmetric(vertical: 6),
                            ),
                          ),
                        ),
                      ],
                    )
                  ],
                ),
              );
            }).toList(),
          ),
        const SizedBox(height: 16),

        // D. Largest Outstanding Accounts Tracker
        Text(
          "LARGEST OUTSTANDING ACCOUNTS",
          style: GoogleFonts.outfit(fontSize: 9, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.darkCard,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withOpacity(0.02)),
          ),
          child: Column(
            children: topOutstandingAccounts.map((item) {
              final idx = topOutstandingAccounts.indexOf(item);
              final isLast = idx == topOutstandingAccounts.length - 1;
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10.0),
                    child: InkWell(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (context) => PartyDetailScreen(party: item.party)),
                        );
                      },
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: item.riskLevel == RiskLevel.critical || item.riskLevel == RiskLevel.high
                                  ? AppTheme.overdueColor
                                  : AppTheme.receivableColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.party.name,
                                  style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                                ),
                                Text(
                                  "Risk: ${item.riskLevel.toString().split('.').last.toUpperCase()} • Trust ${item.trustScore.toStringAsFixed(0)}",
                                  style: const TextStyle(fontSize: 9, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                formatter.format(item.outstandingAmount),
                                style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.receivableColor),
                              ),
                              Text(
                                item.riskLevel == RiskLevel.critical || item.riskLevel == RiskLevel.high
                                    ? "Collect Interest"
                                    : "Normal Track",
                                style: TextStyle(fontSize: 8, color: item.riskLevel == RiskLevel.critical || item.riskLevel == RiskLevel.high ? AppTheme.overdueColor : AppTheme.textSecondary, fontWeight: FontWeight.bold),
                              ),
                            ],
                          )
                        ],
                      ),
                    ),
                  ),
                  if (!isLast) const Divider(color: Color(0xFF1E293B), height: 1),
                ],
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  void _callClientPhone(BuildContext context, String phone) async {
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("No phone number linked for this customer."), backgroundColor: Colors.redAccent),
      );
      return;
    }
    
    final cleanPhone = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final Uri launchUri = Uri(
      scheme: 'tel',
      path: cleanPhone,
    );
    
    try {
      if (await canLaunchUrl(launchUri)) {
        await launchUrl(launchUri);
      } else {
        throw Exception("Could not open dialer");
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Could not start call automatically: $phone"), backgroundColor: Colors.redAccent),
      );
    }
  }

  void _sendQuickWhatsApp(
    BuildContext context,
    Party party,
    Loan loan,
    double totalDue,
    int overdueDays,
    NumberFormat formatter,
  ) async {
    final startStr = DateFormat('dd MMM yy').format(loan.startDate);
    final dueStr = loan.dueDate != null ? DateFormat('dd MMM yy').format(loan.dueDate!) : "N/A";
    
    String message = "";
    if (overdueDays > 0) {
      message = "Reminder from Smart Vyapaar Ledger:\n"
          "-----------------------------------------\n"
          "Dear ${party.name},\n"
          "Your loan of ${formatter.format(loan.principal)} started on $startStr is overdue by $overdueDays days.\n"
          "Outstanding balance due: ${formatter.format(totalDue)}.\n"
          "Please arrange for immediate repayment. Thank you!";
    } else {
      message = "Gentle Reminder from Smart Vyapaar Ledger:\n"
          "-----------------------------------------\n"
          "Dear ${party.name},\n"
          "This is a reminder that your loan started on $startStr is due on $dueStr.\n"
          "Outstanding due: ${formatter.format(totalDue)}.\n"
          "Please confirm payment status. Thank you!";
    }

    if (party.phone.isEmpty) {
      Clipboard.setData(ClipboardData(text: message));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Reminder copied! Paste on WhatsApp chat."),
          backgroundColor: AppTheme.receivableColor,
        ),
      );
      return;
    }

    final cleanPhone = party.phone.replaceAll(RegExp(r'[^0-9]'), '');
    final Uri whatsappSchemeUri = Uri.parse("whatsapp://send?phone=$cleanPhone&text=${Uri.encodeComponent(message)}");
    final Uri whatsappWebUri = Uri.parse("https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}");

    try {
      bool launched = await launchUrl(whatsappSchemeUri);
      if (!launched) {
        launched = await launchUrl(whatsappWebUri, mode: LaunchMode.externalApplication);
      }
      
      if (!launched) {
        throw Exception("Launch failed");
      }
    } catch (e) {
      Clipboard.setData(ClipboardData(text: message));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("WhatsApp link failed. Copied template to clipboard instead."),
          backgroundColor: AppTheme.payableColor,
        ),
      );
    }
  }

  Widget _buildAchievementsSlider(List<Loan> loans, List<Party> parties) {
    final int loansCount = loans.length;
    final int closedCount = loans.where((l) => !l.isActive).length;
    
    double totalRecovered = 0.0;
    for (final l in loans) {
      if (l.isLent) {
        totalRecovered += (l.principal - l.remainingPrincipal);
      }
    }

    final List<Widget> achievementCards = [];

    // Card 1: Loans Managed
    achievementCards.add(_buildAchievementCard(
      "Loans Managed",
      "$loansCount Loans",
      "${loansCount}/100 registered",
      loansCount / 100.0,
      Icons.menu_book,
      AppTheme.accentCyan,
    ));

    // Card 2: Funds Recovered
    final double recoveredLakhs = totalRecovered / 100000.0;
    achievementCards.add(_buildAchievementCard(
      "Funds Recovered",
      "${recoveredLakhs.toStringAsFixed(1)}L Recovered",
      "${totalRecovered >= 1000000 ? 'Goal ₹10L Achieved!' : 'Goal ₹10 Lakhs'}",
      (totalRecovered / 1000000.0).clamp(0.0, 1.0),
      Icons.savings_outlined,
      AppTheme.receivableColor,
    ));

    // Card 3: Closures
    achievementCards.add(_buildAchievementCard(
      "Successful Closures",
      "$closedCount Settled",
      "$closedCount/50 settled",
      closedCount / 50.0,
      Icons.task_alt,
      AppTheme.interestColor,
    ));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: Text(
            "GAMIFIED MILESTONES & ACHIEVEMENTS",
            style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.8),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 100,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: achievementCards,
          ),
        )
      ],
    );
  }

  Widget _buildAchievementCard(String title, String status, String progressLabel, double percent, IconData icon, Color color) {
    return Container(
      width: 200,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.02)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 8),
              Text(
                title.toUpperCase(),
                style: GoogleFonts.outfit(fontSize: 8, color: AppTheme.textSecondary, fontWeight: FontWeight.bold, letterSpacing: 0.5),
              ),
            ],
          ),
          const Spacer(),
          Text(
            status,
            style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: percent.clamp(0.0, 1.0),
                    color: color,
                    backgroundColor: const Color(0xFF1E293B),
                    minHeight: 4,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                "${(percent * 100).clamp(0, 100).toStringAsFixed(0)}%",
                style: GoogleFonts.outfit(fontSize: 8, color: color, fontWeight: FontWeight.bold),
              )
            ],
          )
        ],
      ),
    );
  }
}
