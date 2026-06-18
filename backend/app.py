import os
import logging
from flask import Flask, jsonify
from flask_cors import CORS
from config import Config, init_firebase
from routes.chat_routes import chat_bp
from routes.ledger_routes import ledger_bp
from routes.voice_routes import voice_bp
from routes.ocr_routes import ocr_bp

logger = logging.getLogger(__name__)

def create_app():
    # Initialize Flask
    app = Flask(__name__)
    
    # Configure CORS (allow access from development machines/emulators)
    CORS(app, resources={r"/api/*": {"origins": "*"}})
    
    # Load Configurations
    app.config.from_object(Config)
    
    # Initialize Firestore admin connection
    init_firebase()
    
    # Register blueprints
    app.register_blueprint(chat_bp)
    app.register_blueprint(ledger_bp)
    app.register_blueprint(voice_bp)
    app.register_blueprint(ocr_bp)
    
    # Register core health-check route
    @app.route('/')
    def root():
        return jsonify({
            "service": "Smart Vyapaar Ledger AI Backend API",
            "status": "healthy",
            "firebase_connected": app.config.get('firebase_initialized', True)
        }), 200
        
    @app.route('/health')
    def health():
        return jsonify({"status": "OK"}), 200
        
    return app

if __name__ == '__main__':
    # Initialize app and run
    app = create_app()
    port = int(os.getenv("PORT", 5000))
    logger.info(f"Starting server on port {port}...")
    app.run(host='0.0.0.0', port=port, debug=Config.DEBUG)
else:
    # WSGI context (e.g. gunicorn)
    gunicorn_app = create_app()
