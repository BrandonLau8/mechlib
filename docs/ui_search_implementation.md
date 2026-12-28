# Web UI Search & Management Implementation Plan

## Overview

Add a third tab to the existing office-local frontend for searching, viewing, updating, and deleting images from the mechlib system.

**Current Frontend:**
- Tab 1: Upload Images ✓
- Tab 2: Process Metadata ✓
- **Tab 3: Search & Manage Images** ← NEW

**Key Design Principle:** Frontend remains office-local (npm run dev), no cloud deployment needed.

## Cost Impact

### Current Infrastructure: ~$23/month
- EC2 (t3.small): ~$8/month
- S3 storage (100GB): ~$2.30/month
- S3 backups: ~$13/month
- Data transfer: ~$0.05/month

### With Search UI: ~$24-25/month (+$1-2/month = +4-8%)

**Why so cheap:**
- ✅ Frontend stays local (npm run dev) - **$0**
- ✅ Backend already running - **$0**
- ✅ Database queries included - **$0**
- ✅ S3 data transfer minimal (office team only) - **~$1-2/month**

**No additional infrastructure needed!**

## Architecture

```
Office Frontend (localhost:5173 - npm run dev)
├── Tab 1: Upload Images ✓ (existing)
├── Tab 2: Process Metadata ✓ (existing)
└── Tab 3: Search & Manage Images ← NEW
    ├── Search images (semantic search)
    ├── View gallery
    ├── Update metadata
    └── Delete images

    ↓ API calls to localhost:8000 or EC2:8000

FastAPI Backend (EC2:8000)
├── POST /upload ✓ (existing)
├── POST /process ✓ (existing)
├── GET /search ← NEW
├── PUT /images/{filename} ← NEW
└── DELETE /images/{filename} ← NEW

    ↓

PostgreSQL + pgvector (EC2)
S3 (mechlib-images)
```

## Web UI vs Claude MCP Search

### Web UI Search (What we're building)

**Direct database query through FastAPI:**

```typescript
User types: "threaded connector"
         ↓
FastAPI /search endpoint
         ↓
pgvector semantic search
         ↓
Returns 10 matching images
         ↓
Displays in React gallery
```

**Characteristics:**
- 🎯 **Literal search** - exactly what you type
- 🖼️ **Interactive gallery** - grid view, hover effects
- ✏️ **Management actions** - edit/delete buttons
- 🏢 **Office-only** - runs locally
- ⚡ **Fast & direct** - single API call
- 📊 **Structured UI** - consistent layout

**Best for:**
- Quick lookup and management
- Batch operations
- Editing metadata
- Deleting outdated parts

### Claude MCP Search (Existing)

**Natural language through AI layer:**

```
User: "Show me plastic threaded parts from Project Alpha"
         ↓
Claude interprets intent
         ↓
Calls MCP search_images tool
         ↓
pgvector semantic search (same database!)
         ↓
Claude generates HTML gallery
```

**Characteristics:**
- 🤖 **Intelligent interpretation** - understands context
- 💬 **Conversational** - can refine searches
- 🌍 **Remote access** - works anywhere
- 🔍 **Multi-step reasoning** - chains searches
- 📖 **Analysis** - explains and compares
- 🔒 **Read-only** - can't modify

**Best for:**
- Exploratory research
- Decision support
- Comparison analysis
- Remote access

### Use Both!

They complement each other:
- **Web UI**: CRUD operations (Create, Read, Update, Delete)
- **Claude MCP**: Intelligence layer (Search, Analyze, Recommend, Compare)

Both query the same pgvector database, different interfaces.

## Implementation Steps

### Step 1: Backend - Add Vector Store Methods

**File:** `backend/src/mechlib/vector_store.py`

Add search and delete methods:

