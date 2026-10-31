import logging
from datetime import datetime
from flask import Blueprint, request, jsonify, g
from auth import require_firebase_auth
from config import db
from services.interest_service import calculate_party_summary, generate_yearly_ledger_report
from services.transaction_service import (
    create_loan_transaction,
    create_repayment_transaction,
    create_reversal_transaction,
    archive_party_transaction,
    restore_party_transaction,
    FinancialValidationError,
    OverpaymentError,
    ResourceNotFoundError,
)
from services.idempotency_service import (
    IdempotencyConflictError,
    IdempotencyPendingError,
)

logger = logging.getLogger(__name__)
ledger_bp = Blueprint('ledger', __name__)


def fetch_all_user_reversals(user_id):
    """Fetches all reversal records for a user from Firestore."""
    if db is None:
        return []
    try:
        revs_ref = db.collection('users').document(user_id).collection('reversals')
        reversals = []
        for doc in revs_ref.stream():
            data = doc.to_dict()
            data['id'] = doc.id
            reversals.append(data)
        return reversals
    except Exception as e:
        logger.error(f"Error fetching user reversals from Firestore: {e}")
        return []


def fetch_all_user_loans(user_id, include_reversed=False):
    """Utility to query all active/historical loans for a user from Firestore."""
    if db is None:
        return []
    try:
        loans_ref = db.collection('users').document(user_id).collection('loans').order_by('start_date')
        loans = []
        for doc in loans_ref.stream():
            data = doc.to_dict()
            data['id'] = doc.id
            if not include_reversed and (data.get('status') == 'reversed' or data.get('is_reversed') is True):
                continue
            loans.append(data)
        return loans
    except Exception as e:
        logger.error(f"Error fetching user loans from Firestore: {e}")
        return []


def fetch_all_user_payments(user_id):
    """
    Utility to query all payments for a user from Firestore.
    Payments and compensating reversals are processed chronologically by the interest engine.
    """
    if db is None:
        return []
    try:
        payments_ref = db.collection('users').document(user_id).collection('payments')
        payments = []
        for doc in payments_ref.stream():
            data = doc.to_dict()
            data['id'] = doc.id
            payments.append(data)
        return payments
    except Exception as e:
        logger.error(f"Error fetching user payments from Firestore: {e}")
        return []


def _extract_idempotency_key(req, data):
    """Extracts idempotency key from HTTP header or request body."""
    key = req.headers.get('X-Idempotency-Key')
    if not key and isinstance(data, dict):
        key = data.get('idempotency_key')
    return key


