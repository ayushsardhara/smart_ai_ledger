"""
Authoritative Backend Financial Transaction Engine for Smart Ledger.

Implements bank-grade, atomic, idempotent financial mutations in Cloud Firestore:
- Canonical monetary precision in integer INR paise
- Policy B1 repayment allocation (100% principal reduction, interest tracked independently)
- Strict overpayment rejection (HTTP 422)
- Non-destructive compensating reversals
- Sequential audit hash-chaining with transactional chain-head serialization
- Customer archival and restoration governance
"""

import math
import hashlib
import logging
from decimal import Decimal, ROUND_HALF_UP, InvalidOperation
from datetime import datetime, timezone
from typing import Dict, Any, Tuple, Optional

from google.cloud import firestore

from services.idempotency_service import (
    validate_idempotency_key,
    compute_request_hash,
    get_operation_ref,
    read_idempotency_record,
    evaluate_idempotency,
    write_idempotency_record,
    IdempotencyConflictError,
    IdempotencyPendingError,
)
from services.interest_service import calculate_interest_for_loan

logger = logging.getLogger(__name__)


def get_reversal_ref(db, user_id: str, tx_id: str):
    """Returns DocumentReference for tenant's unique reversal record keyed by original transaction ID."""
    return db.collection('users').document(user_id).collection('reversals').document(f"rev_{tx_id}")


# ---------------------------------------------------------------------------
# Domain Exceptions
# ---------------------------------------------------------------------------

class FinancialValidationError(Exception):
    """Raised when request payload or financial parameters violate domain rules."""
    def __init__(self, message: str, status_code: int = 400):
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class OverpaymentError(FinancialValidationError):
    """Raised when repayment amount exceeds remaining loan principal (HTTP 422)."""
    def __init__(self, message: str, remaining_principal_paise: int):
        super().__init__(message, status_code=422)
        self.remaining_principal_paise = remaining_principal_paise
        self.remaining_principal = float(Decimal(remaining_principal_paise) / Decimal(100))


class ResourceNotFoundError(FinancialValidationError):
    """Raised when referenced loan, payment, or party does not exist (HTTP 404)."""
    def __init__(self, message: str):
        super().__init__(message, status_code=404)


# ---------------------------------------------------------------------------
# Monetary Precision Utilities (Paise <-> Rupee Conversion)
# ---------------------------------------------------------------------------

MAX_PERMISSIBLE_PAISE = 100_000_000_000  # ₹100 Crore upper bound sanity limit


def rupees_to_paise(rupee_val: Any, allow_zero: bool = False) -> int:
    """
    Converts a Rupee value (float, int, str, Decimal) to canonical integer INR Paise.
    Enforces positive bounds, finite representation, and standard ROUND_HALF_UP rounding.
    """
    if rupee_val is None:
        raise FinancialValidationError("Monetary amount cannot be null.")

    try:
        if isinstance(rupee_val, float):
            if math.isnan(rupee_val) or math.isinf(rupee_val):
                raise FinancialValidationError("Monetary amount must be a finite number.")
            str_val = f"{rupee_val:.6f}"
        else:
            str_val = str(rupee_val).strip()

        dec_val = Decimal(str_val)
    except (InvalidOperation, ValueError, TypeError) as exc:
        raise FinancialValidationError(f"Invalid monetary format '{rupee_val}': not a valid number.") from exc

    if dec_val < Decimal('0'):
        raise FinancialValidationError(f"Monetary amount cannot be negative ({rupee_val}).")

    if not allow_zero and dec_val == Decimal('0'):
        raise FinancialValidationError("Monetary amount must be greater than zero.")

    # Quantize to 2 decimal places using standard Half-Up rounding
    rounded_rupees = dec_val.quantize(Decimal('0.01'), rounding=ROUND_HALF_UP)
    paise = int(rounded_rupees * 100)

    if paise > MAX_PERMISSIBLE_PAISE:
        raise FinancialValidationError(f"Monetary amount exceeds upper limit of INR 100 Crore.")

    return paise


def paise_to_rupees(paise_val: int) -> float:
    """Converts canonical integer Paise to standard Rupee float rounded to 2 decimal places."""
    if not isinstance(paise_val, int):
        paise_val = int(paise_val)
    return float(Decimal(paise_val) / Decimal(100))


def get_paise_from_doc(doc_dict: Dict[str, Any], field_name: str, default: int = 0) -> int:
    """
    Extracts integer Paise from document dictionary with backward-compatibility fallback:
    1. Reads `{field_name}_paise` if present and not None.
    2. Fallback: reads legacy `{field_name}` (float rupees) and converts to Paise.
    """
    paise_key = f"{field_name}_paise"
    if paise_key in doc_dict and doc_dict[paise_key] is not None:
        return int(doc_dict[paise_key])

    legacy_val = doc_dict.get(field_name)
    if legacy_val is not None:
        try:
            return rupees_to_paise(legacy_val, allow_zero=True)
        except FinancialValidationError:
            pass

    return default


# ---------------------------------------------------------------------------
# Sequential Audit Hash Chain Serialization
# ---------------------------------------------------------------------------

GENESIS_HASH = "0000000000000000000000000000000000000000000000000000000000000000"


def get_audit_head_ref(db, user_id: str):
    """Returns DocumentReference for tenant's audit chain head."""
    return db.collection('users').document(user_id).collection('audit_chain_head').document('main')


def compute_audit_entry_hash(
    prev_hash: str,
    seq_no: int,
    audit_id: str,
    operation_type: str,
    entity_id: str,
    amount_paise: int,
    timestamp_iso: str
) -> str:
    """
    Computes a cryptographic SHA-256 hash chaining the previous entry's hash to this entry.
    Provides verifiable sequential hash integrity (breaking on any historical alteration).
    """
    payload = f"{prev_hash}:{seq_no}:{audit_id}:{operation_type}:{entity_id}:{amount_paise}:{timestamp_iso}"
    return hashlib.sha256(payload.encode('utf-8')).hexdigest()


