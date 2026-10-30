"""Firebase ID-token authentication for all user-scoped API routes."""
from functools import wraps

from flask import g, jsonify, request
from firebase_admin import auth as firebase_auth


def require_firebase_auth(view):
    """Authenticate a Firebase user and bind all data access to token UID.

    A legacy user_id may still be sent by clients during migration, but it must
    exactly match the verified token UID. Routes should use g.user_id rather
    than trusting request data.
    """
    @wraps(view)
    def wrapped(*args, **kwargs):
        authorization = request.headers.get("Authorization", "")
        scheme, _, token = authorization.partition(" ")
        if scheme.lower() != "bearer" or not token.strip():
            return jsonify({"error": "Authentication required"}), 401

        try:
            decoded = firebase_auth.verify_id_token(token.strip(), check_revoked=True)
            uid = decoded.get("uid")
            if not uid:
                return jsonify({"error": "Invalid authentication token"}), 401
        except Exception:
            # Do not expose token verification details to callers.
            return jsonify({"error": "Invalid or expired authentication token"}), 401

        supplied_uid = None
        if request.method in ("POST", "PUT", "PATCH"):
            payload = request.get_json(silent=True) or {}
            supplied_uid = payload.get("user_id") or request.form.get("user_id")
        else:
            supplied_uid = request.args.get("user_id")

        if supplied_uid and supplied_uid != uid:
            return jsonify({"error": "Authenticated user does not match requested user"}), 403

        g.user_id = uid
        return view(*args, **kwargs)

    return wrapped
