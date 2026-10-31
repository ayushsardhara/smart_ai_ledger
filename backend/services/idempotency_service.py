"""
Durable Idempotency Service for Smart Ledger Financial Operations.

Binds client-generated UUIDs to authenticated tenant, endpoint, and canonical
request payload hash. Enforces strict replay protection and conflict detection
within atomic Firestore transactions.
"""

import json
import uuid
import hashlib
import logging
from datetime import datetime, timezone

logger = logging.getLogger(__name__)


class IdempotencyError(Exception):
    """Base exception for idempotency violations."""
    pass


class IdempotencyConflictError(IdempotencyError):
    """Raised when an idempotency key is reused with a conflicting request payload."""
    pass


class IdempotencyPendingError(IdempotencyError):
    """Raised when an operation with the same key is currently in progress."""
    pass


def validate_idempotency_key(key_str: str) -> str:
    """
    Validates that key_str is a non-empty string and a valid UUID.
    Returns the canonical lowercase UUID string, or raises ValueError.
    """
    if not key_str or not isinstance(key_str, str):
        raise ValueError("Missing or invalid idempotency key: must be a non-empty string.")
    
    clean_key = key_str.strip()
    try:
        parsed = uuid.UUID(clean_key)
        return str(parsed).lower()
    except (ValueError, AttributeError, TypeError):
        raise ValueError(f"Invalid idempotency key format '{key_str}': must be a valid UUIDv4.")


def compute_request_hash(data: dict) -> str:
    """
    Computes a deterministic SHA-256 hash of the canonical JSON representation of data.
    Excludes operation identity keys to ensure consistent payload representation.
    """
    if not isinstance(data, dict):
        data = {}
    
    # Exclude idempotency key or transport metadata from canonical payload hash
    filtered = {
        k: v for k, v in data.items() 
        if k not in ('idempotency_key', 'X-Idempotency-Key', 'user_id')
    }
    
    # Canonical JSON: sorted keys, compact separators, ISO strings for datetimes
    def default_serializer(obj):
        if isinstance(obj, datetime):
            return obj.isoformat()
        return str(obj)

    canonical_json = json.dumps(
        filtered,
        sort_keys=True,
        separators=(',', ':'),
        default=default_serializer
    )
    return hashlib.sha256(canonical_json.encode('utf-8')).hexdigest()


def get_operation_ref(db, user_id: str, idempotency_key: str):
    """Returns Firestore DocumentReference for a tenant's durable operation record."""
    return db.collection('users').document(user_id).collection('operations').document(idempotency_key)


def read_idempotency_record(transaction, op_ref):
    """
    Reads the operation record within a Firestore transaction.
    Returns (record_dict, exists_bool).
    """
    snapshot = transaction.get(op_ref)
    if snapshot.exists:
        return snapshot.to_dict(), True
    return None, False


def evaluate_idempotency(record: dict, request_hash: str):
    """
    Evaluates an existing idempotency record against the incoming request hash.
    - If hash matches and status is completed: returns (cached_response, True)
    - If hash differs: raises IdempotencyConflictError
    - If status is pending: raises IdempotencyPendingError
    """
    stored_hash = record.get('request_hash')
    if stored_hash and stored_hash != request_hash:
        logger.warning(
            f"Idempotency conflict detected for key {record.get('key')}. "
            f"Stored hash: {stored_hash}, incoming hash: {request_hash}"
        )
        raise IdempotencyConflictError(
            "Idempotency key was previously used with a conflicting request payload."
        )

    status = record.get('status')
    if status == 'completed':
        logger.info(f"Idempotency cache HIT for key {record.get('key')}.")
        return record.get('response_data'), True
    elif status == 'pending':
        raise IdempotencyPendingError(
            "An identical financial operation with this key is currently in progress."
        )
    
    return None, False


def write_idempotency_record(
    transaction,
    op_ref,
    user_id: str,
    idempotency_key: str,
    endpoint: str,
    request_hash: str,
    response_data: dict,
    entity_id: str,
    operation_type: str
):
    """
    Writes the completed durable operation record within the transaction.
    Durable operation identity records are permanently preserved to prevent duplicate executions.
    """
    now = datetime.now(timezone.utc)
    op_data = {
        'key': idempotency_key,
        'tenant_id': user_id,
        'endpoint': endpoint,
        'operation_type': operation_type,
        'request_hash': request_hash,
        'status': 'completed',
        'entity_id': entity_id,
        'response_data': response_data,
        'created_at': now,
        'updated_at': now
    }
    transaction.set(op_ref, op_data)
