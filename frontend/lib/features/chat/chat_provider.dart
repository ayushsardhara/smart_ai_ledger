import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/api_client.dart';
import '../../models/chat_message.dart';
import '../../models/loan.dart';
import '../../models/payment.dart';
import '../../core/services/firestore_service.dart';
import '../auth/auth_provider.dart';
import '../dashboard/dashboard_provider.dart';

class ChatState {
  final List<ChatMessage> messages;
  final bool isLoading;
  final String? error;

  ChatState({
    this.messages = const [],
    this.isLoading = false,
    this.error,
  });

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? isLoading,
    String? error,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
    );
  }
}

class ChatNotifier extends StateNotifier<ChatState> {
  final ApiClient _apiClient;
  final Ref _ref;

  ChatNotifier(this._apiClient, this._ref) : super(ChatState()) {
    _loadInitialGreeting();
  }

  void _loadInitialGreeting() {
    state = ChatState(
      messages: [
        ChatMessage(
          id: "greeting",
          sender: "ai",
          message: "Kem chho! 🙏 Kem chho, main aapka Vyapaar AI Ledger Assistant hu. Aap bol kar ya likh kar transaction record kar sakte hain.\n\n"
              "Example:\n"
              "• \"Ramesh ne 2 lakh aapya 2 taka vyaj par\"\n"
              "• \"Mahesh pase thi 50,000 levana baki che\"\n"
              "• \"Raju ne ketla paisa aapvana baki che?\"",
          timestamp: DateTime.now(),
        )
      ],
      isLoading: false,
    );
  }

  /// Sends a conversational text message to the AI backend
  Future<void> sendMessage(String text) async {
    if (text.trim().isEmpty) return;

    final userId = _ref.read(authServiceProvider).currentUserId ?? "anonymous_user";
    
    // 1. Add user message
    final userMsg = ChatMessage(
      id: const Uuid().v4(),
      sender: "user",
      message: text,
      timestamp: DateTime.now(),
    );

    state = state.copyWith(
      messages: [...state.messages, userMsg],
      isLoading: true,
      error: null,
    );

    try {
      // 2. Query Backend API
      final response = await _apiClient.sendChatMessage(userId, text);
      
      // 3. Extract transaction preview card details if returned
      Map<String, dynamic>? transactionPayload;
      if (response['intent'] == 'add_transaction' && response['transaction'] != null) {
        transactionPayload = Map<String, dynamic>.from(response['transaction']);
      }

      // 4. Create AI Response Message
      final aiMsg = ChatMessage(
        id: const Uuid().v4(),
        sender: "ai",
        message: response['ai_response'] ?? "I've recorded that.",
        timestamp: DateTime.now(),
        transactionData: transactionPayload,
      );

      state = state.copyWith(
        messages: [...state.messages, aiMsg],
        isLoading: false,
      );

      // 5. Force refresh ledger/transactions stream to update dashboard
      _ref.invalidate(loansStreamProvider);
      _ref.invalidate(allPaymentsStreamProvider);
      _ref.invalidate(ledgerEntriesStreamProvider);
      _ref.invalidate(partiesStreamProvider);

    } catch (e) {
      state = state.copyWith(
        messages: [
          ...state.messages,
          ChatMessage(
            id: const Uuid().v4(),
            sender: "ai",
            message: "Sorry, I had trouble connecting. Please ensure the backend server is running and try again.",
            timestamp: DateTime.now(),
          )
        ],
        isLoading: false,
        error: e.toString(),
      );
    }
  }

  /// Clears chat history
  void clearChat() {
    _loadInitialGreeting();
  }

