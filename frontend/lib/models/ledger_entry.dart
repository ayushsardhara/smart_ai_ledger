import 'package:cloud_firestore/cloud_firestore.dart';

class LedgerEntry {
  final String entryId;
  final String partyId;
  final String? loanId;
  final String type; // "loan_created" | "repayment" | "interest_collected" | "loan_closed" | "adjustment"
  final double amount;
  final String description;
  final DateTime createdAt;

  LedgerEntry({
    required this.entryId,
    required this.partyId,
    this.loanId,
    required this.type,
    required this.amount,
    required this.description,
    required this.createdAt,
  });

  factory LedgerEntry.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return LedgerEntry(
      entryId: doc.id,
      partyId: data['party_id'] ?? '',
      loanId: data['loan_id'],
      type: data['type'] ?? 'adjustment',
      amount: (data['amount'] ?? 0.0).toDouble(),
      description: data['description'] ?? '',
      createdAt: data['created_at'] != null
          ? (data['created_at'] as Timestamp).toDate()
          : DateTime.now(),
    );
  }

  factory LedgerEntry.fromJson(Map<String, dynamic> json, String fallbackId) {
    return LedgerEntry(
      entryId: json['entry_id'] ?? json['id'] ?? fallbackId,
      partyId: json['party_id'] ?? '',
      loanId: json['loan_id'],
      type: json['type'] ?? 'adjustment',
      amount: (json['amount'] ?? 0.0).toDouble(),
      description: json['description'] ?? '',
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at']) : DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'party_id': partyId,
      'loan_id': loanId,
      'type': type,
      'amount': amount,
      'description': description,
      'created_at': Timestamp.fromDate(createdAt),
    };
  }
}