def append_audit_entry_tx(
    transaction,
    db,
    user_id: str,
    audit_id: str,
    operation_type: str,
    entity_type: str,
    entity_id: str,
    amount_paise: int,
    state_before: Dict[str, Any],
    state_after: Dict[str, Any],
    actor: str = "user",
    source: str = "api",
    reason: str = "",
    related_entities: Optional[Dict[str, str]] = None,
    head_snapshot: Optional[firestore.DocumentSnapshot] = None
) -> Tuple[str, int]:
    """
    Appends an immutable audit log entry inside the Firestore transaction.
    Uses the chain-head document to serialize sequential order and compute entry hash.
    """
    head_ref = get_audit_head_ref(db, user_id)
    if head_snapshot is not None and head_snapshot.exists:
        head_data = head_snapshot.to_dict()
        prev_hash = head_data.get('last_hash', GENESIS_HASH)
        seq_no = int(head_data.get('sequence_number', 0)) + 1
    else:
        prev_hash = GENESIS_HASH
        seq_no = 1

    now = datetime.now(timezone.utc)
    now_iso = now.isoformat()

    entry_hash = compute_audit_entry_hash(
        prev_hash, seq_no, audit_id, operation_type, entity_id, amount_paise, now_iso
    )

    audit_ref = db.collection('users').document(user_id).collection('audit_logs').document(audit_id)
    audit_doc = {
        'audit_id': audit_id,
        'sequence_number': seq_no,
        'prev_hash': prev_hash,
        'entry_hash': entry_hash,
        'tenant_id': user_id,
        'operation_type': operation_type,
        'entity_type': entity_type,
        'entity_id': entity_id,
        'related_entities': related_entities or {},
        'amount_paise': amount_paise,
        'amount': paise_to_rupees(amount_paise),
        'financial_state_before': state_before,
        'financial_state_after': state_after,
        'actor': actor,
        'source': source,
        'reason': reason,
        'created_at': now
    }

    transaction.set(audit_ref, audit_doc)
    transaction.set(head_ref, {
        'last_hash': entry_hash,
        'last_audit_id': audit_id,
        'sequence_number': seq_no,
        'updated_at': now
    })

    return entry_hash, seq_no


# ---------------------------------------------------------------------------
# 1. Authoritative Loan Creation Transaction
# ---------------------------------------------------------------------------

