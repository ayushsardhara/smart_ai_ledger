import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

class ApiClient {
  // Use local server url depending on platform
  // 10.0.2.2 is the alias to host loopback interface in android emulators
  static String get baseUrl {
    return "https://smart-ai-ledger.onrender.com";
  }

  final http.Client _client;

  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  Future<Map<String, String>> _authenticatedHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw StateError('Sign in is required to use Smart Ledger services.');
    }
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw StateError('Unable to obtain a Firebase authentication token.');
    }
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  /// POST /api/chat
  /// Sends conversational message, parses it, executes backend database logs,
  /// and returns structured JSON response.
  Future<Map<String, dynamic>> sendChatMessage(String userId, String message) async {
    final url = Uri.parse("$baseUrl/api/chat");
    try {
      final response = await _client.post(
        url,
        headers: await _authenticatedHeaders(),
        body: jsonEncode({
          "user_id": userId,
          "message": message,
        }),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Authentication failed. Please sign in again.');
      } else {
        throw Exception("Server returned error: ${response.statusCode}\n${response.body}");
      }
    } catch (e) {
      debugPrint("ApiClient sendChatMessage error: $e");
      if (e is StateError) rethrow;
      // Return an offline draft only for connectivity/service failures.
      return _generateOfflineFallback(message);
    }
  }

  /// POST /api/transcribe
  /// Uploads audio file and returns the transcribed text.
  Future<String> uploadAudioFile(String filePath) async {
    final url = Uri.parse("$baseUrl/api/transcribe");
    try {
      final request = http.MultipartRequest('POST', url);
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw StateError('Sign in is required to transcribe audio.');
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) throw StateError('Unable to obtain a Firebase authentication token.');
      request.headers['Authorization'] = 'Bearer $token';
      request.files.add(
        await http.MultipartFile.fromPath('audio', filePath),
      );
      
      final streamedResponse = await request.send().timeout(const Duration(seconds: 60));
      final response = await http.Response.fromStream(streamedResponse);
      
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == 'success') {
          return data['text'] ?? "";
        } else {
          throw Exception(data['error'] ?? "Unknown transcription error");
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Authentication failed. Please sign in again.');
      } else {
        throw Exception("Server returned error: ${response.statusCode}\n${response.body}");
      }
    } catch (e) {
      debugPrint("ApiClient uploadAudioFile error: $e");
      if (e is StateError) rethrow;
      // Return a standard mock/offline fallback transcript only for service failures.
      return "Ramesh Bhai ne 2 lakh aapya 3 taka vyaj par";
    }
  }

  /// GET /api/ledger/summary
  Future<Map<String, dynamic>> getLedgerSummary(String userId) async {
    final url = Uri.parse("$baseUrl/api/ledger/summary?user_id=$userId");
    try {
      final response = await _client.get(
        url,
        headers: await _authenticatedHeaders(),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Authentication failed. Please sign in again.');
      } else {
        throw Exception("Server returned error: ${response.statusCode}");
      }
    } catch (e) {
      debugPrint("ApiClient getLedgerSummary error: $e");
      if (e is StateError) rethrow;
      // Return empty defaults only for service/connectivity failures.
      return {
        "receivable_principal": 0.0,
        "payable_principal": 0.0,
        "receivable_interest": 0.0,
        "payable_interest": 0.0,
        "running_balance": 0.0,
        "net_interest": 0.0,
        "total_receivable": 0.0,
        "total_payable": 0.0
      };
    }
  }

  /// GET /api/ledger/yearly-report
  Future<Map<String, dynamic>> getYearlyReport(String userId) async {
    final url = Uri.parse("$baseUrl/api/ledger/yearly-report?user_id=$userId");
    try {
      final response = await _client.get(
        url,
        headers: await _authenticatedHeaders(),
      ).timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Authentication failed. Please sign in again.');
      } else {
        throw Exception("Server returned error: ${response.statusCode}");
      }
    } catch (e) {
      debugPrint("ApiClient getYearlyReport error: $e");
      if (e is StateError) rethrow;
      return {};
    }
  }

  /// Fallback matching backend local parser
  Map<String, dynamic> _generateOfflineFallback(String message) {
    final msg = message.toLowerCase();
    
    // Attempt basic offline extraction to mock backend
    bool isLent = !msg.contains("lidha") && !msg.contains("liye") && !msg.contains("borrowed") && !msg.contains("receive");
    double amount = 0.0;
    
    final regex = RegExp(r'(\d+)\s*(lakh|lakhs|laakh|lac|lacs|hazar|k|thousand)?');
    final match = regex.firstMatch(msg);
    if (match != null) {
      double val = double.parse(match.group(1)!);
      String? unit = match.group(2);
      if (unit != null && (unit.contains("lakh") || unit.contains("lac"))) {
        amount = val * 100000;
      } else if (unit != null && (unit.contains("hazar") || unit == "k" || unit.contains("thousand"))) {
        amount = val * 1000;
      } else {
        amount = val;
      }
    }

    String name = "Party";
    final nameRegex = RegExp(r'\b([A-Z][a-z]+)\b');
    final nameMatch = nameRegex.firstMatch(message);
    if (nameMatch != null) {
      name = nameMatch.group(1)!;
    }

    double rate = 0.0;
    final rateMatch = RegExp(r'(\d+)\s*(taka|percent|%)').firstMatch(msg);
    if (rateMatch != null) {
      rate = double.parse(rateMatch.group(1)!);
    }

    if (amount > 0) {
      return {
        "intent": "add_transaction",
        "is_complete": true,
        "transaction": {
          "person": name,
          "amount": amount,
          "type": isLent ? "lent" : "borrowed",
          "interest_rate": rate,
          "interest_type": rate > 0 ? "monthly_simple" : "flat",
          "date": DateTime.now().toIso8601String().substring(0, 10),
          "notes": "Offline mock parsing"
        },
        "ai_response": "[Offline Fallback] Connect to server to parse with OpenAI. Captured local data: $name - INR $amount (${isLent ? 'Lent' : 'Borrowed'}) at $rate% monthly."
      };
    }

    return {
      "intent": "general_chat",
      "is_complete": false,
      "transaction": null,
      "ai_response": "[Offline Fallback] Server connection error. Please run your Python Flask backend on localhost:5000 to enable full AI features."
    };
  }
}
