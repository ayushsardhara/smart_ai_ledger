class ChatMessage {
  final String id;
  final String sender; // "user" | "ai"
  final String message;
  final DateTime timestamp;
  final Map<String, dynamic>? transactionData; // Holds inline transaction preview if extracted

  ChatMessage({
    required this.id,
    required this.sender,
    required this.message,
    required this.timestamp,
    this.transactionData,
  });

  bool get isUser => sender == "user";

  factory ChatMessage.fromJson(Map<String, dynamic> json, String defaultId) {
    return ChatMessage(
      id: json['id'] ?? defaultId,
      sender: json['sender'] ?? 'user',
      message: json['message'] ?? '',
      timestamp: json['timestamp'] != null 
          ? DateTime.parse(json['timestamp']) 
          : DateTime.now(),
      transactionData: json['transaction_data'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'sender': sender,
      'message': message,
      'timestamp': timestamp.toIso8601String(),
      'transaction_data': transactionData,
    };
  }
}