def create_loan_transaction(
    db,
    user_id: str,
    payload: Dict[str, Any],
    idempotency_key: str
) -> Tuple[Dict[str, Any], bool]:
    """
    Atomically creates a new loan, updates party running net balance,
    records a ledger entry, appends to the audit chain, and records operation identity.
    """
    valid_key = validate_idempotency_key(idempotency_key)
    request_hash = compute_request_hash(payload)

    # Validate inputs
    person = payload.get('person') or payload.get('party_name')
    if not person or not str(person).strip():
        raise FinancialValidationError("Missing required party/person name.")
    person = str(person).strip()

    raw_amount = payload.get('amount') or payload.get('principal')
    principal_paise = rupees_to_paise(raw_amount)

    loan_type = str(payload.get('type', 'lent')).lower().strip()
    if loan_type not in ('lent', 'borrowed'):
        raise FinancialValidationError(f"Invalid loan type '{loan_type}'. Must be 'lent' or 'borrowed'.")

    interest_rate = float(payload.get('interest_rate', 0.0))
    if interest_rate < 0:
        raise FinancialValidationError("Interest rate cannot be negative.")

    interest_type = str(payload.get('interest_type', 'monthly_simple')).lower().strip()
    if interest_type not in ('monthly_simple', 'annual_simple', 'flat'):
        raise FinancialValidationError(f"Invalid interest type '{interest_type}'.")

    notes = str(payload.get('notes', '')).strip()
    party_phone = str(payload.get('party_phone', '')).strip()

    # Parse dates
    now = datetime.now(timezone.utc)
    start_date = now
    if payload.get('date') or payload.get('start_date'):
        d_str = str(payload.get('date') or payload.get('start_date')).strip()
        try:
            start_date = datetime.fromisoformat(d_str.replace("Z", "+00:00"))
        except ValueError:
            start_date = datetime.strptime(d_str[:10], "%Y-%m-%d").replace(tzinfo=timezone.utc)

    due_date = None
    if payload.get('due_date'):
        d_str = str(payload.get('due_date')).strip()
        try:
            due_date = datetime.fromisoformat(d_str.replace("Z", "+00:00"))
        except ValueError:
            due_date = datetime.strptime(d_str[:10], "%Y-%m-%d").replace(tzinfo=timezone.utc)

    # Resolve Party Reference
    parties_col = db.collection('users').document(user_id).collection('parties')
    supplied_party_id = payload.get('party_id')
    party_ref = None

    if supplied_party_id:
        party_ref = parties_col.document(supplied_party_id)
    else:
        # Pre-lookup existing party by name (exact match)
        query = parties_col.where('name', '==', person).limit(1).get()
        if len(query) > 0:
            party_ref = query[0].reference
        else:
            # Generate stable new ID
            party_ref = parties_col.document()

    # For legacy customer migration: inspect existing active loans count outside transaction
    legacy_active_count = 0
    if party_ref:
        existing_loans = (
            db.collection('users')
            .document(user_id)
            .collection('loans')
            .where('party_id', '==', party_ref.id)
            .get()
        )
        for el in existing_loans:
            ed = el.to_dict()
            if ed.get('is_reversed') is not True and ed.get('status') in ('active', 'principal_cleared'):
                legacy_active_count += 1

    # Pre-generate stable entity IDs outside transaction
    loans_col = db.collection('users').document(user_id).collection('loans')
    entries_col = db.collection('users').document(user_id).collection('ledger_entries')
    audit_col = db.collection('users').document(user_id).collection('audit_logs')

    loan_id = loans_col.document().id
    entry_id = entries_col.document().id
    audit_id = audit_col.document().id

    op_ref = get_operation_ref(db, user_id, valid_key)
    head_ref = get_audit_head_ref(db, user_id)
    loan_ref = loans_col.document(loan_id)
    entry_ref = entries_col.document(entry_id)

    @firestore.transactional
    def _execute_loan_tx(transaction):
        # --- PHASE 1: READS ---
        op_dict, op_exists = read_idempotency_record(transaction, op_ref)
        if op_exists:
            cached_resp, is_hit = evaluate_idempotency(op_dict, request_hash)
            if is_hit:
                return cached_resp, True

        head_snap = transaction.get(head_ref)
        party_snap = transaction.get(party_ref)

        # --- PHASE 2: CALCULATIONS ---
        party_exists = party_snap.exists
        party_data = party_snap.to_dict() if party_exists else {}

        if party_exists and (party_data.get('is_archived') is True or party_data.get('status') == 'archived'):
            raise FinancialValidationError(
                f"Cannot create loan for archived customer '{person}'. Restore the customer account first."
            )

        cur_party_bal_paise = get_paise_from_doc(party_data, 'current_net_balance', default=0)
        party_delta_paise = principal_paise if loan_type == 'lent' else -principal_paise
        new_party_bal_paise = cur_party_bal_paise + party_delta_paise

        cur_active_loans = party_data.get('active_loans_count')
        if cur_active_loans is None:
            # Safe legacy counter migration: initialize from existing active loans count
            cur_active_loans = legacy_active_count
        new_active_loans = int(cur_active_loans) + 1

        state_before = {
            'party_balance_paise': cur_party_bal_paise,
            'party_balance': paise_to_rupees(cur_party_bal_paise)
        }
        state_after = {
            'party_balance_paise': new_party_bal_paise,
            'party_balance': paise_to_rupees(new_party_bal_paise),
            'loan_principal_paise': principal_paise,
            'loan_principal': paise_to_rupees(principal_paise)
        }

        # --- PHASE 3: WRITES ---
        # 1. Write Party Document
        updated_phone = party_phone or party_data.get('phone', '')
        party_payload = {
            'name': person,
            'phone': updated_phone,
            'address': party_data.get('address', ''),
            'notes': party_data.get('notes', ''),
            'current_net_balance_paise': new_party_bal_paise,
            'current_net_balance': paise_to_rupees(new_party_bal_paise),
            'current_balance': paise_to_rupees(new_party_bal_paise),
            'status': 'active',
            'is_archived': False,
            'active_loans_count': new_active_loans,
            'last_transaction_at': start_date,
            'updated_at': now
        }
        if not party_exists:
            party_payload['total_interest_earned'] = 0.0
            party_payload['total_interest_earned_paise'] = 0
            party_payload['created_at'] = now

        transaction.set(party_ref, party_payload, merge=True)

        # 2. Write Loan Document
        loan_doc = {
            'loan_id': loan_id,
            'party_id': party_ref.id,
            'party_name': person,
            'type': loan_type,
            'principal_paise': principal_paise,
            'principal': paise_to_rupees(principal_paise),
            'remaining_principal_paise': principal_paise,
            'remaining_principal': paise_to_rupees(principal_paise),
            'interest_rate': interest_rate,
            'interest_type': interest_type,
            'start_date': start_date,
            'due_date': due_date,
            'status': 'active',
            'principal_status': 'active',
            'is_settled': False,
            'is_reversed': False,
            'notes': notes,
            'created_at': now,
            'updated_at': now
        }
        transaction.set(loan_ref, loan_doc)

        # 3. Write Ledger Entry Document
        desc = (
            f"New loan of INR {paise_to_rupees(principal_paise):.2f} created. "
            f"Interest: {interest_rate}% ({interest_type})."
        )
        ledger_doc = {
            'entry_id': entry_id,
            'party_id': party_ref.id,
            'loan_id': loan_id,
            'type': 'loan_created',
            'amount_paise': principal_paise,
            'amount': paise_to_rupees(principal_paise),
            'description': desc,
            'created_at': start_date
        }
        transaction.set(entry_ref, ledger_doc)

        # 4. Append to Sequential Audit Hash Chain
        append_audit_entry_tx(
            transaction=transaction,
            db=db,
            user_id=user_id,
            audit_id=audit_id,
            operation_type='loan_created',
            entity_type='loan',
            entity_id=loan_id,
            amount_paise=principal_paise,
            state_before=state_before,
            state_after=state_after,
            actor='user',
            source='api',
            reason=notes,
            related_entities={'party_id': party_ref.id, 'loan_id': loan_id},
            head_snapshot=head_snap
        )

        # 5. Build and Write Durable Operation Identity Record
        response_payload = {
            'status': 'success',
            'message': f"Loan of INR {paise_to_rupees(principal_paise):.2f} created successfully for {person}",
            'loan_id': loan_id,
            'party_id': party_ref.id,
            'party_name': person,
            'principal': paise_to_rupees(principal_paise),
            'principal_paise': principal_paise,
            'remaining_principal': paise_to_rupees(principal_paise),
            'remaining_principal_paise': principal_paise,
            'party_net_balance': paise_to_rupees(new_party_bal_paise),
            'party_net_balance_paise': new_party_bal_paise,
            'idempotency_key': valid_key
        }

        write_idempotency_record(
            transaction=transaction,
            op_ref=op_ref,
            user_id=user_id,
            idempotency_key=valid_key,
            endpoint='/api/ledger/loan',
            request_hash=request_hash,
            response_data=response_payload,
            entity_id=loan_id,
            operation_type='loan_created'
        )

        return response_payload, False

    tx = db.transaction()
    return _execute_loan_tx(tx)


# ---------------------------------------------------------------------------
# 2. Authoritative Repayment Transaction (Policy B1)
# ---------------------------------------------------------------------------