```python
def search(self, query: str, k: int = 10, score_threshold: float = 0.5) -> list[dict]:
    """Search for similar images using semantic search

    Args:
        query: Natural language search query
        k: Number of results to return
        score_threshold: Maximum distance (0=identical, 2=opposite)
                        Lower = stricter filtering

    Returns:
        List of dicts with image metadata and presigned S3 URLs
    """
    results = self.vector_store.similarity_search_with_score(
        query=query,
        k=k
    )

    # Filter by score and format response
    formatted_results = []
    for doc, score in results:
        if score <= score_threshold:  # Lower score = better match
            result = {
                "filename": doc.metadata.get("filename"),
                "description": doc.metadata.get("description"),
                "brand": doc.metadata.get("brand"),
                "materials": doc.metadata.get("materials"),
                "mechanism": doc.metadata.get("mechanism"),
                "project": doc.metadata.get("project"),
                "person": doc.metadata.get("person"),
                "timestamp": doc.metadata.get("timestamp"),
                "s3_url": self._generate_presigned_url(doc.metadata.get("s3_url")),
                "score": float(score),
            }
            formatted_results.append(result)

    logger.info(f"Found {len(formatted_results)} results for query: {query}")
    return formatted_results


def delete_by_filename(self, filename: str) -> bool:
    """Delete embedding by filename from pgvector

    Args:
        filename: Name of file to delete

    Returns:
        True if deleted, False if failed
    """
    try:
        from sqlalchemy import text

        with self.engine.connect() as conn:
            result = conn.execute(
                text("""
                    DELETE FROM langchain_pg_embedding
                    WHERE cmetadata->>'filename' = :filename
                """),
                {"filename": filename}
            )
            conn.commit()

        deleted_count = result.rowcount
        logger.info(f"Deleted {deleted_count} rows for filename: {filename}")
        return deleted_count > 0

    except Exception as e:
        logger.error(f"Failed to delete {filename} from pgvector: {e}")
        return False


def _generate_presigned_url(self, s3_uri: str, expiration: int = 3600) -> str:
    """Generate presigned URL from S3 URI

    Args:
        s3_uri: S3 URI (s3://bucket/key)
        expiration: URL lifetime in seconds (default: 1 hour)

    Returns:
        Presigned HTTPS URL
    """
    # Extract bucket and key from s3://bucket/key
    import re
    match = re.match(r's3://([^/]+)/(.+)', s3_uri)
    if not match:
        logger.error(f"Invalid S3 URI: {s3_uri}")
        return s3_uri

    bucket, key = match.groups()

    try:
        url = self.s3_client.generate_presigned_url(
            'get_object',
            Params={'Bucket': bucket, 'Key': key},
            ExpiresIn=expiration
        )
        return url
    except Exception as e:
        logger.error(f"Failed to generate presigned URL: {e}")
        return s3_uri
```

**Note:** You'll need to add S3 client initialization to VectorStoreManager:

```python
# In __init__
import boto3
self.s3_client = boto3.client('s3', region_name=config.aws_region)
```

### Step 2: Backend - Add S3 Delete Method

**File:** `backend/src/mechlib/s3_store.py`

Add delete method:

```python
def delete_file(self, s3_key: str) -> bool:
    """Delete file from S3 bucket

    Args:
        s3_key: S3 object key (filename or path/filename)

    Returns:
        True if deleted, False if failed
    """
    try:
        self.s3_client.delete_object(
            Bucket=self.bucket_name,
            Key=s3_key
        )
        logger.info(f"Deleted from S3: s3://{self.bucket_name}/{s3_key}")
        return True

    except Exception as e:
        logger.error(f"Failed to delete from S3: {e}")
        return False
```

### Step 3: Backend - Add API Endpoints

**File:** `backend/src/api/main.py`

Add search, update, and delete endpoints:

