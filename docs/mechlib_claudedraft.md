# MechLib - Image Management & Cataloging System

## Overview
A system for uploading, tagging, organizing, and querying product/project images with AI-assisted labeling and vector search capabilities.

## Core Workflow

### 1. Image Upload & Preprocessing
**Initial Implementation (Local Storage):**
- Upload album of images to local `/uploads/raw/` directory
- **Image validation**: file type (jpg, png, webp), size limits, dimensions
- **Thumbnail generation**: multiple sizes for grid display (saved to `/uploads/thumbnails/`)
- **Image optimization**: compression if needed while preserving quality
- **Deduplication check**: prevent duplicate uploads via SHA-256 hash comparison
- **Batch upload support**: progress indicators for multiple files
- Store original in `/uploads/raw/`, processed in `/uploads/processed/`

**Later Migration:**
- Move to AWS S3 with versioning enabled
- Organize buckets: `mechlib-raw`, `mechlib-processed`, `mechlib-thumbnails`

### 2. Metadata & Labeling
- Upload image to backend (FastAPI/Flask initially, Django later)
- Send image to LLM API (OpenAI Vision/Claude/Gemini) for analysis
- **Auto-generated labels**: LLM analyzes image and suggests tags with confidence scores
- **Manual review**: user can edit/add/remove labels in UI
- **Label consistency**: dropdown suggestions from existing labels in metadata
- **Validation rules**: required fields, format checking
- **Metadata schema**: enforce consistent structure
- **Storage**:
  - Initial: Save to `metadata.json` or `metadata/{image_hash}.json`
  - Later: Migrate to PostgreSQL
- Optionally embed metadata in image file using EXIF tool

### 3. Vector Database Storage
- Generate embeddings from image + metadata
- Upload to Pinecone with associated metadata
- **Index organization**: separate indexes by project or category
- **Metadata filtering**: enable hybrid search (vector + metadata filters)
- Store mapping of Pinecone ID to local file path (or S3 URL later)

### 4. Search & Retrieval
- Query database via REST API (FastAPI initially, Django later)
- **Search types**:
  - Text-based semantic search (query Pinecone)
  - Image similarity search (upload image, find similar)
  - Metadata filtering (brand, date range, project, etc.)
  - Combined hybrid search (vector + metadata filters)
- **Pagination**: handle large result sets
- **Relevance scoring**: return confidence scores from Pinecone
- Retrieve image files from local storage (or S3 later)

### 5. Presentation & Export
- Grid view with labels and descriptions
- **Categorized views**: group by brand, project, date, etc.
- **Sorting options**: date, relevance, manual ordering
- **Filtering UI**: multi-select filters for metadata fields
- **Save/Export features**:
  - Google Slides integration
  - PDF export
  - JSON/CSV metadata export
  - Share links with filtered views
- Serve images from local `/uploads/` (or CloudFront CDN later)

## Tech Stack

### Phase 1: MVP (Initial Implementation)

**Backend:**
- **FastAPI or Flask**: lightweight API endpoints
- **Langchain**: LLM orchestration for image analysis
- **JSON files**: metadata storage (`metadata.json` or per-image files)
- **Local filesystem**: image storage (`/uploads/` directory structure)

**Storage & ML:**
- **Pinecone**: vector database for embeddings
- **OpenAI Vision/Claude/Gemini**: image analysis LLM
- **Pillow (PIL)**: image processing and thumbnail generation
- **EXIF Tool** (optional): metadata embedding in image files

**Frontend:**
- **React** or **Streamlit**: UI framework (Streamlit for quick prototyping)
- **React Dropzone**: file upload interface (if using React)
- **Basic state management**: useState/useReducer or Streamlit session state

### Phase 2: Scale Up

**Backend:**
- **PostgreSQL**: migrate from JSON to relational database
- **AWS S3**: migrate from local storage to cloud storage
- **Redis**: add caching for frequent queries

**Infrastructure:**
- **Docker**: containerize application
- **Terraform**: IaC for AWS resources (S3, RDS)

### Phase 3: Production Ready

**Backend:**
- **Django REST Framework**: migrate from FastAPI to Django
- **Celery**: async task queue for image processing
- **Redis**: caching and Celery task queue backend