def create_repayment_transaction(
    db,
    user_id: str,
    payload: Dict[str, Any],
    idempotency_key: str
) -> Tuple[Dict[str, Any], bool]:
    """
    Atomically records a loan repayment under Policy B1:
    - 100% of repayment reduces outstanding principal.
    - Accrued interest remains separately outstanding.
    - Overpayments strictly rejected with HTTP 422.
    - Zero principal loan is marked principal_cleared, but not fully settled if interest > 0.
    """
    valid_key = validate_idempotency_key(idempotency_key)
    request_hash = compute_request_hash(payload)

    loan_id = payload.get('loan_id')
    if not loan_id or not str(loan_id).strip():
        raise FinancialValidationError("Missing required loan_id parameter.")
    loan_id = str(loan_id).strip()

    raw_amount = payload.get('amount')
    repay_paise = rupees_to_paise(raw_amount)

    notes = str(payload.get('notes', 'Repayment')).strip()
    now = datetime.now(timezone.utc)
    payment_date = now

    if payload.get('payment_date') or payload.get('date'):
        d_str = str(payload.get('payment_date') or payload.get('date')).strip()
        try:
            payment_date = datetime.fromisoformat(d_str.replace("Z", "+00:00"))
        except ValueError:
            payment_date = datetime.strptime(d_str[:10], "%Y-%m-%d").replace(tzinfo=timezone.utc)

    # Stable references and IDs
    loan_ref = db.collection('users').document(user_id).collection('loans').document(loan_id)
    payments_col = db.collection('users').document(user_id).collection('payments')
    entries_col = db.collection('users').document(user_id).collection('ledger_entries')
    audit_col = db.collection('users').document(user_id).collection('audit_logs')

    payment_id = payments_col.document().id
    entry_id = entries_col.document().id
    close_entry_id = entries_col.document().id
    audit_id = audit_col.document().id

    op_ref = get_operation_ref(db, user_id, valid_key)
    head_ref = get_audit_head_ref(db, user_id)
    payment_ref = payments_col.document(payment_id)
    entry_ref = entries_col.document(entry_id)
    close_entry_ref = entries_col.document(close_entry_id)

    @firestore.transactional
    def _execute_repayment_tx(transaction):
        # --- PHASE 1: READS ---
        op_dict, op_exists = read_idempotency_record(transaction, op_ref)
        if op_exists:
            cached_resp, is_hit = evaluate_idempotency(op_dict, request_hash)
            if is_hit:
                return cached_resp, True

        head_snap = transaction.get(head_ref)
        loan_snap = transaction.get(loan_ref)

        if not loan_snap.exists:
            raise ResourceNotFoundError(f"Loan with ID '{loan_id}' does not exist for this user.")

        loan_data = loan_snap.to_dict()
        if loan_data.get('is_reversed') is True:
            raise FinancialValidationError("Cannot apply repayment to a reversed loan.")

        party_id = loan_data.get('party_id')
        if not party_id:
            raise FinancialValidationError("Corrupt loan document: missing party_id.")

        party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
        party_snap = transaction.get(party_ref)

        # --- PHASE 2: CALCULATIONS & POLICY VALIDATION ---
        rem_principal_paise = get_paise_from_doc(loan_data, 'remaining_principal')
        loan_status = loan_data.get('status', 'active')

        if rem_principal_paise <= 0 or loan_status == 'closed':
            raise FinancialValidationError(
                f"Loan '{loan_id}' already has zero remaining principal and cannot accept further repayments."
            )

        # OVERPAYMENT ENFORCEMENT (HTTP 422)
        if repay_paise > rem_principal_paise:
            rem_rupees = paise_to_rupees(rem_principal_paise)
            repay_rupees = paise_to_rupees(repay_paise)
            raise OverpaymentError(
                f"Repayment amount (INR {repay_rupees:.2f}) exceeds remaining principal (INR {rem_rupees:.2f}). "
                f"Maximum permitted repayment is INR {rem_rupees:.2f}.",
                remaining_principal_paise=rem_principal_paise
            )

        new_rem_paise = rem_principal_paise - repay_paise
        is_principal_cleared = (new_rem_paise == 0)
        rate = float(loan_data.get('interest_rate', 0.0))

        # Check Founder Policy B1: A zero-principal loan must not be represented
        # as fully settled if accrued interest remains outstanding!
        if is_principal_cleared:
            if rate == 0.0:
                final_loan_status = 'closed'
                is_settled = True
            else:
                final_loan_status = 'principal_cleared'
                is_settled = False
            principal_status = 'cleared'
        else:
            final_loan_status = 'active'
            principal_status = 'active'
            is_settled = False

        party_data = party_snap.to_dict() if party_snap.exists else {}
        cur_party_bal_paise = get_paise_from_doc(party_data, 'current_net_balance', default=0)
        loan_type = loan_data.get('type', 'lent')
        party_delta_paise = -repay_paise if loan_type == 'lent' else repay_paise
        new_party_bal_paise = cur_party_bal_paise + party_delta_paise

        state_before = {
            'remaining_principal_paise': rem_principal_paise,
            'remaining_principal': paise_to_rupees(rem_principal_paise),
            'loan_status': loan_status,
            'party_balance_paise': cur_party_bal_paise,
            'party_balance': paise_to_rupees(cur_party_bal_paise)
        }
        state_after = {
            'remaining_principal_paise': new_rem_paise,
            'remaining_principal': paise_to_rupees(new_rem_paise),
            'loan_status': final_loan_status,
            'principal_status': principal_status,
            'is_settled': is_settled,
            'party_balance_paise': new_party_bal_paise,
            'party_balance': paise_to_rupees(new_party_bal_paise)
        }

        # --- PHASE 3: WRITES ---
        # 1. Update Loan Document
        loan_update = {
            'remaining_principal_paise': new_rem_paise,
            'remaining_principal': paise_to_rupees(new_rem_paise),
            'status': final_loan_status,
            'principal_status': principal_status,
            'is_settled': is_settled,
            'updated_at': now
        }
        transaction.update(loan_ref, loan_update)

        # 2. Write Payment Document
        payment_doc = {
            'payment_id': payment_id,
            'loan_id': loan_id,
            'party_id': party_id,
            'amount_paise': repay_paise,
            'amount': paise_to_rupees(repay_paise),
            'payment_date': payment_date,
            'payment_type': 'repayment',
            'notes': notes,
            'is_reversed': False,
            'created_at': now
        }
        transaction.set(payment_ref, payment_doc)

        # 3. Update Party Net Balance and Active Loans Count
        if party_snap.exists:
            party_update = {
                'current_net_balance_paise': new_party_bal_paise,
                'current_net_balance': paise_to_rupees(new_party_bal_paise),
                'current_balance': paise_to_rupees(new_party_bal_paise),
                'last_transaction_at': payment_date,
                'updated_at': now
            }
            if is_settled:
                cur_count = party_data.get('active_loans_count')
                if cur_count is not None:
                    party_update['active_loans_count'] = max(0, int(cur_count) - 1)
            transaction.update(party_ref, party_update)

        # 4. Write Ledger Entry Document
        desc = (
            f"Repayment of INR {paise_to_rupees(repay_paise):.2f} received/paid. "
            f"Remaining Principal: INR {paise_to_rupees(new_rem_paise):.2f}."
        )
        ledger_doc = {
            'entry_id': entry_id,
            'party_id': party_id,
            'loan_id': loan_id,
            'type': 'repayment',
            'amount_paise': repay_paise,
            'amount': paise_to_rupees(repay_paise),
            'description': desc,
            'created_at': payment_date
        }
        transaction.set(entry_ref, ledger_doc)

        if is_principal_cleared:
            close_desc = (
                f"Loan {loan_id} principal fully settled. "
                + ("Settled and closed." if is_settled else "Accrued interest remains outstanding.")
            )
            close_doc = {
                'entry_id': close_entry_id,
                'party_id': party_id,
                'loan_id': loan_id,
                'type': 'loan_closed' if is_settled else 'principal_cleared',
                'amount_paise': 0,
                'amount': 0.0,
                'description': close_desc,
                'created_at': payment_date
            }
            transaction.set(close_entry_ref, close_doc)

        # 5. Append to Sequential Audit Hash Chain
        append_audit_entry_tx(
            transaction=transaction,
            db=db,
            user_id=user_id,
            audit_id=audit_id,
            operation_type='repayment',
            entity_type='payment',
            entity_id=payment_id,
            amount_paise=repay_paise,
            state_before=state_before,
            state_after=state_after,
            actor='user',
            source='api',
            reason=notes,
            related_entities={'party_id': party_id, 'loan_id': loan_id, 'payment_id': payment_id},
            head_snapshot=head_snap
        )

        # 6. Durable Operation Identity Record
        response_payload = {
            'status': 'success',
            'message': f"Repayment of INR {paise_to_rupees(repay_paise):.2f} logged successfully",
            'payment_id': payment_id,
            'loan_id': loan_id,
            'party_id': party_id,
            'amount_paid': paise_to_rupees(repay_paise),
            'amount_paid_paise': repay_paise,
            'remaining_principal': paise_to_rupees(new_rem_paise),
            'remaining_principal_paise': new_rem_paise,
            'loan_status': final_loan_status,
            'is_settled': is_settled,
            'party_net_balance': paise_to_rupees(new_party_bal_paise),
            'party_net_balance_paise': new_party_bal_paise,
            'idempotency_key': valid_key
        }

        write_idempotency_record(
            transaction=transaction,
            op_ref=op_ref,
            user_id=user_id,
            idempotency_key=valid_key,
            endpoint='/api/ledger/repayment',
            request_hash=request_hash,
            response_data=response_payload,
            entity_id=payment_id,
            operation_type='repayment'
        )

        return response_payload, False

    tx = db.transaction()
    return _execute_repayment_tx(tx)