```python
from src.mechlib.vector_store import VectorStoreManager
from src.mechlib.s3_store import S3_StoreManager
from src.mechlib.metadata_fetcher import Metadata
from src.mechlib.img_processor import ImageProcessor

# Initialize managers
vector_store = VectorStoreManager()
s3_store = S3_StoreManager()


@app.get("/search")
async def search_images(
    query: str,
    k: int = 10,
    score_threshold: float = 0.5
):
    """Search images using semantic search

    Args:
        query: Natural language search query
        k: Number of results to return (default: 10)
        score_threshold: Maximum distance threshold (default: 0.5)

    Returns:
        JSON with list of matching images and metadata

    Example:
        GET /search?query=threaded+connector&k=5&score_threshold=0.3
    """
    try:
        results = vector_store.search(
            query=query,
            k=k,
            score_threshold=score_threshold
        )

        return {
            "query": query,
            "count": len(results),
            "results": results
        }

    except Exception as e:
        logger.error(f"Search failed: {e}")
        raise HTTPException(status_code=500, detail=f"Search failed: {str(e)}")


@app.put("/images/{filename}")
async def update_image(filename: str, metadata: dict):
    """Update image metadata and re-embed

    Args:
        filename: Name of file to update
        metadata: Updated metadata fields (description, brand, materials, etc.)

    Returns:
        Success status

    Note:
        - Deletes old embedding and creates new one
        - Re-generates vector embedding with new metadata
        - S3 image file is NOT replaced (only metadata updated)
    """
    try:
        # 1. Validate metadata has required fields
        if "description" not in metadata or "person" not in metadata:
            raise HTTPException(
                status_code=400,
                detail="Missing required fields: description, person"
            )

        # 2. Delete old embedding from pgvector
        deleted = vector_store.delete_by_filename(filename)
        if not deleted:
            raise HTTPException(
                status_code=404,
                detail=f"Image not found: {filename}"
            )

        # 3. Create updated Metadata object
        metadata["filename"] = filename  # Ensure filename matches
        updated_metadata = Metadata.from_dict(metadata)

        # 4. Re-embed with new metadata
        documents = ImageProcessor.make_documents([updated_metadata])
        vector_store.add_documents(documents)

        logger.info(f"Updated metadata for {filename}")
        return {
            "status": "updated",
            "filename": filename,
            "metadata": metadata
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Update failed for {filename}: {e}")
        raise HTTPException(status_code=500, detail=f"Update failed: {str(e)}")


@app.delete("/images/{filename}")
async def delete_image(filename: str):
    """Delete image from S3 and pgvector

    Args:
        filename: Name of file to delete

    Returns:
        Success status

    Note:
        - Deletes from pgvector FIRST (safer - can rollback)
        - Then deletes from S3
        - If S3 delete fails, you'll have orphaned S3 file (can clean up later)
    """
    try:
        # 1. Delete from pgvector first
        success = vector_store.delete_by_filename(filename)
        if not success:
            raise HTTPException(
                status_code=404,
                detail=f"Image not found in database: {filename}"
            )

        # 2. Delete from S3
        # Note: S3 key might be just filename or include path
        # Try both common patterns
        s3_deleted = s3_store.delete_file(filename)
        if not s3_deleted:
            # Try alternate path (if images are in subdirectories)
            logger.warning(f"Could not delete from S3: {filename}")
            # Don't fail the request - pgvector deletion succeeded

        logger.info(f"Deleted {filename} from system")
        return {
            "status": "deleted",
            "filename": filename,
            "pgvector_deleted": True,
            "s3_deleted": s3_deleted
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Delete failed for {filename}: {e}")
        raise HTTPException(status_code=500, detail=f"Delete failed: {str(e)}")
```

### Step 4: Frontend - Add API Client Functions

**File:** `frontend/src/lib/api.ts`

Add search, update, delete API functions:

```typescript
export interface SearchResult {
  filename: string
  description: string
  brand?: string
  materials?: string[]
  mechanism?: string
  project?: string
  person: string
  timestamp?: string
  s3_url: string
  score: number
}

export interface SearchResponse {
  query: string
  count: number
  results: SearchResult[]
}

/**
 * Search for images using semantic search
 */
export async function searchImages(
  query: string,
  k: number = 10,
  scoreThreshold: number = 0.5
): Promise<SearchResponse> {
  const response = await api.get('/search', {
    params: { query, k, score_threshold: scoreThreshold }
  })
  return response.data
}

/**
 * Delete an image from S3 and pgvector
 */
export async function deleteImage(filename: string): Promise<void> {
  const response = await api.delete(`/images/${filename}`)
  return response.data
}

/**
 * Update image metadata and re-embed
 */
export async function updateImage(
  filename: string,
  metadata: Partial<Metadata>
): Promise<void> {
  const response = await api.put(`/images/${filename}`, metadata)
  return response.data
}
```

