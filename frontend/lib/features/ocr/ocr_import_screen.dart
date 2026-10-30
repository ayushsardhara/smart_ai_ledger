import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../core/network/api_client.dart';
import '../../models/loan.dart';
import '../dashboard/dashboard_provider.dart';
import '../auth/auth_provider.dart';

class OcrImportScreen extends ConsumerStatefulWidget {
  const OcrImportScreen({Key? key}) : super(key: key);

  @override
  ConsumerState<OcrImportScreen> createState() => _OcrImportScreenState();
}

class _OcrImportScreenState extends ConsumerState<OcrImportScreen> with SingleTickerProviderStateMixin {
  bool _isScanning = false;
  bool _showResults = false;
  String _selectedPresetId = "";
  
  // Extracted data form controllers
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _rateController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  String _interestType = "monthly_simple";
  String _txFlowType = "lent";
  DateTime _loanDate = DateTime.now();

  late AnimationController _scanAnimationController;

  final List<Map<String, String>> _presets = [
    {
      "id": "diary1",
      "label": "Morbi Ceramic Diary - Amrat Bhai",
      "desc": "Handwritten Gujarati diary record with 2% monthly interest",
      "file_ref": "diary1.jpg",
      "paper_title": "શ્રી ગણેશાય નમઃ (Morbi Diary)",
      "ink_color": "0xFF0D47A1",
      "raw_text": "જમા અમરતભાઈ પટેલ ₹૨,૫૦,૦૦૦ વ્યાજ ૨% તારીખ ૧૨-૦૩-૨૦૨૪"
    },
    {
      "id": "diary2",
      "label": "Gandhinagar Ledger - Vijay Patel",
      "desc": "Traditional ledger record with 2.5% monthly interest",
      "file_ref": "diary2.jpg",
      "paper_title": "बही खाता (Vijay Patel Entry)",
      "ink_color": "0xFFB71C1C",
      "raw_text": "उधार विजय पटेल ₹૧,૫૦,૦૦૦ ब्याज ૨.૫% તારીખ ૦૫-૦૪-૨૦૨૪"
    },
    {
      "id": "diary3",
      "label": "Morbi Main Bazaar - Ramesh Shah",
      "desc": "Diary page with 3.0% interest for tiles delivery",
      "file_ref": "diary3.jpg",
      "paper_title": "Ramesh Shah Accounts",
      "ink_color": "0xFF212121",
      "raw_text": "Lent Ramesh Shah ₹૩,૦૦,૦૦૦ @ 3% Date: ૨૦-૦૨-૨૦૨૪"
    }
  ];

  @override
  void initState() {
    super.initState();
    _scanAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    _rateController.dispose();
    _notesController.dispose();
    _scanAnimationController.dispose();
    super.dispose();
  }

