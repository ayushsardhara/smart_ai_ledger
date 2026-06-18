import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'dart:math' as math;
import '../../core/theme/app_theme.dart';
import '../../core/utils/interest_calculator.dart';
import '../../models/party.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../dashboard/dashboard_provider.dart';
import '../auth/auth_provider.dart';

class RepaymentWorkflowScreen extends ConsumerStatefulWidget {
  final Party? preselectedParty;
  final Loan? preselectedLoan;

  const RepaymentWorkflowScreen({
    Key? key,
    this.preselectedParty,
    this.preselectedLoan,
  }) : super(key: key);

  @override
  ConsumerState<RepaymentWorkflowScreen> createState() => _RepaymentWorkflowScreenState();
}

class _RepaymentWorkflowScreenState extends ConsumerState<RepaymentWorkflowScreen> {
  int _currentStep = 0;
  
  Party? _selectedParty;
  Loan? _selectedLoan;
  
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  DateTime _paymentDate = DateTime.now();
  
  bool _isSaving = false;
  double _interestAccrued = 0.0;

  @override
  void initState() {
    super.initState();
    _amountController.addListener(_onAmountChanged);
    
    if (widget.preselectedParty != null) {
      _selectedParty = widget.preselectedParty;
      _currentStep = 1; // Start at Loan select
    }
    if (widget.preselectedLoan != null) {
      _selectedLoan = widget.preselectedLoan;
      _currentStep = 2; // Start at Details
      _calculateInterestForSelectedLoan();
    }
  }

  @override
  void dispose() {
    _amountController.removeListener(_onAmountChanged);
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    setState(() {});
  }

  void _calculateInterestForSelectedLoan() {
    if (_selectedLoan == null) return;
    
    final firestoreService = ref.read(firestoreServiceProvider);
    final userId = ref.read(authServiceProvider).currentUserId ?? '';
    
    // We fetch payments and calculate interest synchronously using stream data cache if available,
    // or calculate it locally.
    firestoreService.getPaymentsForLoanStream(userId, _selectedLoan!.loanId).first.then((payments) {
      if (mounted) {
        setState(() {
          _interestAccrued = InterestCalculator.calculateInterest(_selectedLoan!, payments);
        });
      }
    }).catchError((e) {
      debugPrint("Error calculating interest: $e");
    });
  }

  Future<void> _submitRepayment() async {
    if (!_formKey.currentState!.validate() || _selectedParty == null || _selectedLoan == null) return;
    
    setState(() {
      _isSaving = true;
    });

    final firestoreService = ref.read(firestoreServiceProvider);
    final userId = ref.read(authServiceProvider).currentUserId ?? '';
    
    final repaymentVal = double.parse(_amountController.text.trim());
    
    final newPayment = Payment(
      paymentId: '', // Assigned by service
      loanId: _selectedLoan!.loanId,
      partyId: _selectedParty!.id,
      amount: repaymentVal,
      paymentDate: _paymentDate,
      paymentType: 'repayment',
      notes: _notesController.text.trim(),
      createdAt: DateTime.now(),
    );

    try {
      await firestoreService.addRepayment(userId, newPayment);
      
      // Invalidate providers
      ref.invalidate(loansStreamProvider);
      ref.invalidate(allPaymentsStreamProvider);
      ref.invalidate(ledgerEntriesStreamProvider);
      ref.invalidate(partiesStreamProvider);

      if (mounted) {
        setState(() {
          _isSaving = false;
          _currentStep = 3; // Go to success celebration screen
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Failed to save repayment: $e"),
            backgroundColor: AppTheme.payableColor,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final partiesAsync = ref.watch(partiesStreamProvider);
    final currencyFormatter = NumberFormat.currency(locale: 'en_IN', symbol: '₹ ', decimalDigits: 0);

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Text("Repayment Wizard", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18)),
        leading: _currentStep == 3 
            ? const SizedBox.shrink() 
            : IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(context),
              ),
      ),
      body: _isSaving
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal))
          : Column(
              children: [
                // Top Custom Step Progress Indicator
                if (_currentStep < 3) _buildStepProgressIndicator(),
                
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _buildStepContent(partiesAsync, currencyFormatter),
                  ),
                ),
                