### Step 5: Frontend - Create Search Page Component

**File:** `frontend/src/components/SearchPage.tsx`

Create the search and management interface:

```typescript
import { useState } from 'react'
import { searchImages, deleteImage, updateImage } from '@/lib/api'
import type { SearchResult } from '@/lib/api'
import { ImageCard } from './ImageCard'
import { UpdateModal } from './UpdateModal'

export default function SearchPage() {
  const [query, setQuery] = useState('')
  const [results, setResults] = useState<SearchResult[]>([])
  const [loading, setLoading] = useState(false)
  const [selectedImage, setSelectedImage] = useState<SearchResult | null>(null)
  const [showUpdateModal, setShowUpdateModal] = useState(false)

  const handleSearch = async () => {
    if (!query.trim()) return

    setLoading(true)
    try {
      const data = await searchImages(query, 20, 0.5)
      setResults(data.results)
    } catch (error) {
      console.error('Search failed:', error)
      alert('Search failed. Check console for details.')
    } finally {
      setLoading(false)
    }
  }

  const handleDelete = async (filename: string) => {
    if (!confirm(`Delete ${filename}? This cannot be undone.`)) {
      return
    }

    try {
      await deleteImage(filename)
      // Remove from results
      setResults(results.filter(r => r.filename !== filename))
      alert(`Deleted ${filename}`)
    } catch (error) {
      console.error('Delete failed:', error)
      alert('Delete failed. Check console for details.')
    }
  }

  const handleEditClick = (result: SearchResult) => {
    setSelectedImage(result)
    setShowUpdateModal(true)
  }

  const handleUpdate = async (updatedMetadata: any) => {
    if (!selectedImage) return

    try {
      await updateImage(selectedImage.filename, updatedMetadata)

      // Refresh results
      await handleSearch()

      setShowUpdateModal(false)
      setSelectedImage(null)
      alert(`Updated ${selectedImage.filename}`)
    } catch (error) {
      console.error('Update failed:', error)
      alert('Update failed. Check console for details.')
    }
  }

  return (
    <div className="space-y-6">
      {/* Search Bar */}
      <div className="flex gap-2">
        <input
          type="text"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={(e) => e.key === 'Enter' && handleSearch()}
          placeholder="Search for images (e.g., 'threaded plastic connector')"
          className="flex-1 px-4 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500"
        />
        <button
          onClick={handleSearch}
          disabled={loading || !query.trim()}
          className="px-6 py-2 bg-blue-500 text-white rounded-lg hover:bg-blue-600 disabled:bg-gray-300 disabled:cursor-not-allowed"
        >
          {loading ? 'Searching...' : 'Search'}
        </button>
      </div>

      {/* Results Count */}
      {results.length > 0 && (
        <div className="text-sm text-gray-600">
          Found {results.length} result{results.length !== 1 ? 's' : ''} for "{query}"
        </div>
      )}

      {/* Results Gallery */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
        {results.map((result) => (
          <ImageCard
            key={result.filename}
            result={result}
            onDelete={handleDelete}
            onEdit={handleEditClick}
          />
        ))}
      </div>

      {/* No Results */}
      {!loading && results.length === 0 && query && (
        <div className="text-center py-12 text-gray-500">
          No results found for "{query}". Try a different search term.
        </div>
      )}

      {/* Update Modal */}
      {showUpdateModal && selectedImage && (
        <UpdateModal
          image={selectedImage}
          onClose={() => {
            setShowUpdateModal(false)
            setSelectedImage(null)
          }}
          onSave={handleUpdate}
        />
      )}
    </div>
  )
}
```

### Step 6: Frontend - Create Image Card Component