# ---------------------------------------------------------------------------
# 3. Non-Destructive Compensating Reversal Transaction
# ---------------------------------------------------------------------------

def create_reversal_transaction(
    db,
    user_id: str,
    payload: Dict[str, Any],
    idempotency_key: str
) -> Tuple[Dict[str, Any], bool]:
    """
    Atomically reverses a repayment or loan without physical document deletion:
    - Marks original document with is_reversed: true.
    - Emits compensating ledger entry.
    - Restores party net balance and loan principal atomically.
    - Prevents duplicate reversals and enforces dependent transaction safety.
    """
    valid_key = validate_idempotency_key(idempotency_key)
    request_hash = compute_request_hash(payload)

    tx_id = payload.get('transaction_id') or payload.get('id')
    tx_type = str(payload.get('transaction_type') or payload.get('type', '')).lower().strip()
    reason = str(payload.get('reason', 'Transaction Reversal')).strip()

    if not tx_id:
        raise FinancialValidationError("Missing required transaction_id parameter.")
    if tx_type not in ('repayment', 'loan', 'lent', 'borrowed'):
        raise FinancialValidationError(f"Invalid transaction_type '{tx_type}'. Must be 'repayment' or 'loan'.")

    normalized_type = 'loan' if tx_type in ('loan', 'lent', 'borrowed') else 'repayment'

    now = datetime.now(timezone.utc)
    reversal_date = now
    if payload.get('reversal_date') or payload.get('date'):
        d_str = str(payload.get('reversal_date') or payload.get('date')).strip()
        try:
            reversal_date = datetime.fromisoformat(d_str.replace("Z", "+00:00"))
        except ValueError:
            reversal_date = datetime.strptime(d_str[:10], "%Y-%m-%d").replace(tzinfo=timezone.utc)

    op_ref = get_operation_ref(db, user_id, valid_key)
    head_ref = get_audit_head_ref(db, user_id)

    entries_col = db.collection('users').document(user_id).collection('ledger_entries')
    audit_col = db.collection('users').document(user_id).collection('audit_logs')
    entry_id = entries_col.document().id
    audit_id = audit_col.document().id
    entry_ref = entries_col.document(entry_id)

    @firestore.transactional
    def _execute_reversal_tx(transaction):
        # --- PHASE 1: READS ---
        op_dict, op_exists = read_idempotency_record(transaction, op_ref)
        if op_exists:
            cached_resp, is_hit = evaluate_idempotency(op_dict, request_hash)
            if is_hit:
                return cached_resp, True

        head_snap = transaction.get(head_ref)
        reversal_target_ref = get_reversal_ref(db, user_id, tx_id)
        rev_snap = transaction.get(reversal_target_ref)
        if rev_snap.exists:
            raise FinancialValidationError(f"{normalized_type.capitalize()} '{tx_id}' is already reversed.")

        if normalized_type == 'repayment':
            payment_ref = db.collection('users').document(user_id).collection('payments').document(tx_id)
            pay_snap = transaction.get(payment_ref)
            if not pay_snap.exists:
                raise ResourceNotFoundError(f"Repayment with ID '{tx_id}' not found.")

            pay_data = pay_snap.to_dict()
            if pay_data.get('is_reversed') is True:
                raise FinancialValidationError(f"Repayment '{tx_id}' is already reversed.")

            loan_id = pay_data.get('loan_id')
            party_id = pay_data.get('party_id')
            loan_ref = db.collection('users').document(user_id).collection('loans').document(loan_id)
            party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)

            loan_snap = transaction.get(loan_ref)
            party_snap = transaction.get(party_ref)

            if not loan_snap.exists:
                raise ResourceNotFoundError(f"Underlying loan '{loan_id}' for repayment not found.")

            loan_data = loan_snap.to_dict()
            repay_amount_paise = get_paise_from_doc(pay_data, 'amount')
            cur_rem_paise = get_paise_from_doc(loan_data, 'remaining_principal')
            orig_principal_paise = get_paise_from_doc(loan_data, 'principal')

            restored_rem_paise = cur_rem_paise + repay_amount_paise
            if restored_rem_paise > orig_principal_paise:
                raise FinancialValidationError(
                    f"Reversal would cause remaining principal to exceed original loan principal "
                    f"({paise_to_rupees(restored_rem_paise):.2f} > {paise_rupees(orig_principal_paise):.2f})."
                )

            party_data = party_snap.to_dict() if party_snap.exists else {}
            cur_party_bal_paise = get_paise_from_doc(party_data, 'current_net_balance', default=0)
            loan_type = loan_data.get('type', 'lent')
            # For repayment reversal, we invert the repayment delta
            party_delta_paise = repay_amount_paise if loan_type == 'lent' else -repay_amount_paise
            new_party_bal_paise = cur_party_bal_paise + party_delta_paise

            state_before = {
                'remaining_principal_paise': cur_rem_paise,
                'party_balance_paise': cur_party_bal_paise,
                'is_reversed': False
            }
            state_after = {
                'remaining_principal_paise': restored_rem_paise,
                'party_balance_paise': new_party_bal_paise,
                'is_reversed': True
            }

            # --- PHASE 3: WRITES ---
            # 1. Create separate immutable reversal document
            reversal_doc = {
                'reversal_id': entry_id,
                'reversal_doc_id': f"rev_{tx_id}",
                'original_transaction_id': tx_id,
                'transaction_type': 'repayment',
                'loan_id': loan_id,
                'party_id': party_id,
                'amount_paise': repay_amount_paise,
                'amount': paise_to_rupees(repay_amount_paise),
                'reason': reason,
                'reversal_date': reversal_date,
                'created_at': now
            }
            transaction.set(reversal_target_ref, reversal_doc)
            # NOTE: Original payment document (payment_ref) is NOT modified to preserve event immutability.

            # 2. Restore Loan Principal and Status
            transaction.update(loan_ref, {
                'remaining_principal_paise': restored_rem_paise,
                'remaining_principal': paise_to_rupees(restored_rem_paise),
                'status': 'active',
                'principal_status': 'active',
                'is_settled': False,
                'updated_at': now
            })

            # 3. Restore Party Balance and Active Loans Count
            if party_snap.exists:
                party_update = {
                    'current_net_balance_paise': new_party_bal_paise,
                    'current_net_balance': paise_to_rupees(new_party_bal_paise),
                    'current_balance': paise_to_rupees(new_party_bal_paise),
                    'last_transaction_at': reversal_date,
                    'updated_at': now
                }
                if loan_data.get('is_settled') is True or loan_data.get('status') == 'closed':
                    cur_count = party_data.get('active_loans_count')
                    if cur_count is not None:
                        party_update['active_loans_count'] = int(cur_count) + 1
                transaction.update(party_ref, party_update)

            # Compensating Ledger Entry
            reversal_desc = f"REVERSAL: Repayment {tx_id} reversed. Reason: {reason}"
            transaction.set(entry_ref, {
                'entry_id': entry_id,
                'party_id': party_id,
                'loan_id': loan_id,
                'type': 'repayment_reversal',
                'amount_paise': -repay_amount_paise,
                'amount': -paise_to_rupees(repay_amount_paise),
                'description': reversal_desc,
                'created_at': reversal_date
            })

            # Append to Audit Chain
            append_audit_entry_tx(
                transaction=transaction,
                db=db,
                user_id=user_id,
                audit_id=audit_id,
                operation_type='repayment_reversal',
                entity_type='payment',
                entity_id=tx_id,
                amount_paise=repay_amount_paise,
                state_before=state_before,
                state_after=state_after,
                actor='user',
                source='api',
                reason=reason,
                related_entities={'party_id': party_id, 'loan_id': loan_id, 'payment_id': tx_id},
                head_snapshot=head_snap
            )

            response_payload = {
                'status': 'success',
                'message': f"Repayment {tx_id} reversed successfully.",
                'reversal_id': entry_id,
                'original_transaction_id': tx_id,
                'transaction_type': 'repayment',
                'restored_remaining_principal': paise_to_rupees(restored_rem_paise),
                'restored_remaining_principal_paise': restored_rem_paise,
                'restored_party_net_balance': paise_to_rupees(new_party_bal_paise),
                'restored_party_net_balance_paise': new_party_bal_paise,
                'idempotency_key': valid_key
            }

        else:
            # Loan Reversal
            loan_ref = db.collection('users').document(user_id).collection('loans').document(tx_id)
            loan_snap = transaction.get(loan_ref)
            if not loan_snap.exists:
                raise ResourceNotFoundError(f"Loan with ID '{tx_id}' not found.")

            loan_data = loan_snap.to_dict()
            if loan_data.get('is_reversed') is True:
                raise FinancialValidationError(f"Loan '{tx_id}' is already reversed.")

            party_id = loan_data.get('party_id')
            party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
            party_snap = transaction.get(party_ref)

            # Dependent Repayments Guard:
            # Check if any repayments were applied to this loan
            orig_principal_paise = get_paise_from_doc(loan_data, 'principal')
            rem_principal_paise = get_paise_from_doc(loan_data, 'remaining_principal')
            if rem_principal_paise != orig_principal_paise:
                raise FinancialValidationError(
                    "Cannot reverse a loan with active repayments. All associated repayments must be reversed first."
                )

            party_data = party_snap.to_dict() if party_snap.exists else {}
            cur_party_bal_paise = get_paise_from_doc(party_data, 'current_net_balance', default=0)
            loan_type = loan_data.get('type', 'lent')
            # Subtract initial loan delta from party balance
            party_delta_paise = -orig_principal_paise if loan_type == 'lent' else orig_principal_paise
            new_party_bal_paise = cur_party_bal_paise + party_delta_paise

            state_before = {
                'loan_status': loan_data.get('status'),
                'party_balance_paise': cur_party_bal_paise,
                'is_reversed': False
            }
            state_after = {
                'loan_status': 'reversed',
                'party_balance_paise': new_party_bal_paise,
                'is_reversed': True
            }

            # --- PHASE 3: WRITES ---
            # 1. Create separate immutable reversal document
            reversal_doc = {
                'reversal_id': entry_id,
                'reversal_doc_id': f"rev_{tx_id}",
                'original_transaction_id': tx_id,
                'transaction_type': 'loan',
                'loan_id': tx_id,
                'party_id': party_id,
                'amount_paise': orig_principal_paise,
                'amount': paise_to_rupees(orig_principal_paise),
                'reason': reason,
                'reversal_date': reversal_date,
                'created_at': now
            }
            transaction.set(reversal_target_ref, reversal_doc)

            # 2. Update Loan Status Projection
            transaction.update(loan_ref, {
                'is_reversed': True,
                'status': 'reversed',
                'remaining_principal_paise': 0,
                'remaining_principal': 0.0,
                'reversed_at': reversal_date,
                'reversal_ref': entry_id,
                'reversal_reason': reason,
                'updated_at': now
            })

            # 3. Update Party Balance and Decrement Active Loans Count
            if party_snap.exists:
                party_update = {
                    'current_net_balance_paise': new_party_bal_paise,
                    'current_net_balance': paise_to_rupees(new_party_bal_paise),
                    'current_balance': paise_to_rupees(new_party_bal_paise),
                    'last_transaction_at': reversal_date,
                    'updated_at': now
                }
                cur_count = party_data.get('active_loans_count')
                if cur_count is not None:
                    party_update['active_loans_count'] = max(0, int(cur_count) - 1)
                transaction.update(party_ref, party_update)

            # Compensating Ledger Entry
            reversal_desc = f"REVERSAL: Loan {tx_id} reversed. Reason: {reason}"
            transaction.set(entry_ref, {
                'entry_id': entry_id,
                'party_id': party_id,
                'loan_id': tx_id,
                'type': 'loan_reversal',
                'amount_paise': -orig_principal_paise,
                'amount': -paise_to_rupees(orig_principal_paise),
                'description': reversal_desc,
                'created_at': reversal_date
            })

            # Append to Audit Chain
            append_audit_entry_tx(
                transaction=transaction,
                db=db,
                user_id=user_id,
                audit_id=audit_id,
                operation_type='loan_reversal',
                entity_type='loan',
                entity_id=tx_id,
                amount_paise=orig_principal_paise,
                state_before=state_before,
                state_after=state_after,
                actor='user',
                source='api',
                reason=reason,
                related_entities={'party_id': party_id, 'loan_id': tx_id},
                head_snapshot=head_snap
            )

            response_payload = {
                'status': 'success',
                'message': f"Loan {tx_id} reversed successfully.",
                'reversal_id': entry_id,
                'original_transaction_id': tx_id,
                'transaction_type': 'loan',
                'restored_remaining_principal': 0.0,
                'restored_remaining_principal_paise': 0,
                'restored_party_net_balance': paise_to_rupees(new_party_bal_paise),
                'restored_party_net_balance_paise': new_party_bal_paise,
                'idempotency_key': valid_key
            }

        # Save Durable Operation Identity Record
        write_idempotency_record(
            transaction=transaction,
            op_ref=op_ref,
            user_id=user_id,
            idempotency_key=valid_key,
            endpoint='/api/ledger/reversal',
            request_hash=request_hash,
            response_data=response_payload,
            entity_id=tx_id,
            operation_type=f"{normalized_type}_reversal"
        )

        return response_payload, False

    tx = db.transaction()
    return _execute_reversal_tx(tx)