@ledger_bp.route('/api/ledger/summary', methods=['GET'])
@require_firebase_auth
def get_ledger_summary():
    """
    Exposes global financial aggregates (receivable, payable, monthly interest, net balance).
    Accounts for repayments and reversals chronologically.
    """
    user_id = g.user_id
        
    try:
        loans = fetch_all_user_loans(user_id)
        payments = fetch_all_user_payments(user_id)
        reversals = fetch_all_user_reversals(user_id)
        
        # Group payments by loan_id
        payments_by_loan = {}
        for pm in payments:
            l_id = pm.get('loan_id')
            if l_id:
                payments_by_loan.setdefault(l_id, []).append(pm)

        # Group reversals by loan_id
        reversals_by_loan = {}
        for rev in reversals:
            l_id = rev.get('loan_id')
            if l_id:
                reversals_by_loan.setdefault(l_id, []).append(rev)
            
        summary = calculate_party_summary(loans, payments_by_loan, reversals_by_loan=reversals_by_loan)
        return jsonify(summary), 200
    except Exception as e:
        logger.error(f"Error serving ledger summary: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500


@ledger_bp.route('/api/ledger/yearly-report', methods=['GET'])
@require_firebase_auth
def get_yearly_report():
    """
    Exposes ledger data organized chronologically by calendar year,
    detailing lent/borrowed principals and interest earnings per year.
    """
    user_id = g.user_id
        
    try:
        loans = fetch_all_user_loans(user_id)
        payments = fetch_all_user_payments(user_id)
        reversals = fetch_all_user_reversals(user_id)
        
        payments_by_loan = {}
        for pm in payments:
            l_id = pm.get('loan_id')
            if l_id:
                payments_by_loan.setdefault(l_id, []).append(pm)

        reversals_by_loan = {}
        for rev in reversals:
            l_id = rev.get('loan_id')
            if l_id:
                reversals_by_loan.setdefault(l_id, []).append(rev)

        report = generate_yearly_ledger_report(loans, payments_by_loan, reversals_by_loan=reversals_by_loan)
        
        # Serialize report for JSON output compatibility
        serialized_report = {}
        for year, data in report.items():
            serialized_report[str(year)] = {
                "year": data['year'],
                "lent_principal": data['lent_principal'],
                "borrowed_principal": data['borrowed_principal'],
                "interest_accrued_lent": data['interest_accrued_lent'],
                "interest_accrued_borrowed": data['interest_accrued_borrowed'],
                "loans_count": data['loans_count'],
                "loans": data['loans']
            }
            
        return jsonify(serialized_report), 200
    except Exception as e:
        logger.error(f"Error serving yearly ledger report: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500


@ledger_bp.route('/api/ledger/loan', methods=['POST'])
@require_firebase_auth
def post_loan():
    """
    Authoritative endpoint for creating a new loan transaction.
    Atomic, idempotent, with integer paise precision and audit chain serialization.
    """
    data = request.get_json() or {}
    user_id = g.user_id
    idempotency_key = _extract_idempotency_key(request, data)

    if not idempotency_key:
        return jsonify({
            "error": "Missing required idempotency key: pass via X-Idempotency-Key header or idempotency_key parameter."
        }), 400

    if db is None:
        return jsonify({"error": "Database service unavailable."}), 503

    try:
        response_data, is_cache_hit = create_loan_transaction(db, user_id, data, idempotency_key)
        resp = jsonify(response_data)
        if is_cache_hit:
            resp.headers['X-Cache-Lookup'] = 'HIT'
        return resp, 201 if not is_cache_hit else 200
    except IdempotencyConflictError as e:
        logger.warning(f"Idempotency conflict for user {user_id}: {e}")
        return jsonify({"error": "IDEMPOTENCY_CONFLICT", "message": str(e)}), 409
    except IdempotencyPendingError as e:
        logger.warning(f"Idempotency pending for user {user_id}: {e}")
        return jsonify({"error": "OPERATION_IN_PROGRESS", "message": str(e)}), 409
    except OverpaymentError as e:
        return jsonify({
            "error": "OVERPAYMENT_REJECTED",
            "message": str(e),
            "remaining_principal": e.remaining_principal,
            "remaining_principal_paise": e.remaining_principal_paise
        }), 422
    except ResourceNotFoundError as e:
        return jsonify({"error": "NOT_FOUND", "message": str(e)}), 404
    except FinancialValidationError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), e.status_code
    except ValueError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), 400
    except Exception as e:
        logger.error(f"Error creating loan: {e}", exc_info=True)
        return jsonify({"error": "INTERNAL_SERVER_ERROR", "message": str(e)}), 500


@ledger_bp.route('/api/ledger/repayment', methods=['POST'])
@require_firebase_auth
def post_repayment():
    """
    Authoritative endpoint for allocating a cash repayment against a loan (Policy B1).
    100% of repayment reduces principal; overpayments strictly rejected (HTTP 422).
    """
    data = request.get_json() or {}
    user_id = g.user_id
    idempotency_key = _extract_idempotency_key(request, data)

    if not idempotency_key:
        return jsonify({
            "error": "Missing required idempotency key: pass via X-Idempotency-Key header or idempotency_key parameter."
        }), 400

    if db is None:
        return jsonify({"error": "Database service unavailable."}), 503

    try:
        response_data, is_cache_hit = create_repayment_transaction(db, user_id, data, idempotency_key)
        resp = jsonify(response_data)
        if is_cache_hit:
            resp.headers['X-Cache-Lookup'] = 'HIT'
        return resp, 200
    except IdempotencyConflictError as e:
        logger.warning(f"Idempotency conflict for user {user_id}: {e}")
        return jsonify({"error": "IDEMPOTENCY_CONFLICT", "message": str(e)}), 409
    except IdempotencyPendingError as e:
        logger.warning(f"Idempotency pending for user {user_id}: {e}")
        return jsonify({"error": "OPERATION_IN_PROGRESS", "message": str(e)}), 409
    except OverpaymentError as e:
        return jsonify({
            "error": "OVERPAYMENT_REJECTED",
            "message": str(e),
            "remaining_principal": e.remaining_principal,
            "remaining_principal_paise": e.remaining_principal_paise
        }), 422
    except ResourceNotFoundError as e:
        return jsonify({"error": "NOT_FOUND", "message": str(e)}), 404
    except FinancialValidationError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), e.status_code
    except ValueError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), 400
    except Exception as e:
        logger.error(f"Error posting repayment: {e}", exc_info=True)
        return jsonify({"error": "INTERNAL_SERVER_ERROR", "message": str(e)}), 500