**File:** `frontend/src/components/ImageCard.tsx`

```typescript
import type { SearchResult } from '@/lib/api'

interface ImageCardProps {
  result: SearchResult
  onDelete: (filename: string) => void
  onEdit: (result: SearchResult) => void
}

export function ImageCard({ result, onDelete, onEdit }: ImageCardProps) {
  return (
    <div className="border border-gray-200 rounded-lg overflow-hidden shadow-sm hover:shadow-md transition-shadow">
      {/* Image */}
      <div className="relative h-48 bg-gray-100">
        <img
          src={result.s3_url}
          alt={result.description}
          className="w-full h-full object-cover"
          loading="lazy"
        />
        <div className="absolute top-2 right-2 bg-black bg-opacity-50 text-white text-xs px-2 py-1 rounded">
          Score: {result.score.toFixed(3)}
        </div>
      </div>

      {/* Content */}
      <div className="p-4 space-y-2">
        <h3 className="font-semibold text-gray-900 truncate" title={result.filename}>
          {result.filename}
        </h3>

        <p className="text-sm text-gray-600 line-clamp-2">
          {result.description}
        </p>

        {/* Metadata */}
        <div className="space-y-1 text-xs text-gray-500">
          {result.brand && (
            <div><span className="font-medium">Brand:</span> {result.brand}</div>
          )}
          {result.materials && result.materials.length > 0 && (
            <div><span className="font-medium">Materials:</span> {result.materials.join(', ')}</div>
          )}
          {result.mechanism && (
            <div><span className="font-medium">Mechanism:</span> {result.mechanism}</div>
          )}
          {result.project && (
            <div><span className="font-medium">Project:</span> {result.project}</div>
          )}
          <div><span className="font-medium">Added by:</span> {result.person}</div>
        </div>

        {/* Actions */}
        <div className="flex gap-2 pt-2">
          <button
            onClick={() => onEdit(result)}
            className="flex-1 px-3 py-1.5 bg-yellow-500 hover:bg-yellow-600 text-white rounded text-sm font-medium"
          >
            Edit
          </button>
          <button
            onClick={() => onDelete(result.filename)}
            className="flex-1 px-3 py-1.5 bg-red-500 hover:bg-red-600 text-white rounded text-sm font-medium"
          >
            Delete
          </button>
        </div>
      </div>
    </div>
  )
}
```

### Step 7: Frontend - Create Update Modal

**File:** `frontend/src/components/UpdateModal.tsx`

