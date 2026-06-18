import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/services/firebase_auth_service.dart';

// Service provider
final authServiceProvider = Provider<FirebaseAuthService>((ref) {
  return FirebaseAuthService();
});

// Stream of auth state
final authStateStreamProvider = StreamProvider<dynamic>((ref) {
  final authService = ref.watch(authServiceProvider);
  return authService.authStateChanges;
});

// Main Auth state holder
class AuthState {
  final String? verificationId;
  final bool isLoading;
  final String? error;
  final bool isAuthenticated;
  final bool isInitializing;

  AuthState({
    this.verificationId,
    this.isLoading = false,
    this.error,
    this.isAuthenticated = false,
    this.isInitializing = true,
  });

  AuthState copyWith({
    String? verificationId,
    bool? isLoading,
    String? error,
    bool? isAuthenticated,
    bool? isInitializing,
  }) {
    return AuthState(
      verificationId: verificationId ?? this.verificationId,
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isInitializing: isInitializing ?? this.isInitializing,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final FirebaseAuthService _authService;

  AuthNotifier(this._authService) : super(AuthState(isInitializing: true)) {
    // Listen to auth state changes to keep the user logged in across app restarts
    _authService.authStateChanges.listen((user) {
      state = state.copyWith(
        isAuthenticated: user != null,
        isInitializing: false,
      );
    });
  }

  /// Start phone verification and request OTP
  Future<void> sendOtp(String phone) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      await _authService.verifyPhoneNumber(
        phoneNumber: phone,
        onCodeSent: (verId) {
          state = state.copyWith(verificationId: verId, isLoading: false);
        },
        onError: (err) {
          state = state.copyWith(error: err, isLoading: false);
        },
      );
    } catch (e) {
      state = state.copyWith(error: e.toString(), isLoading: false);
    }
  }

  /// Verify OTP code
  Future<bool> verifyOtp(String code) async {
    if (state.verificationId == null) {
      state = state.copyWith(error: "No verification ID found. Resend OTP.");
      return false;
    }

    state = state.copyWith(isLoading: true, error: null);
    try {
      final success = await _authService.signInWithSmsCode(
        verificationId: state.verificationId!,
        smsCode: code,
      );
      if (success) {
        state = state.copyWith(isLoading: false, isAuthenticated: true);
        return true;
      } else {
        state = state.copyWith(isLoading: false, error: "OTP Verification failed");
        return false;
      }
    } catch (e) {
      state = state.copyWith(error: e.toString(), isLoading: false);
      return false;
    }
  }

  /// Sign in using Email and Password
  Future<bool> loginWithEmail(String email, String password) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final success = await _authService.signInWithEmail(
        email: email,
        password: password,
      );
      if (success) {
        state = state.copyWith(isLoading: false, isAuthenticated: true);
        return true;
      } else {
        state = state.copyWith(isLoading: false, error: "Sign in failed");
        return false;
      }
    } catch (e) {
      String errorMessage = e.toString();
      if (errorMessage.contains("]")) {
        errorMessage = errorMessage.substring(errorMessage.indexOf("]") + 1).trim();
      }
      state = state.copyWith(error: errorMessage, isLoading: false);
      return false;
    }
  }

  /// Sign up using Email and Password
  Future<bool> signUpWithEmail(String email, String password) async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final success = await _authService.signUpWithEmail(
        email: email,
        password: password,
      );
      if (success) {
        state = state.copyWith(isLoading: false, isAuthenticated: true);
        return true;
      } else {
        state = state.copyWith(isLoading: false, error: "Registration failed");
        return false;
      }
    } catch (e) {
      String errorMessage = e.toString();
      if (errorMessage.contains("]")) {
        errorMessage = errorMessage.substring(errorMessage.indexOf("]") + 1).trim();
      }
      state = state.copyWith(error: errorMessage, isLoading: false);
      return false;
    }
  }

  /// Clear Errors
  void clearError() {
    state = state.copyWith(error: null);
  }

  /// Sign out
  Future<void> logout() async {
    state = state.copyWith(isLoading: true);
    await _authService.signOut();
    state = AuthState(isAuthenticated: false);
  }
}

final authNotifierProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final service = ref.watch(authServiceProvider);
  return AuthNotifier(service);
});