@ledger_bp.route('/api/ledger/reversal', methods=['POST'])
@require_firebase_auth
def post_reversal():
    """
    Authoritative endpoint for reversing a loan or repayment without physical deletion.
    Emits compensating ledger entry and updates balance projections.
    """
    data = request.get_json() or {}
    user_id = g.user_id
    idempotency_key = _extract_idempotency_key(request, data)

    if not idempotency_key:
        return jsonify({
            "error": "Missing required idempotency key: pass via X-Idempotency-Key header or idempotency_key parameter."
        }), 400

    if db is None:
        return jsonify({"error": "Database service unavailable."}), 503

    try:
        response_data, is_cache_hit = create_reversal_transaction(db, user_id, data, idempotency_key)
        resp = jsonify(response_data)
        if is_cache_hit:
            resp.headers['X-Cache-Lookup'] = 'HIT'
        return resp, 200
    except IdempotencyConflictError as e:
        return jsonify({"error": "IDEMPOTENCY_CONFLICT", "message": str(e)}), 409
    except IdempotencyPendingError as e:
        return jsonify({"error": "OPERATION_IN_PROGRESS", "message": str(e)}), 409
    except ResourceNotFoundError as e:
        return jsonify({"error": "NOT_FOUND", "message": str(e)}), 404
    except FinancialValidationError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), e.status_code
    except ValueError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), 400
    except Exception as e:
        logger.error(f"Error posting reversal: {e}", exc_info=True)
        return jsonify({"error": "INTERNAL_SERVER_ERROR", "message": str(e)}), 500


@ledger_bp.route('/api/ledger/party/archive', methods=['POST'])
@require_firebase_auth
def post_archive_party():
    """
    Authoritative endpoint for archiving a customer account.
    Requires balance to be exactly 0.00 and zero active loans.
    """
    data = request.get_json() or {}
    user_id = g.user_id
    party_id = data.get('party_id')
    reason = data.get('reason', 'Customer archived')
    idempotency_key = _extract_idempotency_key(request, data)

    if not idempotency_key:
        return jsonify({
            "error": "Missing required idempotency key: pass via X-Idempotency-Key header or idempotency_key parameter."
        }), 400

    if not party_id:
        return jsonify({"error": "Missing required party_id parameter."}), 400

    if db is None:
        return jsonify({"error": "Database service unavailable."}), 503

    try:
        response_data, is_cache_hit = archive_party_transaction(db, user_id, party_id, reason, idempotency_key)
        resp = jsonify(response_data)
        if is_cache_hit:
            resp.headers['X-Cache-Lookup'] = 'HIT'
        return resp, 200
    except IdempotencyConflictError as e:
        return jsonify({"error": "IDEMPOTENCY_CONFLICT", "message": str(e)}), 409
    except IdempotencyPendingError as e:
        return jsonify({"error": "OPERATION_IN_PROGRESS", "message": str(e)}), 409
    except ResourceNotFoundError as e:
        return jsonify({"error": "NOT_FOUND", "message": str(e)}), 404
    except FinancialValidationError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), e.status_code
    except ValueError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), 400
    except Exception as e:
        logger.error(f"Error archiving party: {e}", exc_info=True)
        return jsonify({"error": "INTERNAL_SERVER_ERROR", "message": str(e)}), 500


@ledger_bp.route('/api/ledger/party/restore', methods=['POST'])
@require_firebase_auth
def post_restore_party():
    """
    Authoritative endpoint for restoring an archived customer account.
    """
    data = request.get_json() or {}
    user_id = g.user_id
    party_id = data.get('party_id')
    idempotency_key = _extract_idempotency_key(request, data)

    if not idempotency_key:
        return jsonify({
            "error": "Missing required idempotency key: pass via X-Idempotency-Key header or idempotency_key parameter."
        }), 400

    if not party_id:
        return jsonify({"error": "Missing required party_id parameter."}), 400

    if db is None:
        return jsonify({"error": "Database service unavailable."}), 503

    try:
        response_data, is_cache_hit = restore_party_transaction(db, user_id, party_id, idempotency_key)
        resp = jsonify(response_data)
        if is_cache_hit:
            resp.headers['X-Cache-Lookup'] = 'HIT'
        return resp, 200
    except IdempotencyConflictError as e:
        return jsonify({"error": "IDEMPOTENCY_CONFLICT", "message": str(e)}), 409
    except IdempotencyPendingError as e:
        return jsonify({"error": "OPERATION_IN_PROGRESS", "message": str(e)}), 409
    except ResourceNotFoundError as e:
        return jsonify({"error": "NOT_FOUND", "message": str(e)}), 404
    except FinancialValidationError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), e.status_code
    except ValueError as e:
        return jsonify({"error": "VALIDATION_ERROR", "message": str(e)}), 400
    except Exception as e:
        logger.error(f"Error restoring party: {e}", exc_info=True)
        return jsonify({"error": "INTERNAL_SERVER_ERROR", "message": str(e)}), 500
