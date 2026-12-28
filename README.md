# mechlib

**Image metadata management system for mechanical parts and prototypes**

mechlib enables teams to upload images, embed custom metadata using ExifTool, store them in AWS S3, and perform semantic search using vector embeddings with PostgreSQL pgvector.

## Key Features

- **Custom Metadata Embedding**: Add rich metadata (brand, materials, mechanism, project) directly into image files using ExifTool custom XMP namespace
- **Hybrid Search**: Combine keyword matching and semantic search for better results using PostgreSQL full-text search + vector embeddings
- **S3 Storage**: Scalable cloud storage with presigned URLs for secure access
- **React Frontend**: Drag-and-drop upload interface with real-time processing and search
- **REST API**: FastAPI backend with Google OAuth authentication
- **Cost-Effective**: ~$23/month production deployment using pgvector on AWS EC2

## Architecture

```
┌─────────────────────────────┐
│  Frontend (React + Vite)    │
│  - Upload, tag, search      │
└──────────┬──────────────────┘
           │ REST API
           ↓
┌─────────────────────────────┐        ┌─────────────────────┐
│  AWS EC2                    │        │  AWS S3             │
│  ┌─────────────────────┐    │        │  - Image files      │
│  │  FastAPI backend    │────┼───────→│  - Presigned URLs   │
│  └──────┬──────────────┘    │        └─────────────────────┘
│         ↓                   │
│  ┌─────────────────────┐    │
│  │  pgbouncer          │    │
│  └──────┬──────────────┘    │
│         ↓                   │
│  ┌─────────────────────┐    │
│  │  PostgreSQL         │    │
│  │  + pgvector         │    │
│  │  + full-text search │    │
│  └─────────────────────┘    │
└─────────────────────────────┘
```

**Deployment Model:**
- **Frontend**: Runs locally at `localhost:5173`; other origins need a CORS change in `backend/src/api/main.py`
- **Backend**: FastAPI and PostgreSQL + pgvector on EC2, images in S3
- **Search**: Hybrid keyword + semantic search via REST API
- **Auth**: Google OAuth 2.0 + JWT tokens

## Quick Start

### Prerequisites

- Docker and Docker Compose
- Node.js 20.19+ or 22.12+, and pnpm
- AWS account with S3 bucket configured
- OpenAI API key (or Gemini/Ollama for embeddings)
- Google OAuth 2.0 credentials (for authentication)

### Local Development Setup

1. **Clone the repository:**
   ```bash
   git clone https://github.com/your-org/mechlib.git
   cd mechlib
   ```

2. **Configure backend environment** (from the repo root):
   ```bash
   cd backend
   cp .env.template .env
   # Edit .env with your configuration:
   # - AWS credentials and S3 bucket
   # - PostgreSQL connection details, with PSQL_HOST=pgbouncer for Docker Compose
   # - EMBEDDING_PROVIDER and EMBEDDING_MODEL (the template defaults to ollama), plus the API key
   # - Google OAuth client ID
   # - JWT secret key (generate with: openssl rand -hex 32)
   ```

3. **Create the Docker config files** in `docker/`. They hold credentials, so they are gitignored. Use the same database name, user, and password as `backend/.env`.

   `docker/.env`:
   ```bash
   PSQL_USER=mechlib_user
   PSQL_PASSWORD=your-secure-password
   PSQL_DATABASE=mechlib
   ```

   `docker/userlist.txt`:
   ```
   "mechlib_user" "your-secure-password"
   ```

   `docker/pgbouncer.ini`:
   ```ini
   [databases]
   mechlib = host=postgres port=5432 dbname=mechlib

   [pgbouncer]
   listen_addr = 0.0.0.0
   listen_port = 6432
   auth_type = plain
   auth_file = /etc/pgbouncer/userlist.txt
   pool_mode = transaction
   max_client_conn = 100
   default_pool_size = 20
   ignore_startup_parameters = extra_float_digits
   ```

   `docker/init.sql`:
   ```sql
   CREATE EXTENSION IF NOT EXISTS vector;
   ```

4. **Start backend services with Docker Compose** (from the repo root):
   ```bash
   cd docker
   docker compose up -d
   ```
   This starts:
   - PostgreSQL + pgvector (port 5432, internal to the Docker network)
   - pgbouncer connection pooling (port 6432)
   - FastAPI server (port 8000)