**Infrastructure:**
- **GitHub Actions**: CI/CD pipeline
- **Nginx**: reverse proxy and static file serving
- **CloudFront**: CDN for image delivery
- **Monitoring**: CloudWatch/Datadog

## Metadata Labels

### Required Fields
- **Title**: descriptive name (max 100 chars)
- **Description**: detailed description (auto-generated, editable)
- **Date**: upload date + optional capture date
- **Project**: associated project/collection

### Optional Fields
- **Brand**: manufacturer/brand name
- **Product Type**: category (part, assembly, tool, etc.)
- **Materials**: materials used/shown
- **Person**: person associated with image
- **Tags**: freeform tags for additional context
- **Location**: where image was taken
- **Status**: draft, published, archived

### System Metadata (Auto-generated)
- File hash (SHA-256)
- Original filename
- File size
- Dimensions
- Upload timestamp
- Uploader user ID
- Version number

## Testing Strategy

### LLM Evaluation
- Compare image analysis quality: GPT-4V vs Claude vs Gemini
- Test different prompts for description generation
- Measure accuracy of auto-tag suggestions
- Test multilingual support if needed

### System Testing
- **Image validation**: test edge cases (corrupted, wrong format, oversized)
- **Deletion policy**: soft delete only, require admin approval
- **Concurrency**: multiple users uploading simultaneously
- **Search relevance**: evaluate vector search quality
- **Performance**: load testing with 10k+ images
- **Security**: file upload vulnerabilities, injection attacks

### Integration Testing
- Google Slides API integration
- S3 upload/download reliability
- Pinecone query latency
- EXIF tool compatibility across formats

## UX/UI Features

### Upload Experience
- Drag-and-drop interface
- Bulk upload with progress bars
- Preview before processing
- Auto-save drafts

### Labeling Interface
- Auto-detect labels with confidence scores
- Inline editing
- Autocomplete from existing labels
- Bulk label assignment

### Browse & Search
- Grid view with adjustable thumbnail sizes
- List view option
- Quick filters sidebar
- Advanced search modal
- Saved searches/views

### Display Options
- Toggle metadata visibility
- Expand for full details
- Lightbox for full-size viewing
- Compare multiple images side-by-side

## API Endpoints

### Core Operations
- `POST /api/images/upload` - upload images
- `GET /api/images` - list/search images
- `GET /api/images/{id}` - get image details
- `PATCH /api/images/{id}` - update metadata
- `DELETE /api/images/{id}` - soft delete
- `POST /api/images/analyze` - trigger LLM analysis

### Search & Filter
- `POST /api/search/semantic` - vector similarity search
- `POST /api/search/hybrid` - combined search
- `GET /api/labels/suggest` - autocomplete labels

### Export
- `POST /api/export/slides` - create Google Slides presentation
- `POST /api/export/pdf` - generate PDF catalog
- `GET /api/export/metadata` - download metadata CSV/JSON

### Admin
- `GET /api/admin/stats` - usage statistics
- `POST /api/admin/reindex` - rebuild vector index

## Google Slides Integration
- OAuth authentication for user's Google account
- Template selection for slide layout
- Automatic slide generation from filtered image sets
- Metadata insertion: titles, descriptions, dates
- Customizable layouts: grid, one-per-slide, comparison views

## Security Considerations
- **Authentication**: JWT tokens, user roles (viewer, editor, admin)
- **File validation**: magic number checking, not just extension
- **Rate limiting**: prevent abuse of upload/API endpoints
- **CORS**: proper configuration for frontend
- **Image scanning**: malware/virus scanning on upload
- **Access control**: project-based permissions
- **Audit logging**: track all modifications

## Scalability & Performance
- **CDN**: CloudFront for image delivery
- **Caching**: Redis for frequent queries and metadata
- **Lazy loading**: infinite scroll for image grids
- **Database indexing**: optimize metadata queries
- **Background jobs**: async processing for uploads and analysis
- **Monitoring**: CloudWatch/Datadog for performance metrics

## Future Enhancements
- Mobile app (React Native)
- Collaborative annotations
- Version history for metadata changes
- AI-powered smart collections
- Integration with other export formats (PowerPoint, Keynote)
- OCR for text extraction from images
- 3D model support
- Video support with thumbnail extraction