```typescript
import { useState } from 'react'
import type { SearchResult } from '@/lib/api'

interface UpdateModalProps {
  image: SearchResult
  onClose: () => void
  onSave: (metadata: any) => void
}

const MATERIALS = [
  'Plastic', 'Metal', 'Aluminum', 'Steel', 'Brass',
  'Rubber', 'Silicone', 'Wood', 'Glass', 'Carbon Fiber'
]

export function UpdateModal({ image, onClose, onSave }: UpdateModalProps) {
  const [description, setDescription] = useState(image.description)
  const [brand, setBrand] = useState(image.brand || '')
  const [materials, setMaterials] = useState<string[]>(image.materials || [])
  const [mechanism, setMechanism] = useState(image.mechanism || '')
  const [project, setProject] = useState(image.project || '')

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault()

    onSave({
      description,
      brand: brand || undefined,
      materials: materials.length > 0 ? materials : undefined,
      mechanism: mechanism || undefined,
      project: project || undefined,
      person: image.person, // Keep original person
    })
  }

  const toggleMaterial = (material: string) => {
    if (materials.includes(material)) {
      setMaterials(materials.filter(m => m !== material))
    } else {
      setMaterials([...materials, material])
    }
  }

  return (
    <div className="fixed inset-0 bg-black bg-opacity-50 flex items-center justify-center p-4 z-50">
      <div className="bg-white rounded-lg max-w-2xl w-full max-h-[90vh] overflow-y-auto">
        <div className="p-6">
          <h2 className="text-2xl font-bold mb-4">Update Image Metadata</h2>
          <p className="text-sm text-gray-600 mb-4">Editing: {image.filename}</p>

          <form onSubmit={handleSubmit} className="space-y-4">
            {/* Description */}
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1">
                Description *
              </label>
              <textarea
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                required
                rows={3}
                className="w-full px-3 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500"
              />
            </div>

            {/* Brand */}
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1">
                Brand
              </label>
              <input
                type="text"
                value={brand}
                onChange={(e) => setBrand(e.target.value)}
                className="w-full px-3 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500"
              />
            </div>

            {/* Materials */}
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-2">
                Materials
              </label>
              <div className="grid grid-cols-3 gap-2">
                {MATERIALS.map((material) => (
                  <label key={material} className="flex items-center space-x-2">
                    <input
                      type="checkbox"
                      checked={materials.includes(material)}
                      onChange={() => toggleMaterial(material)}
                      className="rounded border-gray-300"
                    />
                    <span className="text-sm">{material}</span>
                  </label>
                ))}
              </div>
            </div>

            {/* Mechanism */}
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1">
                Mechanism
              </label>
              <input
                type="text"
                value={mechanism}
                onChange={(e) => setMechanism(e.target.value)}
                placeholder="e.g., threaded, snap-fit, bayonet"
                className="w-full px-3 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500"
              />
            </div>

            {/* Project */}
            <div>
              <label className="block text-sm font-medium text-gray-700 mb-1">
                Project
              </label>
              <input
                type="text"
                value={project}
                onChange={(e) => setProject(e.target.value)}
                className="w-full px-3 py-2 border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500"
              />
            </div>

            {/* Actions */}
            <div className="flex gap-3 pt-4">
              <button
                type="button"
                onClick={onClose}
                className="flex-1 px-4 py-2 border border-gray-300 rounded-lg hover:bg-gray-50"
              >
                Cancel
              </button>
              <button
                type="submit"
                className="flex-1 px-4 py-2 bg-blue-500 text-white rounded-lg hover:bg-blue-600"
              >
                Save Changes
              </button>
            </div>
          </form>
        </div>
      </div>
    </div>
  )
}
```

### Step 8: Frontend - Update App.tsx

**File:** `frontend/src/App.tsx`

Add the third tab:

```typescript
import { useState } from 'react'
import ImageUploader from './components/ImageUploader'
import MetadataForm from './components/MetadataForm'
import SearchPage from './components/SearchPage'

function App() {
  const [activeTab, setActiveTab] = useState<'upload' | 'process' | 'search'>('upload')

  return (
    <div className="min-h-screen bg-gray-50">
      <div className="container mx-auto p-6">
        <header className="mb-8">
          <h1 className="text-4xl font-bold text-gray-900 mb-2">
            Mechlib Image Manager
          </h1>
          <p className="text-gray-600">
            Upload, process, and manage mechanical parts images
          </p>
        </header>

        {/* Tabs */}
        <div className="mb-6">
          <div className="border-b border-gray-200">
            <nav className="-mb-px flex space-x-8">
              <button
                onClick={() => setActiveTab('upload')}
                className={`
                  py-4 px-1 border-b-2 font-medium text-sm
                  ${activeTab === 'upload'
                    ? 'border-blue-500 text-blue-600'
                    : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                  }
                `}
              >
                Upload Images
              </button>
              <button
                onClick={() => setActiveTab('process')}
                className={`
                  py-4 px-1 border-b-2 font-medium text-sm
                  ${activeTab === 'process'
                    ? 'border-blue-500 text-blue-600'
                    : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                  }
                `}
              >
                Process Metadata
              </button>
              <button
                onClick={() => setActiveTab('search')}
                className={`
                  py-4 px-1 border-b-2 font-medium text-sm
                  ${activeTab === 'search'
                    ? 'border-blue-500 text-blue-600'
                    : 'border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300'
                  }
                `}
              >
                Search & Manage
              </button>
            </nav>
          </div>
        </div>

        {/* Tab Content */}
        <div className="bg-white rounded-lg shadow p-6">
          {activeTab === 'upload' && <ImageUploader />}
          {activeTab === 'process' && <MetadataForm />}
          {activeTab === 'search' && <SearchPage />}
        </div>
      </div>
    </div>
  )
}

export default App
```

