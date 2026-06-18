import 'package:cloud_firestore/cloud_firestore.dart';

class TransactionModel {
  final String id;
  final String partyId;
  final String partyName;
  final double amount;
  final double remainingAmount;
  final String type; // "lent" | "borrowed"
  final double interestRate;
  final String interestType; // "monthly_simple" | "annual_simple" | "flat"
  final DateTime date; // Custom/backdated transaction date
  final DateTime? dueDate;
  final String notes;
  final String status; // "active" | "paid" | "partially_paid"
  final DateTime createdAt;

  TransactionModel({
    required this.id,
    required this.partyId,
    required this.partyName,
    required this.amount,
    required this.remainingAmount,
    required this.type,
    required this.interestRate,
    required this.interestType,
    required this.date,
    this.dueDate,
    required this.notes,
    required this.status,
    required this.createdAt,
  });

  bool get isLent => type == "lent";
  bool get isActive => status == "active";

  factory TransactionModel.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return TransactionModel(
      id: doc.id,
      partyId: data['party_id'] ?? '',
      partyName: data['party_name'] ?? '',
      amount: (data['amount'] ?? 0.0).toDouble(),
      remainingAmount: (data['remaining_amount'] ?? (data['amount'] ?? 0.0)).toDouble(),
      type: data['type'] ?? 'lent',
      interestRate: (data['interest_rate'] ?? 0.0).toDouble(),
      interestType: data['interest_type'] ?? 'monthly_simple',
      date: data['date'] != null
          ? (data['date'] as Timestamp).toDate()
          : DateTime.now(),
      dueDate: data['due_date'] != null
          ? (data['due_date'] as Timestamp).toDate()
          : null,
      notes: data['notes'] ?? '',
      status: data['status'] ?? 'active',
      createdAt: data['created_at'] != null
          ? (data['created_at'] as Timestamp).toDate()
          : DateTime.now(),
    );
  }

  factory TransactionModel.fromJson(Map<String, dynamic> json, String fallbackId) {
    return TransactionModel(
      id: json['id'] ?? fallbackId,
      partyId: json['party_id'] ?? '',
      partyName: json['party_name'] ?? json['person'] ?? '',
      amount: (json['amount'] ?? 0.0).toDouble(),
      remainingAmount: (json['remaining_amount'] ?? (json['amount'] ?? 0.0)).toDouble(),
      type: json['type'] ?? json['transaction_type'] ?? 'lent',
      interestRate: (json['interest_rate'] ?? 0.0).toDouble(),
      interestType: json['interest_type'] ?? 'monthly_simple',
      date: json['date'] != null ? DateTime.parse(json['date']) : DateTime.now(),
      dueDate: json['due_date'] != null ? DateTime.parse(json['due_date']) : null,
      notes: json['notes'] ?? '',
      status: json['status'] ?? 'active',
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at']) : DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'party_id': partyId,
      'party_name': partyName,
      'amount': amount,
      'remaining_amount': remainingAmount,
      'type': type,
      'interest_rate': interestRate,
      'interest_type': interestType,
      'date': Timestamp.fromDate(date),
      'due_date': dueDate != null ? Timestamp.fromDate(dueDate!) : null,
      'notes': notes,
      'status': status,
      'created_at': Timestamp.fromDate(createdAt),
    };
  }
}