5. **Configure and start frontend** (from the repo root):
   ```bash
   cd frontend
   pnpm install

   # Create .env.local with API endpoint and Google OAuth client ID
   cat > .env.local << EOF
   VITE_API_BASE_URL=http://localhost:8000
   VITE_GOOGLE_CLIENT_ID=your-google-client-id.apps.googleusercontent.com
   EOF

   pnpm dev
   ```
   Access at http://localhost:5173

### Manual Backend Setup (Alternative)

To run FastAPI outside Docker, set `PSQL_HOST=localhost` in `backend/.env.local`, which takes precedence over `.env` and must hold the full configuration. PostgreSQL still has to be running.

```bash
cd backend
uv sync  # Install dependencies (use uv, not pip)
source .venv/bin/activate

# Start FastAPI server
uvicorn src.api.main:app --host 0.0.0.0 --port 8000 --reload
```

## Usage

### Upload and Process Images

1. Open the frontend at http://localhost:5173
2. Sign in with your Google account
3. Drag and drop images or click to upload
4. Fill in metadata:
   - **Description**: Detailed description of the part
   - **Brand**: Manufacturer name
   - **Materials**: Select applicable materials (Plastic, Metal, etc.)
   - **Process**: Manufacturing processes used
   - **Mechanism**: Type of mechanism (bayonet, threaded, snap-fit, etc.)
   - **Project**: Associated project name
5. Click "Process Images" to:
   - Embed metadata into image files using ExifTool
   - Upload to S3
   - Generate vector embeddings
   - Store in database for search

### Search Images

Use the search interface in the frontend:

1. Enter a natural language query (e.g., "red plastic keyboard switches")
2. Configure search parameters:
   - **Results (k)**: Number of results to return (default: 10)
   - **Score threshold**: Maximum distance (0.0-2.0, default: 1.0)
     - Lower = more strict, higher = more lenient
   - Hybrid search is always on in the UI; API callers can set `use_hybrid: false`
3. View results with images, metadata, and relevance scores

### API Endpoints