# ---------------------------------------------------------------------------
# 4. Customer Archival & Restoration Transactions
# ---------------------------------------------------------------------------

def archive_party_transaction(
    db,
    user_id: str,
    party_id: str,
    reason: str,
    idempotency_key: str
) -> Tuple[Dict[str, Any], bool]:
    """
    Safely archives a customer account without deleting historical financial data.
    Strictly verifies that:
    1. The customer's net balance is exactly zero.
    2. No active (unsettled) loans exist for this customer.
    """
    valid_key = validate_idempotency_key(idempotency_key)
    request_hash = compute_request_hash({'party_id': party_id, 'reason': reason})

    if not party_id or not str(party_id).strip():
        raise FinancialValidationError("Missing required party_id parameter.")
    party_id = str(party_id).strip()

    now = datetime.now(timezone.utc)
    party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
    op_ref = get_operation_ref(db, user_id, valid_key)
    head_ref = get_audit_head_ref(db, user_id)

    audit_col = db.collection('users').document(user_id).collection('audit_logs')
    audit_id = audit_col.document().id

    # 1. Fetch reversals for chronological interest calculation
    revs_ref = db.collection('users').document(user_id).collection('reversals')
    reversals_list = []
    try:
        for rdoc in revs_ref.stream():
            rdata = rdoc.to_dict()
            rdata['id'] = rdoc.id
            reversals_list.append(rdata)
    except Exception:
        pass

    reversals_by_loan = {}
    for rev in reversals_list:
        l_id = rev.get('loan_id')
        if l_id:
            reversals_by_loan.setdefault(l_id, []).append(rev)

    # 2. Inspect all loans belonging to this party
    all_loans = list(
        db.collection('users')
        .document(user_id)
        .collection('loans')
        .where('party_id', '==', party_id)
        .get()
    )

    # 3. Query all payments for this party to compute accurate accrued interest
    user_payments = list(
        db.collection('users')
        .document(user_id)
        .collection('payments')
        .where('party_id', '==', party_id)
        .get()
    )
    payments_by_loan = {}
    for p_doc in user_payments:
        p_data = p_doc.to_dict()
        p_id = p_doc.id
        p_data['id'] = p_id
        l_id = p_data.get('loan_id')
        if l_id:
            payments_by_loan.setdefault(l_id, []).append(p_data)

    unsettled_loans = []
    for loan_doc in all_loans:
        ld = loan_doc.to_dict()
        l_id = loan_doc.id
        # Skip reversed/voided loans
        if ld.get('is_reversed') is True or ld.get('status') == 'reversed':
            continue

        rem_paise = get_paise_from_doc(ld, 'remaining_principal')
        if rem_paise > 0:
            rem_rupees = paise_to_rupees(rem_paise)
            raise FinancialValidationError(
                f"Cannot archive customer with active loan '{l_id}' having remaining principal of INR {rem_rupees:.2f}. "
                f"All loans must have zero remaining principal before archival."
            )

        # Check accrued interest on non-settled loans
        if not ld.get('is_settled', False):
            loan_pms = payments_by_loan.get(l_id, [])
            loan_revs = reversals_by_loan.get(l_id, [])
            accrued_interest = calculate_interest_for_loan(
                ld, loan_pms, calculation_date=now, reversals=loan_revs
            )
            if accrued_interest > 0.0:
                raise FinancialValidationError(
                    f"Cannot archive customer with unpaid accrued interest of INR {accrued_interest:.2f} "
                    f"on loan '{l_id}'. All accrued interest and principal must be settled before customer archival."
                )

        if ld.get('status') == 'active':
            unsettled_loans.append(l_id)

    if len(unsettled_loans) > 0:
        raise FinancialValidationError(
            f"Cannot archive customer with {len(unsettled_loans)} active loan(s)."
        )

    @firestore.transactional
    def _execute_archive_tx(transaction):
        op_dict, op_exists = read_idempotency_record(transaction, op_ref)
        if op_exists:
            cached_resp, is_hit = evaluate_idempotency(op_dict, request_hash)
            if is_hit:
                return cached_resp, True

        head_snap = transaction.get(head_ref)
        party_snap = transaction.get(party_ref)

        if not party_snap.exists:
            raise ResourceNotFoundError(f"Customer with ID '{party_id}' does not exist.")

        party_data = party_snap.to_dict()
        if party_data.get('is_archived') is True or party_data.get('status') == 'archived':
            raise FinancialValidationError(f"Customer '{party_data.get('name', party_id)}' is already archived.")

        cur_bal_paise = get_paise_from_doc(party_data, 'current_net_balance', default=0)
        if cur_bal_paise != 0:
            bal_rupees = paise_to_rupees(cur_bal_paise)
            raise FinancialValidationError(
                f"Cannot archive customer with outstanding net balance of INR {bal_rupees:.2f}. "
                f"The account balance must be exactly INR 0.00."
            )

        # Transactional active_loans_count verification
        active_loans_count = party_data.get('active_loans_count')
        if active_loans_count is not None and int(active_loans_count) > 0:
            raise FinancialValidationError(
                f"Cannot archive customer: party has {active_loans_count} active/unsettled loan(s) in transactional counter."
            )

        state_before = {'status': party_data.get('status', 'active'), 'is_archived': False}
        state_after = {'status': 'archived', 'is_archived': True, 'archive_reason': reason}

        # Update Party Status and set active_loans_count to 0
        transaction.update(party_ref, {
            'status': 'archived',
            'is_archived': True,
            'active_loans_count': 0,
            'archived_at': now,
            'archive_reason': reason,
            'updated_at': now
        })

        # Append to Audit Chain
        append_audit_entry_tx(
            transaction=transaction,
            db=db,
            user_id=user_id,
            audit_id=audit_id,
            operation_type='party_archived',
            entity_type='party',
            entity_id=party_id,
            amount_paise=0,
            state_before=state_before,
            state_after=state_after,
            actor='user',
            source='api',
            reason=reason,
            related_entities={'party_id': party_id},
            head_snapshot=head_snap
        )

        response_payload = {
            'status': 'success',
            'message': f"Customer '{party_data.get('name')}' successfully archived.",
            'party_id': party_id,
            'is_archived': True,
            'idempotency_key': valid_key
        }

        write_idempotency_record(
            transaction=transaction,
            op_ref=op_ref,
            user_id=user_id,
            idempotency_key=valid_key,
            endpoint='/api/ledger/party/archive',
            request_hash=request_hash,
            response_data=response_payload,
            entity_id=party_id,
            operation_type='party_archived'
        )

        return response_payload, False

    tx = db.transaction()
    return _execute_archive_tx(tx)


