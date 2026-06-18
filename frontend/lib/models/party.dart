import 'package:cloud_firestore/cloud_firestore.dart';

class Party {
  final String id;
  final String name;
  final String phone;
  final String address;
  final String notes;
  final double currentBalance; // Positive = they owe us, Negative = we owe them
  final double totalInterestEarned;
  final DateTime lastTransactionAt;
  final DateTime createdAt;

  Party({
    required this.id,
    required this.name,
    required this.phone,
    this.address = '',
    this.notes = '',
    required this.currentBalance,
    required this.totalInterestEarned,
    required this.lastTransactionAt,
    required this.createdAt,
  });

  factory Party.fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return Party(
      id: doc.id,
      name: data['name'] ?? '',
      phone: data['phone'] ?? '',
      address: data['address'] ?? '',
      notes: data['notes'] ?? '',
      currentBalance: (data['current_net_balance'] ?? data['current_balance'] ?? 0.0).toDouble(),
      totalInterestEarned: (data['total_interest_earned'] ?? 0.0).toDouble(),
      lastTransactionAt: data['last_transaction_at'] != null
          ? (data['last_transaction_at'] as Timestamp).toDate()
          : DateTime.now(),
      createdAt: data['created_at'] != null
          ? (data['created_at'] as Timestamp).toDate()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'name': name,
      'phone': phone,
      'address': address,
      'notes': notes,
      'current_net_balance': currentBalance,
      'current_balance': currentBalance,
      'total_interest_earned': totalInterestEarned,
      'last_transaction_at': Timestamp.fromDate(lastTransactionAt),
      'created_at': Timestamp.fromDate(createdAt),
    };
  }

  Party copyWith({
    String? id,
    String? name,
    String? phone,
    String? address,
    String? notes,
    double? currentBalance,
    double? totalInterestEarned,
    DateTime? lastTransactionAt,
    DateTime? createdAt,
  }) {
    return Party(
      id: id ?? this.id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      notes: notes ?? this.notes,
      currentBalance: currentBalance ?? this.currentBalance,
      totalInterestEarned: totalInterestEarned ?? this.totalInterestEarned,
      lastTransactionAt: lastTransactionAt ?? this.lastTransactionAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

