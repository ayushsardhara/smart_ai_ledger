import os
import json
import logging
import re
try:
    from openai import OpenAI
except ImportError:
    OpenAI = None
from config import Config

logger = logging.getLogger(__name__)

# Initialize OpenAI Client
openai_client = None
if Config.OPENAI_API_KEY:
    if OpenAI is None:
        logger.error("OPENAI_API_KEY is configured, but the 'openai' package is not installed.")
    else:
        try:
            openai_client = OpenAI(api_key=Config.OPENAI_API_KEY)
        except Exception as e:
            logger.error(f"Failed to create OpenAI client: {e}")

def query_llm_for_ledger(user_message, chat_history, ledger_context, current_time_str):
    """
    Sends the user message, history, and current ledger context to OpenAI.
    Extracts structured transaction logs OR answers questions.
    """
    
    system_prompt = f"""
You are "Smart Vyapaar Ledger AI", a premium conversational ledger and bookkeeping assistant for Indian shopkeepers, traders, tile dealers, and lenders.
The current date and time is {current_time_str}.

You have access to the user's real-time financial ledger database. Here is the current state of their ledger (Parties list, active loans, and recent activity logs):
---
{ledger_context}
---

Your job is to read the user's input (which can be in English, Hindi, Gujarati, or Hinglish) and return a strict JSON response.
You must classify the user's message, extract transaction details if they are recording a lending/borrowing or payment transaction, or answer their question using the ledger context.

### Slang translation guide:
- "aapya", "apiya", "diye", "lent", "de diye", "dhare aapya", "loan didhi" -> type: "lent" (We lent money, they owe us a loan)
- "lidha", "leedha", "liye", "borrowed", "udhaar lidha" -> type: "borrowed" (We borrowed money/loan from them)
- "vapas", "returned", "payment aavi", "paid back", "chuthaye", "clear karva", "jama thaya" -> type: "repayment" (They repaid us, or we paid them back to clear an existing loan)
- "vyaj", "vyaj par", "taka", "taka vyaj" -> interest_rate. (e.g. "3 taka" -> interest_rate: 3.0, interest_type: "monthly_simple")
- "lakh" -> 100000
- "karan", "hazar", "k" -> 1000
- "peti" -> 100000 (slang)

### Interest Rate Default Rules:
- If a percentage is mentioned like "3 taka" or "2 percent", assume interest_rate = percentage, interest_type = "monthly_simple" (which is the standard in local Indian business).
- If no interest is mentioned, set interest_rate = 0.0, interest_type = "flat".

### Querying the Ledger:
When the user asks questions, read the ledger context above and perform the necessary filter calculations:
- "How much does X owe?" -> Sum the (remaining_principal + accrued interest) for all active loans of type 'lent' for person X.
- "Show X's active loans" -> List each active loan of person X with its principal, start date, and accrued interest.
- "Show loans created in 2024" -> Find all loans whose start date falls within year 2024.
- "Who owes me more than ₹50,000?" -> Find all parties whose net receivable balance (sum of remaining principal + accrued interest of active loans) exceeds 50,000.
- "Which loans are overdue?" -> Check if any active loan has a due_date that is before today ({current_time_str[:10]}).
- "How much interest have I earned this year?" -> Sum the interest accrued on all active lent loans in the current year.
- "Show all unpaid loans" -> List all active loans with status == 'active'.

### Output JSON Format:
You must return ONLY a valid JSON string (no markdown blocks, no prefix, no suffix, no ```json formatting) matching this schema:
{{
  "intent": "add_transaction" | "financial_query" | "general_chat",
  "transaction": {{
    "person": "Name of the person (Title cased)",
    "amount": 50000.0,
    "type": "lent" | "borrowed" | "repayment",
    "interest_rate": 2.0,
    "interest_type": "monthly_simple" | "annual_simple" | "flat",
    "date": "YYYY-MM-DD", // parse relative words like 'kal' (yesterday), 'aaj' (today). Fallback to today's date if not mentioned.
    "due_date": "YYYY-MM-DD" or null,
    "notes": "Short description / slang details mentioned"
  }} or null,
  "ai_response": "Your friendly response back to the user. Speak in the SAME language/slang style they used (Hinglish/Gujarati/Hindi/English). If recording a transaction, confirm the details cleanly. If answering a query, use the ledger context, perform the math, and explain clearly. If information is missing to record a transaction, ask for the missing details.",
  "is_complete": true | false // True if intent is add_transaction and we have at least 'person' and 'amount' to record it. False if details are missing.
}}

Do NOT wrap the JSON in ```json markdown blocks. Return the raw JSON string directly.
"""

    messages = [
        {"role": "system", "content": system_prompt}
    ]
    
    # Add recent history
    for msg in chat_history[-6:]:
        role = "user" if msg['sender'] == 'user' else "assistant"
        messages.append({"role": role, "content": msg['message']})
        
    # Add current message
    messages.append({"role": "user", "content": user_message})

    # Call OpenAI if client exists
    if openai_client:
        try:
            logger.info("Sending request to OpenAI API...")
            response = openai_client.chat.completions.create(
                model=Config.LLM_MODEL,
                messages=messages,
                response_format={"type": "json_object"},
                temperature=0.2
            )
            raw_response = response.choices[0].message.content
            logger.info(f"OpenAI raw response: {raw_response}")
            return json.loads(raw_response)
        except Exception as e:
            logger.error(f"OpenAI API call failed: {e}")
            # Fall back to local pattern matching
            
    # Mock / Local regex fallback if OpenAI is not configured or fails
    logger.info("Running local parsing fallback engine...")
    return parse_locally_fallback(user_message, current_time_str)

