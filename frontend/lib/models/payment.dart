import 'package:cloud_firestore/cloud_firestore.dart';

class Payment {
  final String paymentId;
  final String loanId;
  final String partyId;
  final double amount;
  final DateTime paymentDate;
  final String paymentType; // e.g. "repayment"
  final String notes;
  final DateTime createdAt;

  Payment({
    required this.paymentId,
    required this.loanId,
    required this.partyId,
    required this.amount,
    required this.paymentDate,
    required this.paymentType,
    required this.notes,
    required this.createdAt,
  });

  factory Payment.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return Payment(
      paymentId: doc.id,
      loanId: data['loan_id'] ?? '',
      partyId: data['party_id'] ?? '',
      amount: (data['amount'] ?? 0.0).toDouble(),
      paymentDate: data['payment_date'] != null
          ? (data['payment_date'] as Timestamp).toDate()
          : DateTime.now(),
      paymentType: data['payment_type'] ?? 'repayment',
      notes: data['notes'] ?? '',
      createdAt: data['created_at'] != null
          ? (data['created_at'] as Timestamp).toDate()
          : DateTime.now(),
    );
  }

  factory Payment.fromJson(Map<String, dynamic> json, String fallbackId) {
    return Payment(
      paymentId: json['payment_id'] ?? json['id'] ?? fallbackId,
      loanId: json['loan_id'] ?? '',
      partyId: json['party_id'] ?? '',
      amount: (json['amount'] ?? 0.0).toDouble(),
      paymentDate: json['payment_date'] != null
          ? DateTime.parse(json['payment_date'])
          : DateTime.now(),
      paymentType: json['payment_type'] ?? 'repayment',
      notes: json['notes'] ?? '',
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at']) : DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'loan_id': loanId,
      'party_id': partyId,
      'amount': amount,
      'payment_date': Timestamp.fromDate(paymentDate),
      'payment_type': paymentType,
      'notes': notes,
      'created_at': Timestamp.fromDate(createdAt),
    };
  }
}
