import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../models/loan.dart';
import '../auth/auth_provider.dart';
import '../dashboard/dashboard_provider.dart';

class ManualEntryScreen extends ConsumerStatefulWidget {
  final String? prefilledPartyName;

  const ManualEntryScreen({Key? key, this.prefilledPartyName}) : super(key: key);

  @override
  ConsumerState<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends ConsumerState<ManualEntryScreen> {
  final _formKey = GlobalKey<FormState>();
  
  late final TextEditingController _nameController;
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _interestRateController = TextEditingController(text: "0.0");
  final TextEditingController _notesController = TextEditingController();

  String _txType = "lent"; // "lent" | "borrowed"
  String _interestType = "monthly_simple"; // "monthly_simple" | "annual_simple" | "flat"
  
  DateTime _selectedDate = DateTime.now();
  DateTime? _dueDate;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.prefilledPartyName ?? "");
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _amountController.dispose();
    _interestRateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _selectDate(BuildContext context, bool isDueDate) async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: isDueDate ? (_dueDate ?? DateTime.now().add(const Duration(days: 90))) : _selectedDate,
      firstDate: DateTime(2010),
      lastDate: DateTime(2035),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppTheme.accentTeal,
              onPrimary: Colors.black,
              surface: AppTheme.darkCard,
              onSurface: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    
    if (picked != null) {
      setState(() {
        if (isDueDate) {
          _dueDate = picked;
        } else {
          _selectedDate = picked;
        }
      });
    }
  }

  Future<void> _saveEntry() async {
    if (!_formKey.currentState!.validate()) return;
    
    setState(() {
      _isSaving = true;
    });

    final userId = ref.read(authServiceProvider).currentUserId;
    if (userId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Error: User session not active")),
      );
      setState(() => _isSaving = false);
      return;
    }

    // Build Loan object
    final amount = double.parse(_amountController.text.trim());
    final interestRate = double.parse(_interestRateController.text.trim());

    final newLoan = Loan(
      loanId: "", // resolved in FirestoreService
      partyId: "", // resolved in FirestoreService
      type: _txType,
      principal: amount,
      remainingPrincipal: amount,
      interestRate: interestRate,
      interestType: _interestType,
      startDate: _selectedDate,
      dueDate: _dueDate,
      notes: _notesController.text.trim(),
      status: "active",
      createdAt: DateTime.now(),
    );

    try {
      final firestoreService = ref.read(firestoreServiceProvider);
      final partyName = _nameController.text.trim();
      final partyPhone = _phoneController.text.trim();
      await firestoreService.addLoan(
        userId,
        newLoan,
        partyName,
        partyPhone: partyPhone.isNotEmpty ? partyPhone : null,
      );
      
      // Success! Refresh Riverpod Streams
      ref.invalidate(loansStreamProvider);
      ref.invalidate(allPaymentsStreamProvider);
      ref.invalidate(ledgerEntriesStreamProvider);
      ref.invalidate(partiesStreamProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Loan recorded successfully!"),
          backgroundColor: AppTheme.receivableColor,
        ),
      );
      
      Navigator.pop(context);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Failed to save: $e")),
      );
    } finally {
      setState(() {
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text("Create New Loan", style: GoogleFonts.outfit(fontWeight: FontWeight.bold)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Transaction type Toggle (Lent vs Borrowed)
              _buildTypeSelector(),
              const SizedBox(height: 24),
              
              // Party name input
              TextFormField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Customer / Party Name",
                  prefixIcon: Icon(Icons.person_outline, color: AppTheme.textSecondary),
                  hintText: "Enter Name (e.g. Ramesh Bhai)",
                ),
                validator: (val) => val == null || val.trim().isEmpty ? "Name is required" : null,
              ),
              const SizedBox(height: 20),
              
              TextFormField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Phone Number (Optional)",
                  prefixIcon: Icon(Icons.phone_outlined, color: AppTheme.textSecondary),
                  hintText: "Enter 10-digit number (e.g. 9898012345)",
                ),
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty && val.trim().length < 10) {
                    return "Enter a valid phone number (at least 10 digits)";
                  }
                  return null;
                },
              ),
              const SizedBox(height: 20),
              
              // Amount input
              TextFormField(
                controller: _amountController,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  labelText: "Principal Amount (₹)",
                  prefixIcon: Icon(Icons.currency_rupee, color: AppTheme.textSecondary),
                  hintText: "Enter Amount (e.g. 50000)",
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return "Amount is required";
                  if (double.tryParse(val) == null || double.parse(val) <= 0) return "Enter a valid positive amount";
                  return null;
                },
              ),
              const SizedBox(height: 24),

              // Date Picker for Backdated Entry (VERY IMPORTANT FOR PREVIOUS YEARS)
              _buildDatePickerRow("Lending Start Date", _selectedDate, () => _selectDate(context, false)),
              const SizedBox(height: 20),
              
              // Interest Section Card
              _buildInterestCard(),
              const SizedBox(height: 24),

              // Optional Fields Accordion style / standard fields
              _buildDatePickerRow(
                "Due Date (Optional)", 
                _dueDate, 
                () => _selectDate(context, true), 
                clearable: true,
                onClear: () => setState(() => _dueDate = null),
              ),
              const SizedBox(height: 20),

              TextFormField(
                controller: _notesController,
                style: const TextStyle(color: Colors.white),
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "Notes / Description",
                  prefixIcon: Icon(Icons.note_alt_outlined, color: AppTheme.textSecondary),
                  hintText: "Add details (e.g. Tile purchase bill #44)",
                ),
              ),
              const SizedBox(height: 32),

              // Save button
              if (_isSaving)
                const Center(child: CircularProgressIndicator(color: AppTheme.accentTeal))
              else
                ElevatedButton(
                  onPressed: _saveEntry,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    backgroundColor: _txType == 'lent' ? AppTheme.receivableColor : AppTheme.payableColor,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    "SAVE LOAN",
                    style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 16, letterSpacing: 0.5),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeSelector() {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _txType = "lent"),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: _txType == "lent" ? AppTheme.receivableColor.withOpacity(0.2) : AppTheme.darkCard,
                borderRadius: const BorderRadius.only(topLeft: Radius.circular(12), bottomLeft: Radius.circular(12)),
                border: Border.all(
                  color: _txType == "lent" ? AppTheme.receivableColor : Colors.white.withOpacity(0.05),
                ),
              ),
              child: Column(
                children: [
                  Icon(Icons.arrow_upward, color: _txType == "lent" ? AppTheme.receivableColor : AppTheme.textSecondary),
                  const SizedBox(height: 6),
                  Text(
                    "LENT (Receivable)",
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: _txType == "lent" ? AppTheme.receivableColor : Colors.white,
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _txType = "borrowed"),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: _txType == "borrowed" ? AppTheme.payableColor.withOpacity(0.2) : AppTheme.darkCard,
                borderRadius: const BorderRadius.only(topRight: Radius.circular(12), bottomRight: Radius.circular(12)),
                border: Border.all(
                  color: _txType == "borrowed" ? AppTheme.payableColor : Colors.white.withOpacity(0.05),
                ),
              ),
              child: Column(
                children: [
                  Icon(Icons.arrow_downward, color: _txType == "borrowed" ? AppTheme.payableColor : AppTheme.textSecondary),
                  const SizedBox(height: 6),
                  Text(
                    "BORROWED (Payable)",
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: _txType == "borrowed" ? AppTheme.payableColor : Colors.white,
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDatePickerRow(String label, DateTime? date, VoidCallback onTap, {bool clearable = false, VoidCallback? onClear}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 12)),
              const SizedBox(height: 4),
              Text(
                date == null ? "Not Set" : DateFormat('dd MMMM yyyy (EEEE)').format(date),
                style: GoogleFonts.outfit(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          Row(
            children: [
              if (clearable && date != null) ...[
                IconButton(
                  icon: const Icon(Icons.clear, color: AppTheme.payableColor, size: 20),
                  onPressed: onClear,
                ),
              ],
              IconButton(
                icon: const Icon(Icons.calendar_today, color: AppTheme.accentTeal),
                onPressed: onTap,
              ),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildInterestCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.darkCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Interest Rate settings",
            style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: TextFormField(
                  controller: _interestRateController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: "Rate (%)",
                    hintText: "0.0",
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) return "Rate is required";
                    if (double.tryParse(val) == null || double.parse(val) < 0) return "Enter a valid percentage";
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _interestType,
                  dropdownColor: AppTheme.darkCard,
                  decoration: const InputDecoration(
                    labelText: "Interest Cycle",
                  ),
                  items: const [
                    DropdownMenuItem(value: "monthly_simple", child: Text("Monthly Simple")),
                    DropdownMenuItem(value: "annual_simple", child: Text("Annual Simple")),
                    DropdownMenuItem(value: "flat", child: Text("Flat charge")),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _interestType = val;
                      });
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _interestType == "monthly_simple" 
                ? "💡 E.g. 2% Monthly Simple (popularly known as '2 taka vyaj' in local business) earns ₹2000 per month on ₹1,00,000 principal."
                : _interestType == "annual_simple"
                    ? "💡 Standard bank-style simple interest calculated annually."
                    : "💡 One-time flat fee. E.g. 5% flat fee charged on the principal amount.",
            style: GoogleFonts.outfit(color: AppTheme.textSecondary, fontSize: 11, fontStyle: FontStyle.italic),
          )
        ],
      ),
    );
  }
}