  /// Confirms a pending transaction, validating draft details and routing correctly between Loan vs Repayment
  Future<void> confirmTransaction(String messageId) async {
    final messageIdx = state.messages.indexWhere((m) => m.id == messageId);
    if (messageIdx == -1 || state.messages[messageIdx].transactionData == null) return;
    
    final msg = state.messages[messageIdx];
    final tx = msg.transactionData!;
    final userId = _ref.read(authServiceProvider).currentUserId;
    if (userId == null || userId.isEmpty) {
      throw StateError("You must be signed in to confirm a transaction.");
    }
    
    String? finalTxId = tx['id'] ?? tx['transaction_id'];
    
    // If it has no ID, it means it is a pending draft and must be validated & committed
    if (finalTxId == null) {
      final rawType = (tx['type'] ?? tx['transaction_type'] ?? 'lent').toString().toLowerCase().trim();
      final name = (tx['person'] ?? '').toString().trim();
      final amount = (tx['amount'] is num)
          ? (tx['amount'] as num).toDouble()
          : double.tryParse(tx['amount']?.toString() ?? '0') ?? 0.0;
      
      // Validation: Incomplete or unsupported draft
      if (name.isEmpty || name.toLowerCase() == 'unknown' || name.toLowerCase() == 'unknown party') {
        throw ArgumentError("Customer name is missing or invalid. Please edit or re-state the transaction.");
      }
      if (amount <= 0.0) {
        throw ArgumentError("Transaction amount must be greater than zero.");
      }

      final FirestoreService firestoreService = _ref.read(firestoreServiceProvider);
      final now = DateTime.now();

      DateTime txDate = now;
      if (tx['date'] != null && tx['date'].toString().isNotEmpty) {
        try {
          txDate = DateTime.parse(tx['date'].toString());
        } catch (_) {}
      }

      if (rawType == 'repayment' || rawType == 'payment' || rawType == 'return' || rawType == 'paid_back') {
        // B. REPAYMENT FLOW
        final party = await firestoreService.findPartyByName(userId, name);
        if (party == null) {
          throw StateError("Customer '$name' does not exist in your records. Repayments can only be allocated to existing customers with active loans.");
        }

        final activeLoans = await firestoreService.getActiveLoansForParty(userId, party.id);
        if (activeLoans.isEmpty) {
          throw StateError("No active loans found for '$name' to apply this repayment of INR ${amount.toStringAsFixed(2)}.");
        }

        // Resolve target loan (oldest active loan, or match loan_id if specified in draft)
        Loan targetLoan = activeLoans.first;
        if (tx['loan_id'] != null) {
          final specified = activeLoans.firstWhere((l) => l.loanId == tx['loan_id'], orElse: () => targetLoan);
          targetLoan = specified;
        }

        final payment = Payment(
          paymentId: '',
          loanId: targetLoan.loanId,
          partyId: party.id,
          amount: amount,
          paymentDate: txDate,
          paymentType: 'repayment',
          notes: tx['notes']?.toString() ?? 'Repayment recorded via AI chat',
          createdAt: now,
        );

        finalTxId = await firestoreService.addRepayment(userId, payment);
      } else if (rawType == 'lent' || rawType == 'borrowed') {
        // A. NEW LOAN FLOW
        final rate = (tx['interest_rate'] is num)
            ? (tx['interest_rate'] as num).toDouble()
            : double.tryParse(tx['interest_rate']?.toString() ?? '0') ?? 0.0;
        final interestType = tx['interest_type']?.toString() ?? (rate > 0 ? "monthly_simple" : "flat");

        DateTime? dueDate;
        if (tx['due_date'] != null && tx['due_date'].toString().isNotEmpty) {
          try {
            dueDate = DateTime.parse(tx['due_date'].toString());
          } catch (_) {}
        } else {
          dueDate = txDate.add(const Duration(days: 30));
        }

        final newLoan = Loan(
          loanId: '',
          partyId: '',
          type: rawType,
          principal: amount,
          remainingPrincipal: amount,
          interestRate: rate,
          interestType: interestType,
          startDate: txDate,
          dueDate: dueDate,
          status: 'active',
          notes: tx['notes']?.toString() ?? 'Recorded via AI chat',
          createdAt: now,
        );

        finalTxId = await firestoreService.addLoan(userId, newLoan, name);
      } else {
        // C. Unsupported draft type
        throw UnsupportedError("Unsupported transaction type '$rawType'. Supported types are 'lent', 'borrowed', or 'repayment'.");
      }
    }
    
    // Update state to set status as accepted and associate the doc ID
    state = state.copyWith(
      messages: state.messages.map((m) {
        if (m.id == messageId && m.transactionData != null) {
          final updatedData = Map<String, dynamic>.from(m.transactionData!);
          updatedData['status'] = 'accepted';
          if (finalTxId != null) {
            updatedData['id'] = finalTxId;
            updatedData['transaction_id'] = finalTxId;
          }
          return ChatMessage(
            id: m.id,
            sender: m.sender,
            message: m.message,
            timestamp: m.timestamp,
            transactionData: updatedData,
          );
        }
        return m;
      }).toList(),
    );
    
    // Invalidate streams to refresh UI immediately
    _ref.invalidate(loansStreamProvider);
    _ref.invalidate(allPaymentsStreamProvider);
    _ref.invalidate(ledgerEntriesStreamProvider);
    _ref.invalidate(partiesStreamProvider);
  }

  /// Rejects a pending transaction. If the transaction was never persisted (standard draft), no DB delete is needed.
  Future<void> rejectTransaction(String userId, String messageId) async {
    final messageIdx = state.messages.indexWhere((m) => m.id == messageId);
    if (messageIdx == -1 || state.messages[messageIdx].transactionData == null) return;
    
    final msg = state.messages[messageIdx];
    final tx = msg.transactionData!;
    final txId = tx['id'] ?? tx['transaction_id'];
    final type = tx['type'] ?? tx['transaction_type'] ?? 'lent';

    if (txId != null) {
      try {
        await _ref.read(firestoreServiceProvider).revertTransaction(userId, txId, type);
      } catch (e) {
        // Log reversal failure
      }
    }
    
    // Update state to set status as rejected
    state = state.copyWith(
      messages: state.messages.map((m) {
        if (m.id == messageId && m.transactionData != null) {
          final updatedData = Map<String, dynamic>.from(m.transactionData!);
          updatedData['status'] = 'rejected';
          return ChatMessage(
            id: m.id,
            sender: m.sender,
            message: m.message,
            timestamp: m.timestamp,
            transactionData: updatedData,
          );
        }
        return m;
      }).toList(),
    );

    // Invalidate streams to refresh UI immediately
    _ref.invalidate(loansStreamProvider);
    _ref.invalidate(allPaymentsStreamProvider);
    _ref.invalidate(ledgerEntriesStreamProvider);
    _ref.invalidate(partiesStreamProvider);
  }
}

final chatNotifierProvider = StateNotifierProvider<ChatNotifier, ChatState>((ref) {
  final client = ref.watch(apiClientProvider);
  return ChatNotifier(client, ref);
});