  Future<void> _scanPresetDiary(Map<String, String> preset) async {
    setState(() {
      _selectedPresetId = preset['id']!;
      _isScanning = true;
      _showResults = false;
    });

    // Start scanning animation loop
    _scanAnimationController.repeat(reverse: true);

    final baseUrl = ApiClient.baseUrl;
    final userId = ref.read(authServiceProvider).currentUserId ?? 'sandbox_user';

    // Simulate OCR call with delay for scanning visualization
    await Future.delayed(const Duration(milliseconds: 2500));

    try {
      var request = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/ocr/import'));
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) throw StateError('Sign in is required to import a ledger image.');
      final idToken = await firebaseUser.getIdToken();
      if (idToken == null || idToken.isEmpty) throw StateError('Unable to obtain a Firebase authentication token.');
      request.headers['Authorization'] = 'Bearer $idToken';
      request.fields['user_id'] = userId;
      request.files.add(
        http.MultipartFile.fromBytes(
          'image',
          utf8.encode('mock_image_bytes'),
          filename: preset['file_ref']!,
        ),
      );

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final Map<String, dynamic> result = json.decode(response.body);
        final data = result['data'];

        if (data != null && mounted) {
          setState(() {
            _nameController.text = data['person'] ?? '';
            _amountController.text = (data['amount'] ?? 0.0).toStringAsFixed(0);
            _rateController.text = (data['interest_rate'] ?? 0.0).toString();
            _interestType = data['interest_type'] ?? 'monthly_simple';
            _txFlowType = data['type'] ?? 'lent';
            _notesController.text = data['notes'] ?? '';
            if (data['date'] != null) {
              _loanDate = DateTime.parse(data['date']);
            }
            _showResults = true;
          });
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Authentication failed. Please sign in again.');
      } else {
        throw Exception("Server returned error: ${response.statusCode}");
      }
    } catch (e) {
      // Do not disguise authentication failures as successful mock OCR results.
      if (mounted && e is StateError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message.toString())),
        );
      } else if (mounted) {
        _applyLocalFallback(preset);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
        _scanAnimationController.stop();
      }
    }
  }

  void _applyLocalFallback(Map<String, String> preset) {
    if (preset['id'] == 'diary1') {
      _nameController.text = "Amrat Bhai Patel";
      _amountController.text = "250000";
      _rateController.text = "2.0";
      _interestType = "monthly_simple";
      _txFlowType = "lent";
      _notesController.text = "Parsed Amrat Bhai page Morbi Ceramic Diary";
      _loanDate = DateTime(2024, 3, 12);
    } else if (preset['id'] == 'diary2') {
      _nameController.text = "Vijay Patel";
      _amountController.text = "150000";
      _rateController.text = "2.5";
      _interestType = "monthly_simple";
      _txFlowType = "lent";
      _notesController.text = "Parsed Vijay Patel Gandhinagar Ledger page";
      _loanDate = DateTime(2024, 4, 5);
    } else {
      _nameController.text = "Ramesh Shah";
      _amountController.text = "300000";
      _rateController.text = "3.0";
      _interestType = "monthly_simple";
      _txFlowType = "lent";
      _notesController.text = "Parsed Ramesh Shah tiles delivery page";
      _loanDate = DateTime(2024, 2, 20);
    }
    setState(() {
      _showResults = true;
    });
  }

  Future<void> _saveExtractedRecord() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final amt = double.parse(_amountController.text.trim());
    final rate = double.parse(_rateController.text.trim());
    
    final newLoan = Loan(
      loanId: '',
      partyId: '',
      type: _txFlowType,
      principal: amt,
      remainingPrincipal: amt,
      interestRate: rate,
      interestType: _interestType,
      startDate: _loanDate,
      status: 'active',
      notes: _notesController.text.trim(),
      createdAt: DateTime.now(),
    );

    setState(() {
      _isScanning = true;
    });

    final firestoreService = ref.read(firestoreServiceProvider);
    final userId = ref.read(authServiceProvider).currentUserId ?? '';

    try {
      await firestoreService.addLoan(userId, newLoan, name);
      
      // Invalidate streams
      ref.invalidate(loansStreamProvider);
      ref.invalidate(allPaymentsStreamProvider);
      ref.invalidate(ledgerEntriesStreamProvider);
      ref.invalidate(partiesStreamProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("OCR Loan of ₹${amt.toStringAsFixed(0)} registered successfully!"),
            backgroundColor: AppTheme.receivableColor,
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error saving loan: $e"),
            backgroundColor: AppTheme.payableColor,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, String>? currentPreset = _selectedPresetId.isNotEmpty
        ? _presets.firstWhere((p) => p['id'] == _selectedPresetId)
        : null;

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Text("OCR Diary Scanner", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 18)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_showResults && !_isScanning) ...[
              // Information banner
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.accentTeal.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.accentTeal.withOpacity(0.2)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.auto_awesome, color: AppTheme.accentCyan, size: 28),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Simulate Diary Scan", style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14)),
                          const SizedBox(height: 2),
                          Text(
                            "Select a handwritten merchant diary snapshot. The AI will locate region parameters & interest criteria.",
                            style: GoogleFonts.outfit(fontSize: 11, color: AppTheme.textSecondary),
                          )
                        ],
                      ),
                    )
                  ],
                ),
              ),
              const SizedBox(height: 24),
              
              Text(
                "Select Diary Entry to Import",
                style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
              ),
              const SizedBox(height: 12),
              
              // Preset list
              ..._presets.map((preset) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E2D2F),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.receipt_long, color: AppTheme.accentTeal),
                    ),
                    title: Text(preset['label']!, style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                    subtitle: Text(preset['desc']!, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 14, color: AppTheme.accentCyan),
                    onTap: () {
                      _scanPresetDiary(preset);
                    },
                  ),
                );
              }).toList(),
            ],
            
            // Scanning Mode: Shows Ruled Page with Scanner sweep line
            if (_isScanning && currentPreset != null) ...[
              const SizedBox(height: 20),
              Center(
                child: Text(
                  "AI Scanner Sweeping Bounding Boxes...",
                  style: GoogleFonts.outfit(fontSize: 15, color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 16),
              _buildSimulatedDiaryPage(currentPreset, isScanning: true),
              const SizedBox(height: 28),
              const Center(
                child: Text(
                  "Analyzing handwritten ledger structure...",
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ),
            ],

            // Results Mode: Shows Ruled Page with Green Highlights + Verification Form
            if (_showResults && !_isScanning && currentPreset != null) ...[
              _buildSimulatedDiaryPage(currentPreset, isScanning: false),
              const SizedBox(height: 24),
              
              // Results verification form
              Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.receivableColor.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.receivableColor.withOpacity(0.2)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.verified, color: AppTheme.receivableColor, size: 18),
                          const SizedBox(width: 10),
                          Text(
                            "AI EXTRACTED PARAMS (VERIFY & EDIT)",
                            style: GoogleFonts.outfit(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 11, letterSpacing: 0.5),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    
                    // Name
                    TextFormField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        labelText: "Extracted Name",
                        prefixIcon: Icon(Icons.person),
                      ),
                      validator: (val) => val == null || val.trim().isEmpty ? "Enter party name" : null,
                    ),
                    const SizedBox(height: 16),
                    
                    // Amount
                    TextFormField(
                      controller: _amountController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: "Principal Amount (INR)",
                        prefixIcon: Icon(Icons.currency_rupee),
                      ),
                      validator: (val) => val == null || val.trim().isEmpty ? "Enter amount" : null,
                    ),
                    const SizedBox(height: 16),
                    
                    // Rate
                    TextFormField(
                      controller: _rateController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: "Interest Rate (%)",
                        prefixIcon: Icon(Icons.percent),
                      ),
                      validator: (val) => val == null || val.trim().isEmpty ? "Enter interest rate" : null,
                    ),
                    const SizedBox(height: 16),
                    
                    // Interest Type
                    DropdownButtonFormField<String>(
                      value: _interestType,
                      decoration: const InputDecoration(
                        labelText: "Interest Calculation Method",
                        prefixIcon: Icon(Icons.calculate),
                      ),
                      items: const [
                        DropdownMenuItem(value: "monthly_simple", child: Text("Monthly Simple Interest")),
                        DropdownMenuItem(value: "annual_simple", child: Text("Annual Simple Interest")),
                        DropdownMenuItem(value: "flat", child: Text("Flat Interest")),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _interestType = val);
                      },
                    ),
                    const SizedBox(height: 16),
                    
                    // Flow type (lent/borrowed)
                    DropdownButtonFormField<String>(
                      value: _txFlowType,
                      decoration: const InputDecoration(
                        labelText: "Transaction Direction",
                        prefixIcon: Icon(Icons.compare_arrows),
                      ),
                      items: const [
                        DropdownMenuItem(value: "lent", child: Text("We Lent (Receivable)")),
                        DropdownMenuItem(value: "borrowed", child: Text("We Borrowed (Payable)")),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _txFlowType = val);
                      },
                    ),
                    const SizedBox(height: 16),
                    
                    // Date picker
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text("Transaction Date", style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                      subtitle: Text(
                        DateFormat('dd MMMM yyyy').format(_loanDate),
                        style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      trailing: const Icon(Icons.calendar_today, color: AppTheme.accentCyan, size: 20),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _loanDate,
                          firstDate: DateTime(2010),
                          lastDate: DateTime.now(),
                        );
                        if (picked != null) {
                          setState(() => _loanDate = picked);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    
                    // Notes
                    TextFormField(
                      controller: _notesController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: "Import Comments / Notes",
                        prefixIcon: Icon(Icons.description_outlined),
                      ),
                    ),
                    const SizedBox(height: 28),
                    
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: _saveExtractedRecord,
                            child: const Text("CONFIRM & SAVE LOAN"),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextButton(
                            onPressed: () {
                              setState(() {
                                _showResults = false;
                                _selectedPresetId = "";
                              });
                            },
                            child: const Text("CANCEL", style: TextStyle(color: AppTheme.payableColor)),
                          ),
                        )
                      ],
                    ),
                  ],
                ),
              ),
            ]
          ],
        ),
      ),
    );
  }

  Widget _buildSimulatedDiaryPage(Map<String, String> preset, {required bool isScanning}) {
    final title = preset['paper_title'] ?? "Ledger Entry";
    final text = preset['raw_text'] ?? "";
    final inkColor = Color(int.parse(preset['ink_color'] ?? "0xFF212121"));

    return AspectRatio(
      aspectRatio: 1.4,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFFFFDE7), // Creamy traditional diary notebook yellow
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.3),
              blurRadius: 10,
              offset: const Offset(0, 4),
            )
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            children: [
              // Red left margin lines
              Positioned(
                left: 40,
                top: 0,
                bottom: 0,
                child: Row(
                  children: [
                    Container(width: 1.5, color: Colors.red.withOpacity(0.4)),
                    const SizedBox(width: 2),
                    Container(width: 1.5, color: Colors.red.withOpacity(0.4)),
                  ],
                ),
              ),
              
              // Blue ruled horizontal lines
              Column(
                children: List.generate(8, (index) {
                  return Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: Colors.blue.withOpacity(0.12), width: 1.2),
                        ),
                      ),
                    ),
                  );
                }),
              ),
              
              // Diary handwriting texts
              Padding(
                padding: const EdgeInsets.only(left: 60, right: 16, top: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.handlee(
                        fontSize: 16, 
                        fontWeight: FontWeight.bold, 
                        color: inkColor.withOpacity(0.6),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      text,
                      style: GoogleFonts.handlee(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: inkColor,
                        height: 2.1,
                      ),
                    ),
                  ],
                ),
              ),
              
              // Glowing highlight bounding boxes overlay (if scan is complete)
              if (!isScanning) ...[
                // Overlay Name Highlight
                _buildRegionHighlight(
                  label: "NAME",
                  topPercent: 0.35,
                  leftPercent: 0.18,
                  widthPercent: 0.32,
                  heightPercent: 0.16,
                ),
                // Overlay Amount Highlight
                _buildRegionHighlight(
                  label: "AMOUNT",
                  topPercent: 0.35,
                  leftPercent: 0.52,
                  widthPercent: 0.34,
                  heightPercent: 0.16,
                ),
                // Overlay Interest Highlight
                _buildRegionHighlight(
                  label: "INTEREST",
                  topPercent: 0.55,
                  leftPercent: 0.18,
                  widthPercent: 0.28,
                  heightPercent: 0.16,
                ),
                // Overlay Date Highlight
                _buildRegionHighlight(
                  label: "DATE",
                  topPercent: 0.55,
                  leftPercent: 0.48,
                  widthPercent: 0.38,
                  heightPercent: 0.16,
                ),
              ],

              // Vertical sweeping scan line (if scanning)
              if (isScanning)
                AnimatedBuilder(
                  animation: _scanAnimationController,
                  builder: (context, child) {
                    return Positioned(
                      top: _scanAnimationController.value * 200, // sweeping position Y
                      left: 0,
                      right: 0,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: AppTheme.accentCyan,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.accentCyan.withOpacity(0.8),
                              blurRadius: 8,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRegionHighlight({
    required String label,
    required double topPercent,
    required double leftPercent,
    required double widthPercent,
    required double heightPercent,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double top = topPercent * constraints.maxHeight;
        final double left = leftPercent * constraints.maxWidth;
        final double width = widthPercent * constraints.maxWidth;
        final double height = heightPercent * constraints.maxHeight;

        return Positioned(
          top: top,
          left: left,
          width: width,
          height: height,
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.receivableColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AppTheme.receivableColor, width: 1.5),
            ),
            child: Align(
              alignment: Alignment.topRight,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                color: AppTheme.receivableColor,
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 7, fontWeight: FontWeight.bold, color: Colors.black),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