                // Bottom control actions row
                if (_currentStep < 3) _buildControlActionsRow(),
              ],
            ),
    );
  }

  Widget _buildStepProgressIndicator() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 20),
      color: AppTheme.darkCard,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildStepNode(0, "Party"),
          _buildStepDivider(0),
          _buildStepNode(1, "Loan"),
          _buildStepDivider(1),
          _buildStepNode(2, "Details"),
        ],
      ),
    );
  }

  Widget _buildStepNode(int stepIndex, String title) {
    final bool isCompleted = _currentStep > stepIndex;
    final bool isActive = _currentStep == stepIndex;
    
    Color circleColor = Colors.transparent;
    Color borderColor = const Color(0xFF1E293B);
    Color textColor = AppTheme.textSecondary;
    Widget child = Text((stepIndex + 1).toString(), style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textSecondary));
    
    if (isCompleted) {
      circleColor = AppTheme.receivableColor.withOpacity(0.12);
      borderColor = AppTheme.receivableColor;
      child = const Icon(Icons.check, color: AppTheme.receivableColor, size: 14);
    } else if (isActive) {
      circleColor = AppTheme.accentCyan.withOpacity(0.12);
      borderColor = AppTheme.accentCyan;
      textColor = Colors.white;
      child = Text((stepIndex + 1).toString(), style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.accentCyan));
    }

    return Column(
      children: [
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: circleColor,
            shape: BoxShape.circle,
            border: Border.all(color: borderColor, width: 1.5),
          ),
          child: Center(child: child),
        ),
        const SizedBox(height: 4),
        Text(title, style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: textColor)),
      ],
    );
  }

  Widget _buildStepDivider(int afterStepIndex) {
    final isPassed = _currentStep > afterStepIndex;
    return Container(
      width: 44,
      height: 2,
      margin: const EdgeInsets.only(left: 8, right: 8, bottom: 12),
      color: isPassed ? AppTheme.receivableColor : const Color(0xFF1E293B),
    );
  }

  Widget _buildStepContent(AsyncValue<List<Party>> partiesAsync, NumberFormat formatter) {
    switch (_currentStep) {
      case 0:
        return _buildPartyStep(partiesAsync, formatter);
      case 1:
        return _buildLoanStep(formatter);
      case 2:
        return _buildDetailsStep(formatter);
      case 3:
        return _buildSuccessCelebration();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildPartyStep(AsyncValue<List<Party>> partiesAsync, NumberFormat formatter) {
    return partiesAsync.when(
      data: (list) {
        if (list.isEmpty) {
          return Center(
            child: Text(
              "No customers found in ledger.",
              style: GoogleFonts.outfit(color: AppTheme.textSecondary),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Text(
              "Select customer returning money",
              style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: list.length,
                itemBuilder: (context, index) {
                  final p = list[index];
                  final isSelected = _selectedParty?.id == p.id;
                  
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    color: isSelected ? AppTheme.accentTeal.withOpacity(0.08) : null,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: isSelected ? AppTheme.accentTeal : const Color(0xFF1E293B),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: AppTheme.getAvatarGradient(p.name)),
                        ),
                        child: Center(
                          child: Text(p.name.substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      title: Text(p.name, style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14)),
                      subtitle: Text(p.phone.isEmpty ? "No phone linked" : p.phone, style: const TextStyle(fontSize: 11)),
                      trailing: Text(
                        formatter.format(p.currentBalance.abs()),
                        style: GoogleFonts.outfit(
                          color: p.currentBalance >= 0 ? AppTheme.receivableColor : AppTheme.payableColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      onTap: () {
                        setState(() {
                          _selectedParty = p;
                          _selectedLoan = null;
                        });
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal)),
      error: (e, _) => Center(child: Text("Error: $e")),
    );
  }

  Widget _buildLoanStep(NumberFormat formatter) {
    if (_selectedParty == null) return const SizedBox.shrink();
    
    final userId = ref.read(authServiceProvider).currentUserId ?? '';
    
    return StreamBuilder<List<Loan>>(
      stream: ref.read(firestoreServiceProvider).getLoansForPartyStream(userId, _selectedParty!.id),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal));
        }
        
        final loans = snapshot.data ?? [];
        final activeLoans = loans.where((l) => l.isActive).toList();

        if (activeLoans.isEmpty) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.folder_off_outlined, size: 48, color: AppTheme.textSecondary.withOpacity(0.5)),
                const SizedBox(height: 12),
                Text(
                  "No active loans registered for this party.",
                  style: GoogleFonts.outfit(color: AppTheme.payableColor, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Text(
              "Select which loan is being cleared",
              style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.builder(
                itemCount: activeLoans.length,
                itemBuilder: (context, index) {
                  final loan = activeLoans[index];
                  final isSelected = _selectedLoan?.loanId == loan.loanId;
                  
                  return StreamBuilder<List<Payment>>(
                    stream: ref.read(firestoreServiceProvider).getPaymentsForLoanStream(userId, loan.loanId),
                    builder: (context, pSnap) {
                      final pms = pSnap.data ?? [];
                      final interest = InterestCalculator.calculateInterest(loan, pms);
                      final totalOutstanding = loan.remainingPrincipal + interest;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        color: isSelected ? AppTheme.accentTeal.withOpacity(0.08) : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: isSelected ? AppTheme.accentTeal : const Color(0xFF1E293B),
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: ListTile(
                          title: Text(
                            "Loan Principal: ${formatter.format(loan.principal)}",
                            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                          ),
                          subtitle: Text(
                            "Remaining: ${formatter.format(loan.remainingPrincipal)} • Rate: ${loan.interestRate}% (${loan.interestType == 'monthly_simple' ? 'Monthly' : 'Flat'})",
                            style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                formatter.format(totalOutstanding),
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.bold,
                                  color: loan.isLent ? AppTheme.receivableColor : AppTheme.payableColor,
                                ),
                              ),
                              Text(
                                "+${formatter.format(interest)} Int",
                                style: const TextStyle(fontSize: 8, color: AppTheme.accentCyan),
                              ),
                            ],
                          ),
                          onTap: () {
                            setState(() {
                              _selectedLoan = loan;
                              _interestAccrued = interest;
                            });
                          },
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDetailsStep(NumberFormat formatter) {
    if (_selectedLoan == null) return const SizedBox.shrink();

    final inputAmount = double.tryParse(_amountController.text.trim()) ?? 0.0;
    
    // Live Tally Computations
    final double remainingPrincipalBefore = _selectedLoan!.remainingPrincipal;
    final double remainingPrincipalAfter = math.max(0.0, remainingPrincipalBefore - inputAmount);
    
    final double totalOutstandingBefore = remainingPrincipalBefore + _interestAccrued;
    final double totalOutstandingAfter = remainingPrincipalAfter + _interestAccrued;

    return SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Text(
              "Enter payment repayment details",
              style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
            ),
            const SizedBox(height: 16),
            
            // Amount Input field
            TextFormField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: GoogleFonts.outfit(fontSize: 20, color: Colors.white, fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                labelText: "Repayment Amount (INR)",
                prefixIcon: const Icon(Icons.currency_rupee, color: AppTheme.accentCyan),
                helperText: "Outstanding remaining principal is ${formatter.format(remainingPrincipalBefore)}",
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) return "Enter repayment amount";
                final d = double.tryParse(val.trim());
                if (d == null || d <= 0) return "Enter positive number";
                return null;
              },
            ),
            const SizedBox(height: 16),
            
            // Live "Before vs After" Preview Box
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.darkCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.accentTeal.withOpacity(0.1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.analytics_outlined, color: AppTheme.accentCyan, size: 16),
                      const SizedBox(width: 8),
                      Text(
                        "LIVE PAYMENT PREVIEW TALLY",
                        style: GoogleFonts.outfit(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.textSecondary, letterSpacing: 0.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  
                  // Before vs After Rows
                  _buildTallyPreviewRow(
                    "Remaining Principal",
                    formatter.format(remainingPrincipalBefore),
                    formatter.format(remainingPrincipalAfter),
                    remainingPrincipalAfter < remainingPrincipalBefore ? AppTheme.receivableColor : null,
                  ),
                  const Divider(color: Color(0xFF1E293B), height: 16),
                  _buildTallyPreviewRow(
                    "Accrued Interest",
                    formatter.format(_interestAccrued),
                    formatter.format(_interestAccrued),
                    null,
                  ),
                  const Divider(color: Color(0xFF1E293B), height: 16),
                  _buildTallyPreviewRow(
                    "Total Outstanding Due",
                    formatter.format(totalOutstandingBefore),
                    formatter.format(totalOutstandingAfter),
                    totalOutstandingAfter < totalOutstandingBefore ? AppTheme.receivableColor : null,
                    isBold: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            
            // Date Selector
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text("Payment Receipt Date", style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
              subtitle: Text(
                DateFormat('dd MMMM yyyy').format(_paymentDate),
                style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              trailing: const Icon(Icons.calendar_today, color: AppTheme.accentCyan, size: 20),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _paymentDate,
                  firstDate: DateTime(2010),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null) {
                  setState(() => _paymentDate = picked);
                }
              },
            ),
            const SizedBox(height: 16),
            
            // Notes field
            TextFormField(
              controller: _notesController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: "Notes",
                hintText: "Add specific diary notes...",
                prefixIcon: Icon(Icons.note_alt_outlined),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildTallyPreviewRow(String label, String before, String after, Color? highlightColor, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: isBold ? 13 : 11,
            color: isBold ? Colors.white : AppTheme.textSecondary,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        Row(
          children: [
            Text(
              before,
              style: TextStyle(
                fontSize: isBold ? 13 : 11,
                color: AppTheme.textSecondary,
                decoration: TextDecoration.lineThrough,
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward, size: 10, color: AppTheme.textSecondary),
            const SizedBox(width: 8),
            Text(
              after,
              style: GoogleFonts.outfit(
                fontSize: isBold ? 14 : 12,
                color: highlightColor ?? Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        )
      ],
    );
  }

  Widget _buildSuccessCelebration() {
    final amt = double.tryParse(_amountController.text.trim()) ?? 0.0;
    
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.receivableColor.withOpacity(0.08),
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.receivableColor, width: 2),
            ),
            child: const Icon(
              Icons.check_circle_outline,
              color: AppTheme.receivableColor,
              size: 64,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            "Payment Successful!",
            style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              "Repayment of ₹${amt.toStringAsFixed(0)} has been logged on the ledger for ${_selectedParty!.name}.",
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
          ),
          const SizedBox(height: 32),
          SizedBox(
            width: 200,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CLOSE WIZARD"),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlActionsRow() {
    final isLastStep = _currentStep == 2;
    final canGoBack = _currentStep > 0 &&
        !(widget.preselectedLoan != null && _currentStep == 2) &&
        !(widget.preselectedParty != null && _currentStep == 1);

    return Container(
      padding: const EdgeInsets.all(16),
      color: AppTheme.darkCard,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            if (canGoBack) ...[
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    setState(() {
                      _currentStep--;
                    });
                  },
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF1E293B)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text("BACK", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: AppTheme.textSecondary)),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: ElevatedButton(
                onPressed: () {
                  if (_currentStep == 0 && _selectedParty != null) {
                    setState(() => _currentStep = 1);
                  } else if (_currentStep == 1 && _selectedLoan != null) {
                    setState(() {
                      _currentStep = 2;
                      _calculateInterestForSelectedLoan();
                    });
                  } else if (_currentStep == 2) {
                    _submitRepayment();
                  }
                },
                child: Text(
                  isLastStep ? "SUBMIT REPAYMENT" : "CONTINUE",
                  style: const TextStyle(color: Colors.black),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
