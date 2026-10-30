import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../models/party.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../models/ledger_entry.dart';

class FirestoreService {
  final FirebaseFirestore _firestore;
  bool _useMockMode = false;

  // In-memory Database for Mock Sandbox Mode
  static final List<Party> _mockParties = [];
  static final List<Loan> _mockLoans = [];
  static final List<Payment> _mockPayments = [];
  static final List<LedgerEntry> _mockLedgerEntries = [];

  // Stream Controllers for Mock Mode
  final StreamController<List<Party>> _partiesController = StreamController<List<Party>>.broadcast();
  final StreamController<List<Loan>> _loansController = StreamController<List<Loan>>.broadcast();
  final StreamController<List<LedgerEntry>> _ledgerEntriesController = StreamController<List<LedgerEntry>>.broadcast();
  final Map<String, StreamController<List<Loan>>> _partyLoanControllers = {};
  final Map<String, StreamController<List<LedgerEntry>>> _partyLedgerControllers = {};

  FirestoreService({FirebaseFirestore? firestore}) : _firestore = firestore ?? FirebaseFirestore.instance {
    // Check if Firebase is available, fallback to mock mode if not
    try {
      final doc = _firestore.collection('test').doc();
      _useMockMode = false;
    } catch (e) {
      _useMockMode = true;
      debugPrint("Firebase not ready. Running in Mock Mode: $e");
    }
    _seedMockData();
    debugPrint("FirestoreService initialized. Mock Mode active: $_useMockMode");
  }

  bool get isMockMode => _useMockMode;

  void _seedMockData() {
    if (_mockParties.isNotEmpty) return;
    
    // Seed initial demo data for testing
    final y2023 = DateTime(2023, 6, 15);
    final y2024 = DateTime(2024, 2, 10);
    final y2025 = DateTime(2025, 11, 20);

    _mockParties.addAll([
      Party(
        id: "p1",
        name: "Ramesh Bhai (Tile Dealer)",
        phone: "+919898012345",
        address: "101 Ceramic Plaza, Morbi, Gujarat",
        notes: "Major supplier for vitrified tiles",
        currentBalance: 150000.0,
        totalInterestEarned: 0.0,
        lastTransactionAt: y2025,
        createdAt: y2023,
      ),
      Party(
        id: "p2",
        name: "Mahesh Patel (Broker)",
        phone: "+919876543211",
        address: "Sector-5, Gandhinagar, Gujarat",
        notes: "Broker for local real estate deals",
        currentBalance: -50000.0, // Payable
        totalInterestEarned: 0.0,
        lastTransactionAt: y2024,
        createdAt: y2024,
      ),
      Party(
        id: "p3",
        name: "Suresh Shah (Lender)",
        phone: "+919909012345",
        address: "Morbi Main Bazaar, Gujarat",
        notes: "Local merchant financier",
        currentBalance: 0.0,
        totalInterestEarned: 0.0,
        lastTransactionAt: y2023,
        createdAt: y2023,
      ),
    ]);

    _mockLoans.addAll([
      Loan(
        loanId: "l1",
        partyId: "p1",
        type: "lent",
        principal: 100000.0,
        remainingPrincipal: 100000.0,
        interestRate: 2.0, // 2% per month
        interestType: "monthly_simple",
        startDate: y2023,
        notes: "Opening balance lent for stock expansion",
        status: "active",
        createdAt: y2023,
      ),
      Loan(
        loanId: "l2",
        partyId: "p1",
        type: "lent",
        principal: 50000.0,
        remainingPrincipal: 50000.0,
        interestRate: 3.0,
        interestType: "monthly_simple",
        startDate: y2025,
        notes: "Second batch tiles payment credit",
        status: "active",
        createdAt: y2025,
      ),
      Loan(
        loanId: "l3",
        partyId: "p2",
        type: "borrowed",
        principal: 50000.0,
        remainingPrincipal: 50000.0,
        interestRate: 0.0,
        interestType: "flat",
        startDate: y2024,
        notes: "Brokerage advance commission",
        status: "active",
        createdAt: y2024,
      ),
    ]);

    _mockLedgerEntries.addAll([
      LedgerEntry(
        entryId: "le1",
        partyId: "p1",
        loanId: "l1",
        type: "loan_created",
        amount: 100000.0,
        description: "New loan of INR 100000.00 created. Interest: 2% (monthly_simple).",
        createdAt: y2023,
      ),
      LedgerEntry(
        entryId: "le2",
        partyId: "p1",
        loanId: "l2",
        type: "loan_created",
        amount: 50000.0,
        description: "New loan of INR 50000.00 created. Interest: 3% (monthly_simple).",
        createdAt: y2025,
      ),
      LedgerEntry(
        entryId: "le3",
        partyId: "p2",
        loanId: "l3",
        type: "loan_created",
        amount: 50000.0,
        description: "New loan of INR 50000.00 created. Interest: 0% (flat).",
        createdAt: y2024,
      ),
    ]);
  }

