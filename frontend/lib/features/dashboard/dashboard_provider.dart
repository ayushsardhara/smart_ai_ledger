import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/firestore_service.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/party.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../models/ledger_entry.dart';
import '../auth/auth_provider.dart';

// Firestore service provider
final firestoreServiceProvider = Provider<FirestoreService>((ref) {
  return FirestoreService();
});

// Stream of parties list for the user
final partiesStreamProvider = StreamProvider<List<Party>>((ref) {
  final firestoreService = ref.watch(firestoreServiceProvider);
  final userId = ref.watch(authServiceProvider).currentUserId;
  
  if (userId == null) return const Stream.empty();
  return firestoreService.getPartiesStream(userId);
});

// Stream of all loans for the user
final loansStreamProvider = StreamProvider<List<Loan>>((ref) {
  final firestoreService = ref.watch(firestoreServiceProvider);
  final userId = ref.watch(authServiceProvider).currentUserId;
  
  if (userId == null) return const Stream.empty();
  return firestoreService.getRecentLoansStream(userId, limit: 100);
});

// Stream of all payments for the user
final allPaymentsStreamProvider = StreamProvider<List<Payment>>((ref) {
  final firestoreService = ref.watch(firestoreServiceProvider);
  final userId = ref.watch(authServiceProvider).currentUserId;
  
  if (userId == null) return const Stream.empty();
  return firestoreService.getAllPaymentsStream(userId);
});

// Stream of recent ledger entries (auditable logs)
final ledgerEntriesStreamProvider = StreamProvider<List<LedgerEntry>>((ref) {
  final firestoreService = ref.watch(firestoreServiceProvider);
  final userId = ref.watch(authServiceProvider).currentUserId;
  
  if (userId == null) return const Stream.empty();
  return firestoreService.getRecentLedgerEntriesStream(userId, limit: 30);
});

// Computed Dashboard State class
class DashboardState {
  final double receivablePrincipal;
  final double receivableInterest;
  final double totalReceivable;
  final double payablePrincipal;
  final double payableInterest;
  final double totalPayable;
  final double runningBalance;
  final double netInterest;
  final int overduePaymentsCount;
  final List<Loan> recentLoans;
  final List<LedgerEntry> recentLedgerEntries;
  final bool isLoading;

  DashboardState({
    this.receivablePrincipal = 0.0,
    this.receivableInterest = 0.0,
    this.totalReceivable = 0.0,
    this.payablePrincipal = 0.0,
    this.payableInterest = 0.0,
    this.totalPayable = 0.0,
    this.runningBalance = 0.0,
    this.netInterest = 0.0,
    this.overduePaymentsCount = 0,
    this.recentLoans = const [],
    this.recentLedgerEntries = const [],
    this.isLoading = false,
  });
}

// State provider for computed dashboard state
final dashboardProvider = Provider<DashboardState>((ref) {
  final loansAsync = ref.watch(loansStreamProvider);
  final paymentsAsync = ref.watch(allPaymentsStreamProvider);
  final ledgerEntriesAsync = ref.watch(ledgerEntriesStreamProvider);
  
  if (loansAsync.isLoading || paymentsAsync.isLoading || ledgerEntriesAsync.isLoading) {
    return DashboardState(isLoading: true);
  }

  final loans = loansAsync.value ?? [];
  final payments = paymentsAsync.value ?? [];
  final ledgerEntries = ledgerEntriesAsync.value ?? [];

  // Group payments by loan ID
  final Map<String, List<Payment>> paymentsByLoan = {};
  for (final pm in payments) {
    paymentsByLoan.putIfAbsent(pm.loanId, () => []).add(pm);
  }

  // Calculate aggregates using client-side InterestCalculator
  final summary = InterestCalculator.calculateLedgerSummary(loans, paymentsByLoan);
  
  // Calculate overdue loans (loans past due date that are active)
  final now = DateTime.now();
  final overdueCount = loans.where((loan) => 
    loan.isActive && 
    loan.dueDate != null && 
    loan.dueDate!.isBefore(now)
  ).length;

  return DashboardState(
    receivablePrincipal: summary["receivable_principal"] ?? 0.0,
    receivableInterest: summary["receivable_interest"] ?? 0.0,
    totalReceivable: summary["total_receivable"] ?? 0.0,
    payablePrincipal: summary["payable_principal"] ?? 0.0,
    payableInterest: summary["payable_interest"] ?? 0.0,
    totalPayable: summary["total_payable"] ?? 0.0,
    runningBalance: summary["running_balance"] ?? 0.0,
    netInterest: summary["net_interest"] ?? 0.0,
    overduePaymentsCount: overdueCount,
    recentLoans: loans.take(10).toList(),
    recentLedgerEntries: ledgerEntries,
    isLoading: false,
  );
});
