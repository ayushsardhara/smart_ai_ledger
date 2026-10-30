import os
import json
import logging
try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass
import firebase_admin
from firebase_admin import credentials, firestore

# Setup Logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s [%(levelname)s] %(name)s: %(message)s'
)
logger = logging.getLogger(__name__)

# Environment variables loaded

class Config:
    PORT = int(os.getenv("PORT", 5000))
    DEBUG = os.getenv("FLASK_ENV") == "development"
    
    # AI Config
    OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")
    LLM_MODEL = os.getenv("LLM_MODEL", "gpt-4o-mini") # default fast & cheap model

# Initialize Firebase Admin SDK
db = None

def init_firebase():
    global db
    if db is not None:
        return db
        
    try:
        # Check if Firebase is already initialized
        firebase_admin.get_app()
        db = firestore.client()
        logger.info("Firebase Admin already initialized, retrieved firestore client.")
        return db
    except ValueError:
        pass # Not initialized yet, proceed
        
    cred_path = os.getenv("FIREBASE_CREDENTIALS_PATH")
    cred_json = os.getenv("FIREBASE_CREDENTIALS_JSON")
    
    try:
        if cred_json:
            # Load credentials from inline JSON string
            logger.info("Initializing Firebase using FIREBASE_CREDENTIALS_JSON environment variable.")
            cred_dict = json.loads(cred_json)
            cred = credentials.Certificate(cred_dict)
            firebase_admin.initialize_app(cred)
        elif cred_path and os.path.exists(cred_path):
            logger.info(f"Initializing Firebase using FIREBASE_CREDENTIALS_PATH: {cred_path}")
            cred = credentials.Certificate(cred_path)
            firebase_admin.initialize_app(cred)
        else:
            # Fallback to Application Default Credentials (ADC) or default credentials (e.g. locally logged in CLI)
            logger.info("Initializing Firebase using Application Default Credentials (ADC) / local context.")
            firebase_admin.initialize_app()
            
        db = firestore.client()
        logger.info("Firebase Admin SDK successfully initialized.")
        return db
    except Exception as e:
        logger.error(f"Error initializing Firebase Admin SDK: {e}")
        # Return none or mock client in development to prevent complete failure if credentials are not configured yet
        logger.warning("Running without a valid Firebase Firestore connection. Firestore calls will fail!")
        return None

# Perform basic check
if not Config.OPENAI_API_KEY:
    logger.warning("OPENAI_API_KEY is not set in the environment. AI features will fail!")