  /// STREAM: Get all Parties
  Stream<List<Party>> getPartiesStream(String userId) {
    if (_useMockMode) {
      Timer.run(() => _partiesController.add(List.from(_mockParties)));
      return _partiesController.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('parties')
        .orderBy('name')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => Party.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get a specific Party by ID
  Stream<Party> getPartyStream(String userId, String partyId) {
    if (_useMockMode) {
      final StreamController<Party> controller = StreamController<Party>.broadcast();
      Timer.periodic(const Duration(milliseconds: 500), (timer) {
        if (controller.isClosed) {
          timer.cancel();
          return;
        }
        final idx = _mockParties.indexWhere((p) => p.id == partyId);
        if (idx != -1) {
          controller.add(_mockParties[idx]);
        }
      });
      return controller.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('parties')
        .doc(partyId)
        .snapshots()
        .map((doc) => Party.fromFirestore(doc));
  }

  /// STREAM: Get Loans for specific Party
  Stream<List<Loan>> getLoansForPartyStream(String userId, String partyId) {
    if (_useMockMode) {
      final controller = _partyLoanControllers.putIfAbsent(partyId, () => StreamController<List<Loan>>.broadcast());
      final filtered = _mockLoans.where((l) => l.partyId == partyId).toList();
      filtered.sort((a, b) => b.startDate.compareTo(a.startDate)); // Date descending
      Timer.run(() => controller.add(filtered));
      return controller.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('loans')
        .where('party_id', isEqualTo: partyId)
        .orderBy('start_date', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => Loan.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get all active loans for user
  Stream<List<Loan>> getRecentLoansStream(String userId, {int limit = 100}) {
    if (_useMockMode) {
      final sorted = List<Loan>.from(_mockLoans);
      sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final limited = sorted.take(limit).toList();
      Timer.run(() => _loansController.add(limited));
      return _loansController.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('loans')
        .orderBy('start_date', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => Loan.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get Payments for a Loan
  Stream<List<Payment>> getPaymentsForLoanStream(String userId, String loanId) {
    if (_useMockMode) {
      final StreamController<List<Payment>> controller = StreamController<List<Payment>>.broadcast();
      final filtered = _mockPayments.where((pm) => pm.loanId == loanId).toList();
      filtered.sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
      Timer.run(() => controller.add(filtered));
      return controller.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('payments')
        .where('loan_id', isEqualTo: loanId)
        .orderBy('payment_date', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => Payment.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get all Payments for user
  Stream<List<Payment>> getAllPaymentsStream(String userId) {
    if (_useMockMode) {
      final StreamController<List<Payment>> controller = StreamController<List<Payment>>.broadcast();
      Timer.run(() => controller.add(List.from(_mockPayments)));
      return controller.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('payments')
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => Payment.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get Ledger Entries (timeline) for Party
  Stream<List<LedgerEntry>> getLedgerEntriesForPartyStream(String userId, String partyId) {
    if (_useMockMode) {
      final controller = _partyLedgerControllers.putIfAbsent(partyId, () => StreamController<List<LedgerEntry>>.broadcast());
      final filtered = _mockLedgerEntries.where((le) => le.partyId == partyId).toList();
      filtered.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      Timer.run(() => controller.add(filtered));
      return controller.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('ledger_entries')
        .where('party_id', isEqualTo: partyId)
        .orderBy('created_at', descending: true)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => LedgerEntry.fromFirestore(doc)).toList();
    });
  }

  /// STREAM: Get Recent Ledger Entries (auditable feed)
  Stream<List<LedgerEntry>> getRecentLedgerEntriesStream(String userId, {int limit = 20}) {
    if (_useMockMode) {
      final sorted = List<LedgerEntry>.from(_mockLedgerEntries);
      sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final limited = sorted.take(limit).toList();
      Timer.run(() => _ledgerEntriesController.add(limited));
      return _ledgerEntriesController.stream;
    }

    return _firestore
        .collection('users')
        .doc(userId)
        .collection('ledger_entries')
        .orderBy('created_at', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      return snapshot.docs.map((doc) => LedgerEntry.fromFirestore(doc)).toList();
    });
  }

  /// HELPER: Find party by name (case-insensitive)
  Future<Party?> findPartyByName(String userId, String partyName) async {
    final cleanName = partyName.trim().toLowerCase();
    if (_useMockMode) {
      final idx = _mockParties.indexWhere((p) => p.name.trim().toLowerCase() == cleanName);
      return idx != -1 ? _mockParties[idx] : null;
    }
    final partiesCollection = _firestore.collection('users').doc(userId).collection('parties');
    final query = await partiesCollection.where('name', isEqualTo: partyName.trim()).limit(1).get();
    if (query.docs.isNotEmpty) {
      return Party.fromFirestore(query.docs.first);
    }
    // Case-insensitive fallback
    final allDocs = await partiesCollection.get();
    for (final doc in allDocs.docs) {
      final data = doc.data() as Map<String, dynamic>;
      if ((data['name'] ?? '').toString().trim().toLowerCase() == cleanName) {
        return Party.fromFirestore(doc);
      }
    }
    return null;
  }

  /// HELPER: Get active loans for a party
  Future<List<Loan>> getActiveLoansForParty(String userId, String partyId) async {
    if (_useMockMode) {
      final active = _mockLoans.where((l) => l.partyId == partyId && l.isActive).toList();
      active.sort((a, b) => a.startDate.compareTo(b.startDate));
      return active;
    }
    final loansCollection = _firestore.collection('users').doc(userId).collection('loans');
    final query = await loansCollection
        .where('party_id', isEqualTo: partyId)
        .where('status', isEqualTo: 'active')
        .get();
    final loans = query.docs.map((doc) => Loan.fromFirestore(doc)).toList();
    loans.sort((a, b) => a.startDate.compareTo(b.startDate));
    return loans;
  }

  /// METHOD: Save new Loan document
  Future<String> addLoan(String userId, Loan loan, String partyName, {String? partyPhone}) async {
    final loanId = const Uuid().v4();
    final now = DateTime.now();

    if (_useMockMode) {
      await Future.delayed(const Duration(milliseconds: 400));

      // Get or create Party in mock memory
      int partyIdx = _mockParties.indexWhere((p) => p.name.trim().toLowerCase() == partyName.trim().toLowerCase());
      late String partyId;
      final balanceDelta = loan.type == 'lent' ? loan.principal : -loan.principal;

      if (partyIdx == -1) {
        partyId = const Uuid().v4();
        final newParty = Party(
          id: partyId,
          name: partyName,
          phone: partyPhone ?? '',
          currentBalance: balanceDelta,
          totalInterestEarned: 0,
          lastTransactionAt: loan.startDate,
          createdAt: now,
        );
        _mockParties.add(newParty);
      } else {
        partyId = _mockParties[partyIdx].id;
        final currentParty = _mockParties[partyIdx];
        final existingPhone = currentParty.phone;
        final updatedPhone = (existingPhone.isEmpty && partyPhone != null) ? partyPhone : existingPhone;
        _mockParties[partyIdx] = currentParty.copyWith(
          phone: updatedPhone,
          currentBalance: currentParty.currentBalance + balanceDelta,
          lastTransactionAt: loan.startDate.isAfter(currentParty.lastTransactionAt) ? loan.startDate : currentParty.lastTransactionAt,
        );
      }

      final loanToSave = Loan(
        loanId: loanId,
        partyId: partyId,
        type: loan.type,
        principal: loan.principal,
        remainingPrincipal: loan.principal,
        interestRate: loan.interestRate,
        interestType: loan.interestType,
        startDate: loan.startDate,
        dueDate: loan.dueDate,
        status: 'active',
        notes: loan.notes,
        createdAt: now,
      );
      _mockLoans.add(loanToSave);

      // Ledger Entry
      final desc = "New loan of INR ${loan.principal.toStringAsFixed(2)} created. Interest: ${loan.interestRate}% (${loan.interestType}).";
      _mockLedgerEntries.add(LedgerEntry(
        entryId: const Uuid().v4(),
        partyId: partyId,
        loanId: loanId,
        type: "loan_created",
        amount: loan.principal,
        description: desc,
        createdAt: loan.startDate,
      ));

      // Push updates
      _partiesController.add(List.from(_mockParties));
      _loansController.add(List.from(_mockLoans..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      _ledgerEntriesController.add(List.from(_mockLedgerEntries..sort((a,b) => b.createdAt.compareTo(a.createdAt))));

      if (_partyLoanControllers.containsKey(partyId)) {
        _partyLoanControllers[partyId]!.add(_mockLoans.where((l) => l.partyId == partyId).toList());
      }
      if (_partyLedgerControllers.containsKey(partyId)) {
        _partyLedgerControllers[partyId]!.add(_mockLedgerEntries.where((le) => le.partyId == partyId).toList());
      }

      return loanId;
    }

    try {
      final partiesCollection = _firestore.collection('users').doc(userId).collection('parties');
      final query = await partiesCollection.where('name', isEqualTo: partyName).limit(1).get();
      
      late String partyId;
      final balanceDelta = loan.type == 'lent' ? loan.principal : -loan.principal;

      if (query.docs.isEmpty) {
        final partyDoc = partiesCollection.doc();
        partyId = partyDoc.id;
        await partyDoc.set({
          'name': partyName,
          'phone': partyPhone ?? '',
          'address': '',
          'notes': '',
          'current_net_balance': balanceDelta,
          'current_balance': balanceDelta,
          'total_interest_earned': 0.0,
          'last_transaction_at': Timestamp.fromDate(loan.startDate),
          'created_at': Timestamp.fromDate(now),
        });
      } else {
        final partyDoc = query.docs.first;
        partyId = partyDoc.id;
        final data = partyDoc.data() as Map<String, dynamic>?;
        final currentBalance = ((data?['current_net_balance'] ?? 0.0) as num).toDouble();
        final existingPhone = data?['phone'] as String? ?? '';
        
        final updates = <String, dynamic>{
          'current_net_balance': currentBalance + balanceDelta,
          'current_balance': currentBalance + balanceDelta,
          'last_transaction_at': Timestamp.fromDate(loan.startDate),
        };
        if (existingPhone.isEmpty && partyPhone != null && partyPhone.isNotEmpty) {
          updates['phone'] = partyPhone;
        }
        await partyDoc.reference.update(updates);
      }

      final txDoc = _firestore.collection('users').doc(userId).collection('loans').doc();
      final loanToSave = Loan(
        loanId: txDoc.id,
        partyId: partyId,
        type: loan.type,
        principal: loan.principal,
        remainingPrincipal: loan.principal,
        interestRate: loan.interestRate,
        interestType: loan.interestType,
        startDate: loan.startDate,
        dueDate: loan.dueDate,
        status: 'active',
        notes: loan.notes,
        createdAt: now,
      );
      await txDoc.set(loanToSave.toFirestore());

      // Write Ledger Entry
      final entryDoc = _firestore.collection('users').doc(userId).collection('ledger_entries').doc();
      final desc = "New loan of INR ${loan.principal.toStringAsFixed(2)} created. Interest: ${loan.interestRate}% (${loan.interestType}).";
      final entry = LedgerEntry(
        entryId: entryDoc.id,
        partyId: partyId,
        loanId: txDoc.id,
        type: "loan_created",
        amount: loan.principal,
        description: desc,
        createdAt: loan.startDate,
      );
      await entryDoc.set(entry.toFirestore());

      return txDoc.id;
    } catch (e) {
      debugPrint("FirestoreService addLoan error: $e");
      rethrow;
    }
  }

  /// METHOD: Save repayment allocation
  Future<String> addRepayment(String userId, Payment payment) async {
    final payId = const Uuid().v4();
    final now = DateTime.now();

    if (_useMockMode) {
      await Future.delayed(const Duration(milliseconds: 400));

      final loanIdx = _mockLoans.indexWhere((l) => l.loanId == payment.loanId);
      if (loanIdx == -1) throw Exception("Loan not found");

      final targetLoan = _mockLoans[loanIdx];
      final newRemaining = targetLoan.remainingPrincipal - payment.amount;
      final isClosed = newRemaining <= 0.01;
      final finalRemaining = isClosed ? 0.0 : newRemaining;

      _mockLoans[loanIdx] = targetLoan.copyWith(
        remainingPrincipal: finalRemaining,
        status: isClosed ? 'closed' : 'active',
      );

      final paymentToSave = Payment(
        paymentId: payId,
        loanId: payment.loanId,
        partyId: payment.partyId,
        amount: payment.amount,
        paymentDate: payment.paymentDate,
        paymentType: 'repayment',
        notes: payment.notes,
        createdAt: now,
      );
      _mockPayments.add(paymentToSave);

      // Ledger timeline entries
      final desc = "Repayment of INR ${payment.amount.toStringAsFixed(2)} received/paid. Remaining Principal: INR ${finalRemaining.toStringAsFixed(2)}.";
      _mockLedgerEntries.add(LedgerEntry(
        entryId: const Uuid().v4(),
        partyId: payment.partyId,
        loanId: payment.loanId,
        type: "repayment",
        amount: payment.amount,
        description: desc,
        createdAt: payment.paymentDate,
      ));

      if (isClosed) {
        _mockLedgerEntries.add(LedgerEntry(
          entryId: const Uuid().v4(),
          partyId: payment.partyId,
          loanId: payment.loanId,
          type: "loan_closed",
          amount: 0.0,
          description: "Loan ${payment.loanId} fully settled and closed.",
          createdAt: payment.paymentDate,
        ));
      }

      // Update Party balance
      final partyIdx = _mockParties.indexWhere((p) => p.id == payment.partyId);
      if (partyIdx != -1) {
        final currentParty = _mockParties[partyIdx];
        final balanceDelta = targetLoan.type == 'lent' ? -payment.amount : payment.amount;
        _mockParties[partyIdx] = currentParty.copyWith(
          currentBalance: currentParty.currentBalance + balanceDelta,
          lastTransactionAt: payment.paymentDate,
        );
      }

      // Push updates
      _partiesController.add(List.from(_mockParties));
      _loansController.add(List.from(_mockLoans..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      _ledgerEntriesController.add(List.from(_mockLedgerEntries..sort((a,b) => b.createdAt.compareTo(a.createdAt))));

      if (_partyLoanControllers.containsKey(payment.partyId)) {
        _partyLoanControllers[payment.partyId]!.add(_mockLoans.where((l) => l.partyId == payment.partyId).toList());
      }
      if (_partyLedgerControllers.containsKey(payment.partyId)) {
        _partyLedgerControllers[payment.partyId]!.add(_mockLedgerEntries.where((le) => le.partyId == payment.partyId).toList());
      }

      return payId;
    }

    try {
      final loansCollection = _firestore.collection('users').doc(userId).collection('loans');
      final loanDocRef = loansCollection.doc(payment.loanId);
      final loanDoc = await loanDocRef.get();
      if (!loanDoc.exists) throw Exception("Loan not found");

      final loanData = loanDoc.data() as Map<String, dynamic>;
      final loanType = loanData['type'] ?? 'lent';
      final remPrincipal = (loanData['remaining_principal'] ?? loanData['principal'] ?? 0.0).toDouble();

      final newRemaining = remPrincipal - payment.amount;
      final isClosed = newRemaining <= 0.01;
      final finalRemaining = isClosed ? 0.0 : newRemaining;

      // 1. Save repayment
      final payDocRef = _firestore.collection('users').doc(userId).collection('payments').doc();
      final finalPayment = Payment(
        paymentId: payDocRef.id,
        loanId: payment.loanId,
        partyId: payment.partyId,
        amount: payment.amount,
        paymentDate: payment.paymentDate,
        paymentType: 'repayment',
        notes: payment.notes,
        createdAt: now,
      );
      await payDocRef.set(finalPayment.toFirestore());

      // 2. Update Loan Status and remaining principal
      await loanDocRef.update({
        'remaining_principal': finalRemaining,
        'status': isClosed ? 'closed' : 'active',
      });

      // 3. Create Ledger Entry
      final entryDocRef = _firestore.collection('users').doc(userId).collection('ledger_entries').doc();
      final desc = "Repayment of INR ${payment.amount.toStringAsFixed(2)} received/paid. Remaining Principal: INR ${finalRemaining.toStringAsFixed(2)}.";
      final entry = LedgerEntry(
        entryId: entryDocRef.id,
        partyId: payment.partyId,
        loanId: payment.loanId,
        type: "repayment",
        amount: payment.amount,
        description: desc,
        createdAt: payment.paymentDate,
      );
      await entryDocRef.set(entry.toFirestore());

      if (isClosed) {
        final closeDocRef = _firestore.collection('users').doc(userId).collection('ledger_entries').doc();
        final closeEntry = LedgerEntry(
          entryId: closeDocRef.id,
          partyId: payment.partyId,
          loanId: payment.loanId,
          type: "loan_closed",
          amount: 0.0,
          description: "Loan ${payment.loanId} fully settled and closed.",
          createdAt: payment.paymentDate,
        );
        await closeDocRef.set(closeEntry.toFirestore());
      }

      // 4. Update Party Balance
      final partyDocRef = _firestore.collection('users').doc(userId).collection('parties').doc(payment.partyId);
      final partyDoc = await partyDocRef.get();
      if (partyDoc.exists) {
        final currentBalance = ((partyDoc.data() as Map<String, dynamic>?)?['current_net_balance'] ?? 0.0).toDouble();
        final balanceDelta = loanType == 'lent' ? -payment.amount : payment.amount;
        await partyDocRef.update({
          'current_net_balance': currentBalance + balanceDelta,
          'current_balance': currentBalance + balanceDelta,
          'last_transaction_at': Timestamp.fromDate(payment.paymentDate),
        });
      }

      return payDocRef.id;
    } catch (e) {
      debugPrint("FirestoreService addRepayment error: $e");
      rethrow;
    }
  }

  /// METHOD: Revert/Delete transaction
  Future<void> revertTransaction(String userId, String txId, String type) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(milliseconds: 300));
      
      // If it's a loan
      if (type == 'lent' || type == 'borrowed' || type == 'loan_created') {
        final loanIdx = _mockLoans.indexWhere((l) => l.loanId == txId);
        if (loanIdx != -1) {
          final loan = _mockLoans[loanIdx];
          final partyId = loan.partyId;
          final principal = loan.principal;
          final loanType = loan.type;
          
          // Remove loan
          _mockLoans.removeAt(loanIdx);
          
          // Remove ledger entries associated with this loan
          _mockLedgerEntries.removeWhere((le) => le.loanId == txId);
          
          // Revert Party balance
          final partyIdx = _mockParties.indexWhere((p) => p.id == partyId);
          if (partyIdx != -1) {
            final currentParty = _mockParties[partyIdx];
            final balanceDelta = loanType == 'lent' ? -principal : principal;
            _mockParties[partyIdx] = currentParty.copyWith(
              currentBalance: currentParty.currentBalance - balanceDelta,
            );
          }
        }
      } 
      // If it's a repayment
      else {
        final payIdx = _mockPayments.indexWhere((p) => p.paymentId == txId);
        if (payIdx != -1) {
          final payment = _mockPayments[payIdx];
          final partyId = payment.partyId;
          final loanId = payment.loanId;
          final amount = payment.amount;
          
          // Remove payment
          _mockPayments.removeAt(payIdx);
          
          // Find matching loan to revert remaining principal and status
          final loanIdx = _mockLoans.indexWhere((l) => l.loanId == loanId);
          String loanType = 'lent';
          if (loanIdx != -1) {
            final targetLoan = _mockLoans[loanIdx];
            loanType = targetLoan.type;
            _mockLoans[loanIdx] = targetLoan.copyWith(
              remainingPrincipal: targetLoan.remainingPrincipal + amount,
              status: 'active',
            );
          }
          
          // Remove ledger entries of type repayment/loan_closed for this loan/payment
          _mockLedgerEntries.removeWhere((le) => le.loanId == loanId && le.type == 'repayment' && le.amount == amount);
          _mockLedgerEntries.removeWhere((le) => le.loanId == loanId && le.type == 'loan_closed');
          
          // Revert Party balance
          final partyIdx = _mockParties.indexWhere((p) => p.id == partyId);
          if (partyIdx != -1) {
            final currentParty = _mockParties[partyIdx];
            final balanceDelta = loanType == 'lent' ? -amount : amount;
            _mockParties[partyIdx] = currentParty.copyWith(
              currentBalance: currentParty.currentBalance - balanceDelta,
            );
          }
        }
      }
      
      // Push updates
      _partiesController.add(List.from(_mockParties));
      _loansController.add(List.from(_mockLoans..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      _ledgerEntriesController.add(List.from(_mockLedgerEntries..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      return;
    }

    try {
      if (type == 'lent' || type == 'borrowed' || type == 'loan_created') {
        final loanDocRef = _firestore.collection('users').doc(userId).collection('loans').doc(txId);
        final loanDoc = await loanDocRef.get();
        if (loanDoc.exists) {
          final loanData = loanDoc.data() as Map<String, dynamic>;
          final partyId = loanData['party_id'] as String;
          final principal = (loanData['principal'] ?? 0.0).toDouble();
          final loanType = loanData['type'] ?? 'lent';
          
          // Delete loan
          await loanDocRef.delete();
          
          // Delete ledger entries associated with this loan
          final ledgerCollection = _firestore.collection('users').doc(userId).collection('ledger_entries');
          final ledgerQuery = await ledgerCollection.where('loan_id', isEqualTo: txId).get();
          for (var doc in ledgerQuery.docs) {
            await doc.reference.delete();
          }
          
          // Revert Party balance
          final partyDocRef = _firestore.collection('users').doc(userId).collection('parties').doc(partyId);
          final partyDoc = await partyDocRef.get();
          if (partyDoc.exists) {
            final currentBalance = ((partyDoc.data() as Map<String, dynamic>?)?['current_net_balance'] ?? 0.0).toDouble();
            final balanceDelta = loanType == 'lent' ? -principal : principal;
            await partyDocRef.update({
              'current_net_balance': currentBalance - balanceDelta,
              'current_balance': currentBalance - balanceDelta,
            });
          }
        }
      } else {
        // Repayment
        final paymentDocRef = _firestore.collection('users').doc(userId).collection('payments').doc(txId);
        final paymentDoc = await paymentDocRef.get();
        if (paymentDoc.exists) {
          final paymentData = paymentDoc.data() as Map<String, dynamic>;
          final partyId = paymentData['party_id'] as String;
          final loanId = paymentData['loan_id'] as String;
          final amount = (paymentData['amount'] ?? 0.0).toDouble();
          
          // Delete payment
          await paymentDocRef.delete();
          
          // Retrieve loan to revert remaining principal
          final loanDocRef = _firestore.collection('users').doc(userId).collection('loans').doc(loanId);
          final loanDoc = await loanDocRef.get();
          String loanType = 'lent';
          if (loanDoc.exists) {
            final loanData = loanDoc.data() as Map<String, dynamic>;
            loanType = loanData['type'] ?? 'lent';
            final remPrincipal = (loanData['remaining_principal'] ?? loanData['principal'] ?? 0.0).toDouble();
            await loanDocRef.update({
              'remaining_principal': remPrincipal + amount,
              'status': 'active',
            });
          }
          
          // Delete matching ledger entries
          final ledgerCollection = _firestore.collection('users').doc(userId).collection('ledger_entries');
          final ledgerQuery = await ledgerCollection.where('loan_id', isEqualTo: loanId).get();
          for (var doc in ledgerQuery.docs) {
            final data = doc.data();
            final leType = data['type'];
            final leAmount = (data['amount'] ?? 0.0).toDouble();
            if ((leType == 'repayment' && leAmount == amount) || leType == 'loan_closed') {
              await doc.reference.delete();
            }
          }
          
          // Revert Party balance
          final partyDocRef = _firestore.collection('users').doc(userId).collection('parties').doc(partyId);
          final partyDoc = await partyDocRef.get();
          if (partyDoc.exists) {
            final currentBalance = ((partyDoc.data() as Map<String, dynamic>?)?['current_net_balance'] ?? 0.0).toDouble();
            final balanceDelta = loanType == 'lent' ? -amount : amount;
            await partyDocRef.update({
              'current_net_balance': currentBalance - balanceDelta,
              'current_balance': currentBalance - balanceDelta,
            });
          }
        }
      }
    } catch (e) {
      debugPrint("FirestoreService revertTransaction error: $e");
      rethrow;
    }
  }

  /// METHOD: Delete Party and all its associated loans, payments, and ledger entries
  Future<void> deleteParty(String userId, String partyId) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(milliseconds: 400));
      
      // Remove party
      _mockParties.removeWhere((p) => p.id == partyId);
      
      // Remove loans
      _mockLoans.removeWhere((l) => l.partyId == partyId);
      
      // Remove payments
      _mockPayments.removeWhere((pm) => pm.partyId == partyId);
      
      // Remove ledger entries
      _mockLedgerEntries.removeWhere((le) => le.partyId == partyId);
      
      // Push updates to streams
      _partiesController.add(List.from(_mockParties));
      _loansController.add(List.from(_mockLoans..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      _ledgerEntriesController.add(List.from(_mockLedgerEntries..sort((a,b) => b.createdAt.compareTo(a.createdAt))));
      
      if (_partyLoanControllers.containsKey(partyId)) {
        _partyLoanControllers[partyId]!.add([]);
      }
      if (_partyLedgerControllers.containsKey(partyId)) {
        _partyLedgerControllers[partyId]!.add([]);
      }
      return;
    }

    try {
      final batch = _firestore.batch();
      
      // 1. Delete party document
      final partyRef = _firestore.collection('users').doc(userId).collection('parties').doc(partyId);
      batch.delete(partyRef);
      
      // 2. Query and delete loans
      final loansQuery = await _firestore
          .collection('users')
          .doc(userId)
          .collection('loans')
          .where('party_id', isEqualTo: partyId)
          .get();
      for (var doc in loansQuery.docs) {
        batch.delete(doc.reference);
      }
      
      // 3. Query and delete payments
      final paymentsQuery = await _firestore
          .collection('users')
          .doc(userId)
          .collection('payments')
          .where('party_id', isEqualTo: partyId)
          .get();
      for (var doc in paymentsQuery.docs) {
        batch.delete(doc.reference);
      }
      
      // 4. Query and delete ledger entries
      final ledgerQuery = await _firestore
          .collection('users')
          .doc(userId)
          .collection('ledger_entries')
          .where('party_id', isEqualTo: partyId)
          .get();
      for (var doc in ledgerQuery.docs) {
        batch.delete(doc.reference);
      }
      
      // Commit the batch
      await batch.commit();
    } catch (e) {
      debugPrint("FirestoreService deleteParty error: $e");
      rethrow;
    }
  }

  /// METHOD: Update Party details (phone, address, notes)
  Future<void> updatePartyDetails(
    String userId,
    String partyId, {
    required String phone,
    required String address,
    required String notes,
  }) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(milliseconds: 300));
      final idx = _mockParties.indexWhere((p) => p.id == partyId);
      if (idx != -1) {
        final current = _mockParties[idx];
        _mockParties[idx] = current.copyWith(
          phone: phone,
          address: address,
          notes: notes,
        );
        _partiesController.add(List.from(_mockParties));
      }
      return;
    }

    try {
      final partyDocRef = _firestore
          .collection('users')
          .doc(userId)
          .collection('parties')
          .doc(partyId);
      await partyDocRef.update({
        'phone': phone,
        'address': address,
        'notes': notes,
      });
    } catch (e) {
      debugPrint("FirestoreService updatePartyDetails error: $e");
      rethrow;
    }
  }
}
