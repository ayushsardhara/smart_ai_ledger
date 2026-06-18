import logging
from datetime import datetime
from flask import Blueprint, request, jsonify
from services.firebase_service import (
    save_chat_message,
    get_chat_history,
    get_user_ledger_context,
    add_transaction
)
from services.llm_service import query_llm_for_ledger

logger = logging.getLogger(__name__)
chat_bp = Blueprint('chat', __name__)

@chat_bp.route('/api/chat', methods=['POST'])
def handle_chat_message():
    """
    Core API endpoint to receive chat messages, run AI intent parsing, 
    write transactions to Firestore if applicable, and return responses.
    """
    data = request.get_json() or {}
    user_id = data.get('user_id')
    message = data.get('message')
    
    if not user_id or not message:
        return jsonify({"error": "Missing user_id or message parameters"}), 400
        
    try:
        # 1. Fetch Chat History
        chat_history = get_chat_history(user_id, limit=8)
        
        # 2. Fetch Ledger Context Summary
        ledger_context = get_user_ledger_context(user_id)
        
        # 3. Get Current Time
        current_time_str = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
        
        # 4. Invoke LLM Engine
        parsed_result = query_llm_for_ledger(
            user_message=message,
            chat_history=chat_history,
            ledger_context=ledger_context,
            current_time_str=current_time_str
        )
        
        # 5. Process Transaction Logging if Intent fits & complete
        tx_id = None
        if parsed_result.get('intent') == 'add_transaction' and parsed_result.get('is_complete') is True:
            tx_data = parsed_result.get('transaction')
            if tx_data:
                # Add to database
                tx_id = add_transaction(user_id, tx_data)
                logger.info(f"Transaction registered successfully! Doc ID: {tx_id}")
                parsed_result['transaction']['id'] = tx_id
                
        # 6. Save User & AI messages to Chat History
        save_chat_message(user_id, 'user', message)
        save_chat_message(user_id, 'ai', parsed_result.get('ai_response'))
        
        return jsonify({
            "intent": parsed_result.get('intent'),
            "transaction": parsed_result.get('transaction'),
            "ai_response": parsed_result.get('ai_response'),
            "is_complete": parsed_result.get('is_complete'),
            "transaction_id": tx_id
        }), 200
        
    except Exception as e:
        logger.error(f"Error handling chat message endpoint: {e}", exc_info=True)
        return jsonify({
            "error": "Internal server error occurred",
            "details": str(e)
        }), 500
