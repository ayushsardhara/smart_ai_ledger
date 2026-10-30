import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_ledger/main.dart';
import 'package:smart_ledger/features/auth/auth_provider.dart';
import 'package:smart_ledger/features/auth/login_screen.dart';
import 'package:smart_ledger/core/services/firebase_auth_service.dart';
import 'package:smart_ledger/core/utils/interest_calculator.dart';
import 'package:smart_ledger/models/loan.dart';

void main() {
  group('Smart Ledger Financial Unit Tests', () {
    test('InterestCalculator computes flat interest accurately', () {
      final loan = Loan(
        loanId: 'test_l1',
        partyId: 'test_p1',
        type: 'lent',
        principal: 50000.0,
        remainingPrincipal: 50000.0,
        interestRate: 5.0,
        interestType: 'flat',
        startDate: DateTime(2026, 1, 1),
        status: 'active',
        notes: '',
        createdAt: DateTime(2026, 1, 1),
      );
      final interest = InterestCalculator.calculateInterest(loan, []);
      expect(interest, 2500.0);
    });

    test('InterestCalculator computes monthly simple interest for 30-day interval', () {
      final startDate = DateTime(2026, 1, 1);
      final calcDate = DateTime(2026, 1, 31);
      final loan = Loan(
        loanId: 'test_l2',
        partyId: 'test_p1',
        type: 'lent',
        principal: 100000.0,
        remainingPrincipal: 100000.0,
        interestRate: 2.0,
        interestType: 'monthly_simple',
        startDate: startDate,
        status: 'active',
        notes: '',
        createdAt: startDate,
      );
      final interest = InterestCalculator.calculateInterest(loan, [], calculationDate: calcDate);
      expect(interest, 2000.0);
    });
  });

  group('Smart Ledger Application Root Smoke Test', () {
    testWidgets('App root renders LoginScreen inside ProviderScope when unauthenticated', (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authServiceProvider.overrideWithValue(MockFirebaseAuthService()),
            authNotifierProvider.overrideWith((ref) => AuthNotifierMock()),
          ],
          child: const MyApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify the application root mounts and renders correctly
      expect(find.byType(MaterialApp), findsOneWidget);
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });
}

class MockFirebaseAuthService implements FirebaseAuthService {
  @override
  bool get isMockMode => true;

  @override
  Stream<dynamic> get authStateChanges => const Stream.empty();

  @override
  String? get currentUserId => null;

  @override
  String? get currentUserPhone => null;

  @override
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    required Function(String verificationId) onCodeSent,
    required Function(String error) onError,
  }) async {}

  @override
  Future<bool> signInWithSmsCode({
    required String verificationId,
    required String smsCode,
  }) async => true;

  @override
  Future<bool> signUpWithEmail({
    required String email,
    required String password,
  }) async => true;

  @override
  Future<bool> signInWithEmail({
    required String email,
    required String password,
  }) async => true;

  @override
  Future<void> signOut() async {}
}

class AuthNotifierMock extends StateNotifier<AuthState> implements AuthNotifier {
  AuthNotifierMock()
      : super(AuthState(isInitializing: false, isAuthenticated: false));

  @override
  void clearError() {}

  @override
  Future<void> logout() async {}

  @override
  Future<bool> loginWithEmail(String email, String password) async => true;

  @override
  Future<void> sendOtp(String phone) async {}

  @override
  Future<bool> signUpWithEmail(String email, String password) async => true;

  @override
  Future<bool> verifyOtp(String code) async => true;
}