def parse_locally_fallback(message, current_time_str):
    """
    Regex fallback parser to support offline development or missing API keys.
    """
    msg_lower = message.lower()
    
    # Defaults
    intent = "general_chat"
    transaction = None
    ai_response = "Samajh nahi aaya. Please check OpenAI API configuration or try again."
    is_complete = False
    
    # Basic classification
    is_repayment = any(word in msg_lower for word in ["vapas", "returned", "payment", "paid", "jama", "repay"])
    is_tx = any(word in msg_lower for word in ["aapa", "aapya", "diye", "lent", "lidha", "liye", "borrowed", "lakh", "hazar"])
    is_query = any(word in msg_lower for word in ["ketla", "baki", "balance", "total", "vyaj", "interest", "report", "overdue", "owe", "unpaid"])
    
    if is_tx or is_repayment:
        intent = "add_transaction"
        # Extract Amount
        amount = 0.0
        amount_match = re.search(r'(\d+)\s*(lakh|lakhs|laakh|lac|lacs|hazar|k|thousand)?', msg_lower)
        if amount_match:
            val = float(amount_match.group(1))
            unit = amount_match.group(2)
            if unit in ["lakh", "lakhs", "laakh", "lac", "lacs"]:
                amount = val * 100000
            elif unit in ["hazar", "k", "thousand"]:
                amount = val * 1000
            else:
                amount = val
                
        # Extract Name
        name = "Unknown"
        name_match = re.search(r'\b([A-Z][a-z]+)\b', message)
        if name_match:
            name = name_match.group(1)
        else:
            split_words = message.split()
            for i, w in enumerate(split_words):
                if w.lower() in ["ne", "ko", "bhai", "patel"] and i > 0:
                    name = split_words[i-1].capitalize()
                    break
        
        # Transaction Type
        if is_repayment:
            tx_type = "repayment"
        else:
            tx_type = "lent"
            if any(word in msg_lower for word in ["lidha", "liye", "borrowed"]):
                tx_type = "borrowed"
            
        # Interest rate
        rate = 0.0
        rate_match = re.search(r'(\d+)\s*(taka|percent|%|interest)', msg_lower)
        if rate_match:
            rate = float(rate_match.group(1))
            
        date_str = current_time_str[:10]
        
        transaction = {
            "person": name,
            "amount": amount,
            "type": tx_type,
            "interest_rate": rate,
            "interest_type": "monthly_simple" if rate > 0 else "flat",
            "date": date_str,
            "due_date": None,
            "notes": f"Recorded via offline fallback: {message}"
        }
        
        is_complete = amount > 0 and name != "Unknown"
        if is_complete:
            if tx_type == "repayment":
                ai_response = f"[Offline Fallback] Maine record kar liya hai: {name} ne INR {amount} repay kiya."
            else:
                action_str = "lent" if tx_type == "lent" else "borrowed"
                ai_response = f"[Offline Fallback] Maine record kiya hai: {name} ko {amount} {action_str} kiya {rate}% interest par."
        else:
            ai_response = "[Offline Fallback] Kisne kitne paise diye / liye / return kiye? Clear confirm karo."
            
    elif is_query:
        intent = "financial_query"
        ai_response = "[Offline Fallback] Aapka details check karne ke liye OpenAI key configuration active honi chahiye."
        
    else:
        ai_response = "Namaste! Main Vyapaar Smart Ledger Assistant hu. Aap direct bol sakte hai, jaise 'Ramesh ko 50000 diye 2 taka vyaj par' ya 'Ravi na ketla baki chhe?'"
        
    return {
        "intent": intent,
        "transaction": transaction,
        "ai_response": ai_response,
        "is_complete": is_complete
    }