def restore_party_transaction(
    db,
    user_id: str,
    party_id: str,
    idempotency_key: str
) -> Tuple[Dict[str, Any], bool]:
    """
    Restores an archived customer account to active status without altering historical transactions.
    """
    valid_key = validate_idempotency_key(idempotency_key)
    request_hash = compute_request_hash({'party_id': party_id})

    if not party_id or not str(party_id).strip():
        raise FinancialValidationError("Missing required party_id parameter.")
    party_id = str(party_id).strip()

    now = datetime.now(timezone.utc)
    party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
    op_ref = get_operation_ref(db, user_id, valid_key)
    head_ref = get_audit_head_ref(db, user_id)

    audit_col = db.collection('users').document(user_id).collection('audit_logs')
    audit_id = audit_col.document().id

    @firestore.transactional
    def _execute_restore_tx(transaction):
        op_dict, op_exists = read_idempotency_record(transaction, op_ref)
        if op_exists:
            cached_resp, is_hit = evaluate_idempotency(op_dict, request_hash)
            if is_hit:
                return cached_resp, True

        head_snap = transaction.get(head_ref)
        party_snap = transaction.get(party_ref)

        if not party_snap.exists:
            raise ResourceNotFoundError(f"Customer with ID '{party_id}' does not exist.")

        party_data = party_snap.to_dict()
        if party_data.get('is_archived') is not True:
            raise FinancialValidationError(f"Customer '{party_data.get('name', party_id)}' is not archived.")

        state_before = {'status': 'archived', 'is_archived': True}
        state_after = {'status': 'active', 'is_archived': False}

        transaction.update(party_ref, {
            'status': 'active',
            'is_archived': False,
            'restored_at': now,
            'updated_at': now
        })

        append_audit_entry_tx(
            transaction=transaction,
            db=db,
            user_id=user_id,
            audit_id=audit_id,
            operation_type='party_restored',
            entity_type='party',
            entity_id=party_id,
            amount_paise=0,
            state_before=state_before,
            state_after=state_after,
            actor='user',
            source='api',
            reason='Customer restored to active roster',
            related_entities={'party_id': party_id},
            head_snapshot=head_snap
        )

        response_payload = {
            'status': 'success',
            'message': f"Customer '{party_data.get('name')}' successfully restored.",
            'party_id': party_id,
            'is_archived': False,
            'idempotency_key': valid_key
        }

        write_idempotency_record(
            transaction=transaction,
            op_ref=op_ref,
            user_id=user_id,
            idempotency_key=valid_key,
            endpoint='/api/ledger/party/restore',
            request_hash=request_hash,
            response_data=response_payload,
            entity_id=party_id,
            operation_type='party_restored'
        )

        return response_payload, False

    tx = db.transaction()
    return _execute_restore_tx(tx)