## Testing Plan

### Backend Testing

1. **Test Search Endpoint:**
```bash
# Start Docker Compose
cd docker
docker compose up -d

# Test search
curl "http://localhost:8000/search?query=plastic&k=5&score_threshold=0.5"
```

2. **Test Update Endpoint:**
```bash
curl -X PUT "http://localhost:8000/images/test.jpg" \
  -H "Content-Type: application/json" \
  -d '{
    "description": "Updated description",
    "brand": "NewBrand",
    "person": "testuser"
  }'
```

3. **Test Delete Endpoint:**
```bash
curl -X DELETE "http://localhost:8000/images/test.jpg"
```

### Frontend Testing

1. **Start Frontend:**
```bash
cd frontend
npm run dev
# Access at http://localhost:5173
```

2. **Test Search Tab:**
- Click "Search & Manage" tab
- Enter query: "plastic connector"
- Click Search button
- Verify results display

3. **Test Edit:**
- Click Edit button on any result
- Modify description
- Click Save
- Verify update succeeds

4. **Test Delete:**
- Click Delete button
- Confirm deletion
- Verify image removed from results

### Integration Testing

1. Upload image via Tab 1
2. Process metadata via Tab 2
3. Search for it via Tab 3
4. Update metadata
5. Delete image
6. Verify removed from search

## Deployment

### Development (Local)

```bash
# Backend
cd docker
docker compose up -d

# Frontend
cd frontend
npm run dev
```

Access at: `http://localhost:5173`

### Production (Office)

Frontend stays local, just access EC2 backend:

```bash
# Update .env.local
echo "VITE_API_BASE_URL=http://YOUR_EC2_IP:8000" > frontend/.env.local

# Run frontend
npm run dev

# Access from any computer on office network
# http://YOUR_COMPUTER_IP:5173
```

## Security Considerations

1. **Frontend Access:**
   - Office network only (no internet access)
   - No authentication needed (network = access control)

2. **Backend Access:**
   - EC2 security group restricts to office IP
   - CORS configured for office IP only

3. **Delete Operations:**
   - Require confirmation in UI
   - Two-phase deletion (pgvector first, S3 second)
   - Logged for audit trail

4. **Update Operations:**
   - Preserve original person field (audit)
   - Re-embed automatically (consistency)

## Future Enhancements

### Phase 2 (Optional)
- [ ] Bulk operations (delete multiple)
- [ ] Advanced filters (by brand, material, date)
- [ ] Sort options (by score, date, name)
- [ ] Pagination for large result sets
- [ ] Image upload in same tab as metadata edit

### Phase 3 (Optional)
- [ ] Replace image file (not just metadata)
- [ ] Version history
- [ ] Soft delete (flag as deleted vs hard delete)
- [ ] Export search results to CSV

## Questions & Answers

**Q: Can we search from anywhere?**
A: No, the Web UI is office-only. Use Claude MCP for remote search.

**Q: What happens if S3 delete fails but pgvector succeeds?**
A: You'll have an orphaned S3 file. Document cleanup script for this.

**Q: Can we replace the image file itself?**
A: Not in Phase 1. Delete old + upload new as workaround.

**Q: How is this different from Claude MCP search?**
A: Web UI = management (CRUD). Claude MCP = intelligence (analysis).

**Q: What about versioning?**
A: Not in Phase 1. Add UUID and version fields in Phase 2.

## Summary

This implementation adds search/manage capabilities to the existing office-local frontend with:
- ✅ ~$1-2/month additional cost
- ✅ No new infrastructure
- ✅ Semantic search like Claude MCP
- ✅ Full CRUD operations (Create, Read, Update, Delete)
- ✅ Complementary to Claude MCP (different use cases)

**Total effort:** ~4-6 hours implementation + 2 hours testing

Ready to start implementing!