The FastAPI backend provides REST endpoints (see http://localhost:8000/docs for interactive docs):

- `POST /auth/google` - Authenticate with Google OAuth
- `POST /upload` - Upload images
- `POST /process` - Process images (embed metadata, upload to S3, add to vector DB)
- `POST /search` - Search images with hybrid search
- `PUT /update-metadata` - Update metadata for existing image
- `DELETE /delete-image` - Delete image from S3 and database

## Production Deployment

Deploy to AWS EC2 for ~$23/month:

**Infrastructure:**
- EC2 t3.small instance with Docker + PostgreSQL + pgvector
- S3 bucket for images
- S3 bucket for database backups (deleted after 365 days)
- Security group opening SSH (22) and pgbouncer (6432) only; reaching FastAPI remotely needs a port 8000 rule

**Deploy with Terraform:**
```bash
cd terraform
terraform init
terraform plan
terraform apply

# Pull the latest code on EC2 (discards local changes there) and restart services
cd ..
./deploy.sh
```

`deploy.sh` overwrites `backend/.env` on the server with the `mechlib/dev/env` secret from AWS Secrets Manager. Before the first deploy completes, create `init.sql`, `pgbouncer.ini`, and `userlist.txt` in `/opt/mechlib/docker/` (see Quick Start), and set `PSQL_HOST` to `pgbouncer` in the secret.

**Frontend Deployment Options:**
1. **Local only**: Run `pnpm dev` (no hosting costs)
2. **Cloud hosting**: Build and deploy to S3 + CloudFront, Netlify, or Vercel, after adding the origin to CORS in `backend/src/api/main.py`

## Project Structure

```
mechlib/
├── backend/                 # Python backend
│   ├── src/
│   │   ├── mechlib/         # Core library
│   │   │   ├── metadata_fetcher.py
│   │   │   ├── img_fetcher.py
│   │   │   ├── img_processor.py
│   │   │   ├── s3_store.py
│   │   │   └── vector_store.py (hybrid search)
│   │   └── api/
│   │       ├── main.py      # FastAPI app
│   │       ├── schemas.py   # Request/response models
│   │       └── routers/     # auth.py (Google OAuth + JWT), image.py
│   ├── config.py            # Configuration management
│   ├── .ExifTool_config     # Custom XMP namespace
│   └── pyproject.toml       # Dependencies (use uv)
├── frontend/                # React frontend
│   ├── src/
│   │   ├── components/      # React components
│   │   │   ├── ImageUploader.tsx
│   │   │   ├── Processor.tsx        # Metadata form, upload + process
│   │   │   ├── SearchComponent.tsx
│   │   │   ├── Gallery.tsx
│   │   │   └── Login.tsx
│   │   ├── contexts/        # React context (auth)
│   │   └── lib/             # Class name helper
│   └── package.json
├── terraform/               # AWS infrastructure as code
│   ├── ec2.tf
│   ├── s3-data.tf
│   ├── s3-backup.tf
│   └── security_groups.tf
└── docker/                  # Docker Compose for local dev
    └── compose.yaml
```

## Custom XMP Metadata

mechlib defines a custom XMP namespace (`mechlib`) for mechanical part metadata:

**Available tags:**
- `Materials`: Array of materials (e.g., ["Plastic", "Metal", "Aluminum"])
- `Process`: Manufacturing processes (e.g., ["Injection Molding", "CNC"])
- `Brand`: Manufacturer name
- `Project`: Associated project
- `Person`: Owner/uploader
- `Mechanism`: Type (e.g., "bayonet", "threaded", "snap-fit")
- `Description`: Detailed description
- `Timestamp`: When metadata was added

**Example ExifTool usage:**
```bash
cd backend
exiftool -config .ExifTool_config \
  -XMP-mechlib:Brand="Cherry" \
  -XMP-mechlib:Materials="Plastic" \
  -XMP-mechlib:Description="MX Red linear switch" \
  -XMP-mechlib:Mechanism="mechanical switch" \
  -overwrite_original \
  image.png

# Read metadata
exiftool -XMP-mechlib:all image.png
```

## Configuration

Environment variables (`.env` file in `backend/`):

```bash
# AWS S3
AWS_S3_BUCKET=your-bucket-name
AWS_PROFILE=default
AWS_REGION=us-east-1

# PostgreSQL (pgvector)
PSQL_HOST=pgbouncer  # localhost when running FastAPI outside Docker
PSQL_PORT=6432  # pgbouncer port
PSQL_DATABASE=mechlib
PSQL_USER=your-username
PSQL_PASSWORD=your-password

# Embedding Provider (openai, gemini, or ollama)
EMBEDDING_PROVIDER=openai
EMBEDDING_MODEL=text-embedding-3-small

# API Keys
OPENAI_API_KEY=your-api-key  # Required if using OpenAI

# Google OAuth (for frontend authentication)
GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com

# JWT Configuration (for session management)
JWT_SECRET_KEY=your-secret-key  # Generate with: openssl rand -hex 32
JWT_ALGORITHM=HS256
JWT_EXPIRATION_HOURS=24
```

**Frontend environment variables** (`.env.local` file in `frontend/`):

```bash
VITE_API_BASE_URL=http://localhost:8000  # or your EC2 IP/domain
VITE_GOOGLE_CLIENT_ID=your-google-client-id.apps.googleusercontent.com
```

## Hybrid Search System

mechlib uses **hybrid search** to combine keyword matching and semantic understanding:

**How it works:**
1. **Keyword Search**: PostgreSQL full-text search with GIN index
   - Searches across all metadata fields
   - Fast exact/partial word matching
   - Automatically updated via database triggers

2. **Semantic Search**: Vector embeddings with cosine similarity
   - Finds conceptually similar images
   - Works even with different terminology

3. **Hybrid Combination**: Re-ranks the semantic results
   - Keyword matches reduce the distance by up to 0.3, by keyword rank
   - Keyword matches outside the semantic candidates (top 3 × k) are not returned
   - The API accepts `keyword_weight` but ignores it

**Why hybrid?**
- Pure keyword search misses conceptual matches
- Pure semantic search may miss exact term matches
- Hybrid ranks exact term matches higher among conceptually similar images

## Tech Stack

**Backend:**
- Python 3.12+ with `uv` package manager
- FastAPI for REST API
- PostgreSQL + pgvector for vector search
- LangChain for embeddings and document processing
- ExifTool for metadata embedding
- boto3 for S3 integration
- Google Auth for OAuth verification
- PyJWT for token management

**Frontend:**
- React 19 with Vite
- TailwindCSS for styling
- Fetch API for backend calls
- React Dropzone for file uploads
- React OAuth Google for authentication

**Infrastructure:**
- Docker & Docker Compose for local development
- Terraform for AWS infrastructure
- AWS EC2, S3, CloudWatch

## Development

**Tests:** none in the repo yet. `uv sync --extra dev` installs pytest.

**Add dependencies:**
```bash
cd backend
uv add package-name  # Use uv, NOT pip
```

**Frontend development:**
```bash
cd frontend
pnpm dev      # Development server
pnpm build    # Production build
pnpm preview  # Preview production build
pnpm lint     # Lint code
```

**Database management:**
```bash
# Access PostgreSQL in Docker
docker exec -it mechlib-postgres psql -U mechlib_user -d mechlib  # Use your PSQL_USER

# View tables
\dt

# Inspect vector table
\d mechlib_images

# Check full-text search setup
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_name = 'mechlib_images' AND column_name = 'search_vector';
```

## Security

**Access Control:**
- FastAPI backend: Port 8000 is closed in the Terraform security group; restrict it to authorized IPs if you open it
- Google OAuth: The backend accepts any valid Google account; limit who can sign in through the Google OAuth consent screen
- JWT tokens: 24-hour expiration (configurable)
- All image endpoints require a JWT; `/`, `/s3_health`, `/vectordb_health`, and `/auth/google` do not

**Credentials:**
- `.env` files contain secrets and MUST NOT be committed (verify `.gitignore`)
- Use environment variables for all sensitive data
- AWS credentials configured via AWS profile (not hardcoded)
- JWT secret key must be strong (32+ random bytes)

**Data Protection:**
- S3 presigned URLs expire after 1 hour (configurable)
- CORS allows only `localhost:5173` and `127.0.0.1:5173`
- Database passwords should be rotated regularly
- Use HTTPS in production (not HTTP)

## Google OAuth Setup

1. **Create OAuth 2.0 credentials** in Google Cloud Console:
   - Go to APIs & Services → Credentials
   - Create OAuth 2.0 Client ID (Web application)
   - Add authorized origins:
     - `http://localhost:5173` (development)
     - `https://yourdomain.com` (production)
   - Copy the Client ID

2. **Configure backend** (`.env`):
   ```bash
   GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com
   JWT_SECRET_KEY=your-secret-key  # Generate with: openssl rand -hex 32
   ```

3. **Configure frontend** (`.env.local`):
   ```bash
   VITE_GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com
   ```

## Troubleshooting

**Docker Compose fails to start:**
```bash
# Check if ports are in use
lsof -i :5432 :6432 :8000

# Reset and restart
cd docker
docker compose down -v  # WARNING: deletes the database volume
docker compose up -d
```

**Frontend can't connect to API:**
- Verify `VITE_API_BASE_URL` in frontend `.env.local`
- Check CORS settings in `backend/src/api/main.py`
- Ensure FastAPI is running: `curl http://localhost:8000/docs`

**Authentication errors:**
- Verify `GOOGLE_CLIENT_ID` matches in both backend and frontend `.env` files
- Check authorized origins in Google Cloud Console
- Ensure `JWT_SECRET_KEY` is set in backend `.env`; the API refuses to start if it is empty or a sample value
- Check browser console for specific error messages

**Search returns no results:**
- Verify images were successfully processed and uploaded
- Check database: `SELECT COUNT(*) FROM mechlib_images;`
- Try raising `score_threshold` (e.g., 1.2); it is a maximum distance, so higher is more lenient
- Check logs: `docker compose logs -f api`

**ExifTool errors:**
- Ensure `exiftool` is installed: `exiftool -ver`
- Check config file exists: `backend/.ExifTool_config`
- Verify image files are valid (not corrupted)

## Cost Estimate

**AWS Infrastructure (~$23/month):**
- EC2 t3.small (24/7): ~$15/month
- S3 storage (100GB images): ~$2.30/month
- S3 backup storage: ~$5/month
- Data transfer: ~$1/month

**Additional Costs:**
- OpenAI API (embeddings): $0.0001 per 1K tokens (~$0.10 per 1000 images)
- CloudFront (if used): ~$1-5/month depending on traffic
- Frontend hosting (optional): $0 (local) or $0-10/month (Netlify/Vercel free tier)

## License

MIT License (LICENSE file not added yet)

## Contributing

Contributions welcome! Please:
1. Fork the repository
2. Create a feature branch
3. Make your changes with tests
4. Submit a pull request with clear description

## Support

For issues and questions:
- Open an issue on GitHub
- Check logs:
  - Backend: `docker compose logs -f api`
  - Database: `docker compose logs -f postgres`
  - Frontend: Browser console
