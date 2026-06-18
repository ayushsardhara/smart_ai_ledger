# Use slim python image for lighter size
FROM python:3.10-slim

# Prevent python from writing pyc files to disk and buffer stdout/stderr
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

# Set workspace directory
WORKDIR /app

# Install system dependencies if required (none needed currently for basic packages)

# Copy python dependencies file first to leverage docker caching
COPY requirements.txt .

# Install dependencies
RUN pip install --no-cache-dir -r requirements.txt

# Copy all project files
COPY . .

# Expose server port
EXPOSE 5000

# Run with Gunicorn in production mode
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "app:gunicorn_app"]
