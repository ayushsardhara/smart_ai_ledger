import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class FirebaseAuthService {
  final FirebaseAuth _auth;
  bool _useMockMode = false;
  
  // Local Mock Auth state
  final StreamController<MockUser?> _mockController = StreamController<MockUser?>.broadcast();
  MockUser? _currentMockUser;

  FirebaseAuthService({FirebaseAuth? auth}) : _auth = auth ?? FirebaseAuth.instance {
    // Disable Mock Mode to connect to real Firebase
    _useMockMode = false;
    _currentMockUser = null;
    _mockController.add(_currentMockUser);
    debugPrint("Connecting to real Firebase Authentication.");
  }

  bool get isMockMode => _useMockMode;

  /// Stream of Auth State changes
  Stream<dynamic> get authStateChanges {
    if (_useMockMode) {
      return _mockController.stream;
    }
    return _auth.authStateChanges();
  }

  /// Get current User ID
  String? get currentUserId {
    if (_useMockMode) {
      return _currentMockUser?.uid;
    }
    return _auth.currentUser?.uid;
  }

  /// Get current Phone Number
  String? get currentUserPhone {
    if (_useMockMode) {
      return _currentMockUser?.phoneNumber;
    }
    return _auth.currentUser?.phoneNumber;
  }

  /// Phone verification initialization
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    required Function(String verificationId) onCodeSent,
    required Function(String error) onError,
  }) async {
    if (_useMockMode) {
      // Simulate SMS delay
      await Future.delayed(const Duration(milliseconds: 1500));
      onCodeSent("mock_verification_id_12345");
      return;
    }

    try {
      await _auth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        verificationCompleted: (PhoneAuthCredential credential) async {
          await _auth.signInWithCredential(credential);
        },
        verificationFailed: (FirebaseAuthException e) {
          onError(e.message ?? "Phone verification failed");
        },
        codeSent: (String verificationId, int? resendToken) {
          onCodeSent(verificationId);
        },
        codeAutoRetrievalTimeout: (String verificationId) {},
      );
    } catch (e) {
      onError(e.toString());
    }
  }

  /// Complete Sign In with SMS Verification Code
  Future<bool> signInWithSmsCode({
    required String verificationId,
    required String smsCode,
  }) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(seconds: 1));
      if (smsCode == "123456" || smsCode.length == 6) {
        _currentMockUser = MockUser(
          uid: "mock_merchant_user_99",
          phoneNumber: "+919876543210",
        );
        _mockController.add(_currentMockUser);
        return true;
      }
      throw Exception("Invalid OTP. Try 123456.");
    }

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      );
      final result = await _auth.signInWithCredential(credential);
      return result.user != null;
    } catch (e) {
      debugPrint("Firebase Auth Sign-in failed: $e");
      rethrow;
    }
  }

  /// Sign Up with Email and Password
  Future<bool> signUpWithEmail({
    required String email,
    required String password,
  }) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(seconds: 1));
      _currentMockUser = MockUser(
        uid: "mock_merchant_user_99",
        phoneNumber: "",
        email: email,
      );
      _mockController.add(_currentMockUser);
      return true;
    }

    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      return credential.user != null;
    } catch (e) {
      debugPrint("Firebase Auth Sign-up failed: $e");
      rethrow;
    }
  }

  /// Sign In with Email and Password
  Future<bool> signInWithEmail({
    required String email,
    required String password,
  }) async {
    if (_useMockMode) {
      await Future.delayed(const Duration(seconds: 1));
      _currentMockUser = MockUser(
        uid: "mock_merchant_user_99",
        phoneNumber: "",
        email: email,
      );
      _mockController.add(_currentMockUser);
      return true;
    }

    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return credential.user != null;
    } catch (e) {
      debugPrint("Firebase Auth Sign-in failed: $e");
      rethrow;
    }
  }

  /// Sign Out
  Future<void> signOut() async {
    if (_useMockMode) {
      _currentMockUser = null;
      _mockController.add(null);
      return;
    }
    await _auth.signOut();
  }
}

// Simple helper class to mock a User object when Firebase is unavailable
class MockUser {
  final String uid;
  final String phoneNumber;
  final String? email;
  MockUser({required this.uid, required this.phoneNumber, this.email});
}
