import os
import logging
from flask import Blueprint, request, jsonify
from auth import require_firebase_auth
from werkzeug.utils import secure_filename
from config import Config
try:
    from openai import OpenAI
except ImportError:
    OpenAI = None

logger = logging.getLogger(__name__)
voice_bp = Blueprint('voice', __name__)

# Initialize OpenAI Client (using config key)
openai_client = None
if Config.OPENAI_API_KEY:
    try:
        openai_client = OpenAI(api_key=Config.OPENAI_API_KEY)
    except Exception as e:
        logger.error(f"Failed to initialize OpenAI client inside voice routes: {e}")

@voice_bp.route('/api/transcribe', methods=['POST'])
@require_firebase_auth
def transcribe_audio():
    """
    Accepts multipart audio file upload, transcribes it using 
    OpenAI Whisper API, and returns the transcribed text.
    """
    if 'audio' not in request.files:
        return jsonify({"error": "No audio file part in request"}), 400
        
    audio_file = request.files['audio']
    if audio_file.filename == '':
        return jsonify({"error": "No selected audio file"}), 400
        
    temp_path = None
    try:
        # Create temp folder inside workspace if it doesn't exist
        temp_dir = os.path.join(os.path.dirname(__file__), '..', 'temp_audio')
        os.makedirs(temp_dir, exist_ok=True)
        
        filename = secure_filename(audio_file.filename)
        temp_path = os.path.join(temp_dir, filename)
        audio_file.save(temp_path)
        logger.info(f"Saved uploaded audio file to temporary path: {temp_path}")
        
        # Check if OpenAI is initialized
        if openai_client:
            logger.info("Transcribing audio using OpenAI Whisper-1 model...")
            with open(temp_path, "rb") as f:
                transcription = openai_client.audio.transcriptions.create(
                    model="whisper-1",
                    file=f
                )
            
            transcript_text = transcription.text
            logger.info(f"OpenAI transcription result: '{transcript_text}'")
            
            # Clean up temp file
            if os.path.exists(temp_path):
                os.remove(temp_path)
                
            return jsonify({
                "status": "success",
                "text": transcript_text
            }), 200
        else:
            logger.warning("OpenAI client not configured for Whisper. Returning mock fallback transcription.")
            # Local mock fallback transcription for testing if key is missing/invalid
            mock_text = "Ramesh Bhai ne 2 lakh aapya 3 taka vyaj par"
            
            if os.path.exists(temp_path):
                os.remove(temp_path)
                
            return jsonify({
                "status": "success",
                "text": mock_text,
                "note": "Whisper mock fallback active"
            }), 200
            
    except Exception as e:
        logger.error(f"Error occurred during audio transcription: {e}", exc_info=True)
        # Ensure temp file clean up in case of error
        if temp_path and os.path.exists(temp_path):
            try:
                os.remove(temp_path)
            except Exception as cleanup_err:
                logger.error(f"Failed to delete temp file {temp_path}: {cleanup_err}")
                
        return jsonify({
            "error": "Failed to transcribe audio",
            "details": str(e)
        }), 500
