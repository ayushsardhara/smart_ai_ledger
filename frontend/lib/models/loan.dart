import 'package:cloud_firestore/cloud_firestore.dart';

class Loan {
  final String loanId;
  final String partyId;
  final String type; // "lent" | "borrowed"
  final double principal;
  final double remainingPrincipal;
  final double interestRate;
  final String interestType; // "monthly_simple" | "annual_simple" | "flat"
  final DateTime startDate;
  final DateTime? dueDate;
  final String status; // "active" | "closed"
  final String notes;
  final DateTime createdAt;

  Loan({
    required this.loanId,
    required this.partyId,
    required this.type,
    required this.principal,
    required this.remainingPrincipal,
    required this.interestRate,
    required this.interestType,
    required this.startDate,
    this.dueDate,
    required this.status,
    required this.notes,
    required this.createdAt,
  });

  bool get isActive => status == "active";
  bool get isLent => type == "lent";

  factory Loan.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return Loan(
      loanId: doc.id,
      partyId: data['party_id'] ?? '',
      type: data['type'] ?? 'lent',
      principal: (data['principal'] ?? 0.0).toDouble(),
      remainingPrincipal: (data['remaining_principal'] ?? (data['principal'] ?? 0.0)).toDouble(),
      interestRate: (data['interest_rate'] ?? 0.0).toDouble(),
      interestType: data['interest_type'] ?? 'monthly_simple',
      startDate: data['start_date'] != null
          ? (data['start_date'] as Timestamp).toDate()
          : DateTime.now(),
      dueDate: data['due_date'] != null
          ? (data['due_date'] as Timestamp).toDate()
          : null,
      status: data['status'] ?? 'active',
      notes: data['notes'] ?? '',
      createdAt: data['created_at'] != null
          ? (data['created_at'] as Timestamp).toDate()
          : DateTime.now(),
    );
  }

  factory Loan.fromJson(Map<String, dynamic> json, String fallbackId) {
    return Loan(
      loanId: json['loan_id'] ?? json['id'] ?? fallbackId,
      partyId: json['party_id'] ?? '',
      type: json['type'] ?? json['transaction_type'] ?? 'lent',
      principal: (json['principal'] ?? (json['amount'] ?? 0.0)).toDouble(),
      remainingPrincipal: (json['remaining_principal'] ?? (json['remaining_amount'] ?? (json['principal'] ?? (json['amount'] ?? 0.0)))).toDouble(),
      interestRate: (json['interest_rate'] ?? 0.0).toDouble(),
      interestType: json['interest_type'] ?? 'monthly_simple',
      startDate: json['start_date'] != null 
          ? DateTime.parse(json['start_date']) 
          : (json['date'] != null ? DateTime.parse(json['date']) : DateTime.now()),
      dueDate: json['due_date'] != null ? DateTime.parse(json['due_date']) : null,
      status: json['status'] ?? 'active',
      notes: json['notes'] ?? '',
      createdAt: json['created_at'] != null ? DateTime.parse(json['created_at']) : DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'party_id': partyId,
      'type': type,
      'principal': principal,
      'remaining_principal': remainingPrincipal,
      'interest_rate': interestRate,
      'interest_type': interestType,
      'start_date': Timestamp.fromDate(startDate),
      'due_date': dueDate != null ? Timestamp.fromDate(dueDate!) : null,
      'status': status,
      'notes': notes,
      'created_at': Timestamp.fromDate(createdAt),
    };
  }


  Loan copyWith({
    String? loanId,
    String? partyId,
    String? type,
    double? principal,
    double? remainingPrincipal,
    double? interestRate,
    String? interestType,
    DateTime? startDate,
    DateTime? dueDate,
    String? status,
    String? notes,
    DateTime? createdAt,
  }) {
    return Loan(
      loanId: loanId ?? this.loanId,
      partyId: partyId ?? this.partyId,
      type: type ?? this.type,
      principal: principal ?? this.principal,
      remainingPrincipal: remainingPrincipal ?? this.remainingPrincipal,
      interestRate: interestRate ?? this.interestRate,
      interestType: interestType ?? this.interestType,
      startDate: startDate ?? this.startDate,
      dueDate: dueDate ?? this.dueDate,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
