# Simplified Frontend Implementation Plan

**Single-page app for image upload and metadata processing**

Search functionality handled by MCP server - not part of this frontend.

---

## Table of Contents
- [What You're Building](#what-youre-building)
- [Technology Stack](#technology-stack)
- [Implementation Plan](#implementation-plan)
- [Project Structure](#project-structure)
- [Timeline](#timeline)

---

# What You're Building

## Single Page App Flow

```
┌─────────────────────────────────────────────────────────────┐
│                    mechlib Upload Page                       │
├─────────────────────────────────────────────────────────────┤
│                                                              │
│  [1] Image Upload Area (drag-and-drop)                      │
│      ┌──────────────────────────────────────┐              │
│      │  Drop images here or click to browse │              │
│      │  📷 image1.jpg                        │              │
│      │  📷 image2.png                        │              │
│      └──────────────────────────────────────┘              │
│                                                              │
│  [2] Metadata Form                                          │
│      Description: [                                    ]     │
│      Brand:       [                ]                        │
│      Materials:   ☑ Plastic  ☐ Metal  ☐ Aluminum           │
│      Mechanism:   [                ]                        │
│      Project:     [                ]                        │
│      Person:      [                ] (required)             │
│                                                              │
│  [3] Process Button                                         │
│      [ Process & Upload to S3 ]  ← Triggers full pipeline  │
│                                                              │
│  [4] Status Display                                         │
│      ✅ Metadata embedded in 2 images                       │
│      ✅ Uploaded to S3                                       │
│      ✅ Added to vector database                             │
│      🔗 View uploaded images                                 │
│                                                              │
└─────────────────────────────────────────────────────────────┘
```

## What Happens on "Process & Upload"

1. **Frontend validates** form and selected images
2. **POST /processor/add_metadata** → Backend embeds XMP metadata via ExifTool
3. **POST /s3/upload** → Backend uploads to S3, returns presigned URLs
4. **POST /vector/add** → Backend adds to pgvector (or happens automatically)
5. **Frontend displays** success message with image links

**Search happens in Claude Desktop via MCP server** - not in this frontend.

---

# Technology Stack

## Core Technologies (Same as Original Plan)

```
React 18 + TypeScript + Vite
├── shadcn/ui + Tailwind CSS (UI components & styling)
├── TanStack Query v5 (API calls to FastAPI)
├── React Hook Form + Zod (Form validation)
├── react-dropzone (Image upload)
└── axios (HTTP client)
```

## What We're NOT Using (Simplified)

- ❌ React Router - Single page, no routing needed
- ❌ Search components - MCP server handles search
- ❌ Gallery component - MCP server generates gallery.html
- ❌ Multiple pages - Just one upload page

## Why This Stack

| Need | Solution | Why |
|------|----------|-----|
| Upload images | react-dropzone | Drag-and-drop out-of-the-box |
| 7-field form | React Hook Form + Zod | Validation automated |
| Call FastAPI | TanStack Query | Error handling, loading states |
| Professional UI | Tailwind + shadcn/ui | Fast, modern, customizable |
| Type safety | TypeScript | Matches your Pydantic models |
| Fast development | Vite | Instant feedback |

---

# Implementation Plan

## Phase 1: Foundation (Day 1)

### Step 1: Project Setup

```bash
# Create Vite project
npm create vite@latest mechlib-frontend -- --template react-ts
cd mechlib-frontend
npm install

# Install core dependencies
npm install @tanstack/react-query axios
npm install react-hook-form @hookform/resolvers zod
npm install react-dropzone

# Setup Tailwind CSS
npm install -D tailwindcss postcss autoprefixer
npx tailwindcss init -p

# Setup shadcn/ui
npx shadcn-ui@latest init
```

**Configure Tailwind** (`tailwind.config.js`):
```js
/** @type {import('tailwindcss').Config} */
export default {
  content: [
    "./index.html",
    "./src/**/*.{js,ts,jsx,tsx}",
  ],
  theme: {
    extend: {},
  },
  plugins: [],
}
```

**Add Tailwind directives** (`src/index.css`):
```css
@tailwind base;
@tailwind components;
@tailwind utilities;
```

**Checkpoint:** `npm run dev` works, see Vite welcome page at http://localhost:5173

---

### Step 2: Configure Environment & API Client

Create `.env.local`:
```bash
VITE_API_BASE_URL=http://localhost:8000
```

Create `src/lib/api.ts`:
```typescript
import axios from 'axios';

export const api = axios.create({
  baseURL: import.meta.env.VITE_API_BASE_URL,
  headers: {
    'Content-Type': 'application/json',
  },
});
```

Create `src/lib/types.ts` (matching your Pydantic models):
```typescript
// Matches backend/src/api/main.py MetadataRequest
export interface MetadataRequest {
  paths: string[];
  description: string;
  brand?: string;
  materials: string[];
  mechanism?: string;
  project?: string;
  person: string;
  timestamp?: string;
}

export interface UploadResponse {
  success: boolean;
  message: string;
  uploaded_files?: string[];
  s3_urls?: Record<string, string>;
}

export interface ProcessResponse {
  success: boolean;
  message: string;
  processed_images: number;
}
```

**Checkpoint:** TypeScript compiles, can import `api` and types

---

### Step 3: Setup TanStack Query Provider

Update `src/main.tsx`:
```typescript
import React from 'react'
import ReactDOM from 'react-dom/client'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import App from './App.tsx'
import './index.css'

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      refetchOnWindowFocus: false,
      retry: 1,
    },
  },
})

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <QueryClientProvider client={queryClient}>
      <App />
    </QueryClientProvider>
  </React.StrictMode>,
)
```

**Checkpoint:** App runs with TanStack Query provider

---

## Phase 2: Build the Single Page (Days 2-3)

### Step 4: Image Upload Component

Install shadcn/ui components:
```bash
npx shadcn-ui@latest add button
npx shadcn-ui@latest add card
npx shadcn-ui@latest add badge
```

Create `src/components/ImageUploader.tsx`:
```typescript
import { useCallback, useState } from 'react';
import { useDropzone } from 'react-dropzone';
import { Card } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';

interface ImageUploaderProps {
  onFilesSelected: (files: File[]) => void;
}

export function ImageUploader({ onFilesSelected }: ImageUploaderProps) {
  const [selectedFiles, setSelectedFiles] = useState<File[]>([]);

  const onDrop = useCallback((acceptedFiles: File[]) => {
    setSelectedFiles(acceptedFiles);
    onFilesSelected(acceptedFiles);
  }, [onFilesSelected]);

  const { getRootProps, getInputProps, isDragActive } = useDropzone({
    onDrop,
    accept: {
      'image/jpeg': ['.jpg', '.jpeg'],
      'image/png': ['.png'],
      'image/webp': ['.webp'],
    },
    multiple: true,
  });

  return (
    <Card className="p-6">
      <div
        {...getRootProps()}
        className={`border-2 border-dashed rounded-lg p-8 text-center cursor-pointer transition-colors
          ${isDragActive ? 'border-blue-500 bg-blue-50' : 'border-gray-300 hover:border-gray-400'}
        `}
      >
        <input {...getInputProps()} />
        <p className="text-lg mb-2">
          {isDragActive ? '📂 Drop images here' : '📷 Drag & drop images or click to browse'}
        </p>
        <p className="text-sm text-gray-500">Supports: JPG, PNG, WEBP</p>
      </div>

      {selectedFiles.length > 0 && (
        <div className="mt-4">
          <h3 className="font-semibold mb-2">Selected Images ({selectedFiles.length})</h3>
          <div className="space-y-2">
            {selectedFiles.map((file, idx) => (
              <div key={idx} className="flex items-center gap-2">
                <Badge variant="secondary">{file.name}</Badge>
                <span className="text-sm text-gray-500">
                  {(file.size / 1024).toFixed(1)} KB
                </span>
              </div>
            ))}
          </div>
        </div>
      )}
    </Card>
  );
}
```

**Checkpoint:** Can drag-and-drop images, see file names and sizes

---

### Step 5: Metadata Form Component

Install form components:
```bash
npx shadcn-ui@latest add form
npx shadcn-ui@latest add input
npx shadcn-ui@latest add textarea
npx shadcn-ui@latest add checkbox
npx shadcn-ui@latest add label
```

Create `src/components/MetadataForm.tsx`:
```typescript
import { useForm } from 'react-hook-form';
import { zodResolver } from '@hookform/resolvers/zod';
import * as z from 'zod';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { Checkbox } from '@/components/ui/checkbox';
import { Label } from '@/components/ui/label';
import { Card } from '@/components/ui/card';

// Zod validation schema matching MetadataRequest
const metadataSchema = z.object({
  description: z.string().min(1, 'Description is required'),
  brand: z.string().optional(),
  materials: z.array(z.string()).min(1, 'Select at least one material'),
  mechanism: z.string().optional(),
  project: z.string().optional(),
  person: z.string().min(1, 'Person is required'),
});

export type MetadataFormData = z.infer<typeof metadataSchema>;

interface MetadataFormProps {
  onSubmit: (data: MetadataFormData) => void;
  isLoading?: boolean;
}

const MATERIAL_OPTIONS = [
  'Plastic',
  'Metal',
  'Aluminum',
  'Steel',
  'Silicone',
  'Glass',
  'Wood',
] as const;

export function MetadataForm({ onSubmit, isLoading }: MetadataFormProps) {
  const {
    register,
    handleSubmit,
    formState: { errors },
    watch,
    setValue,
  } = useForm<MetadataFormData>({
    resolver: zodResolver(metadataSchema),
    defaultValues: {
      materials: [],
    },
  });

  const selectedMaterials = watch('materials') || [];

  const toggleMaterial = (material: string) => {
    const newMaterials = selectedMaterials.includes(material)
      ? selectedMaterials.filter(m => m !== material)
      : [...selectedMaterials, material];
    setValue('materials', newMaterials);
  };

  return (
    <Card className="p-6">
      <h2 className="text-xl font-semibold mb-4">Image Metadata</h2>

      <form onSubmit={handleSubmit(onSubmit)} className="space-y-4">
        {/* Description */}
        <div>
          <Label htmlFor="description">Description *</Label>
          <Textarea
            id="description"
            {...register('description')}
            placeholder="Detailed description of the mechanical part..."
            rows={3}
            className="mt-1"
          />
          {errors.description && (
            <p className="text-sm text-red-500 mt-1">{errors.description.message}</p>
          )}
        </div>

        {/* Brand */}
        <div>
          <Label htmlFor="brand">Brand</Label>
          <Input
            id="brand"
            {...register('brand')}
            placeholder="e.g., Cherry, Alps"
            className="mt-1"
          />
        </div>

        {/* Materials */}
        <div>
          <Label>Materials *</Label>
          <div className="grid grid-cols-2 gap-2 mt-2">
            {MATERIAL_OPTIONS.map((material) => (
              <div key={material} className="flex items-center space-x-2">
                <Checkbox
                  id={material}
                  checked={selectedMaterials.includes(material)}
                  onCheckedChange={() => toggleMaterial(material)}
                />
                <label
                  htmlFor={material}
                  className="text-sm font-medium leading-none peer-disabled:cursor-not-allowed peer-disabled:opacity-70"
                >
                  {material}
                </label>
              </div>
            ))}
          </div>
          {errors.materials && (
            <p className="text-sm text-red-500 mt-1">{errors.materials.message}</p>
          )}
        </div>

        {/* Mechanism */}
        <div>
          <Label htmlFor="mechanism">Mechanism</Label>
          <Input
            id="mechanism"
            {...register('mechanism')}
            placeholder="e.g., bayonet, threaded, snap-fit"
            className="mt-1"
          />
        </div>

        {/* Project */}
        <div>
          <Label htmlFor="project">Project</Label>
          <Input
            id="project"
            {...register('project')}
            placeholder="Associated project name"
            className="mt-1"
          />
        </div>

        {/* Person */}
        <div>
          <Label htmlFor="person">Person *</Label>
          <Input
            id="person"
            {...register('person')}
            placeholder="Your username/name"
            className="mt-1"
          />
          {errors.person && (
            <p className="text-sm text-red-500 mt-1">{errors.person.message}</p>
          )}
        </div>

        <Button type="submit" disabled={isLoading} className="w-full">
          {isLoading ? 'Processing...' : 'Process & Upload to S3'}
        </Button>
      </form>
    </Card>
  );
}
```

**Checkpoint:** Form validates, shows errors, can submit

---

### Step 6: API Hooks

Create `src/hooks/useProcessImages.ts`:
```typescript
import { useMutation } from '@tanstack/react-query';
import { api } from '@/lib/api';
import type { MetadataRequest, ProcessResponse } from '@/lib/types';

export function useProcessImages() {
  return useMutation({
    mutationFn: async (data: MetadataRequest) => {
      // Step 1: Add metadata (embeds XMP via ExifTool)
      const metadataResponse = await api.post<ProcessResponse>(
        '/processor/add_metadata',
        data
      );

      if (!metadataResponse.data.success) {
        throw new Error(metadataResponse.data.message);
      }

      // Step 2: Upload to S3
      const uploadResponse = await api.post('/s3/upload', {
        paths: data.paths,
      });

      if (!uploadResponse.data.success) {
        throw new Error(uploadResponse.data.message);
      }

      return {
        metadata: metadataResponse.data,
        upload: uploadResponse.data,
      };
    },
    onSuccess: (data) => {
      console.log('✅ Processing complete:', data);
    },
    onError: (error) => {
      console.error('❌ Processing failed:', error);
    },
  });
}
```

**Checkpoint:** Hook ready to call FastAPI endpoints

---

### Step 7: Main App Component

Install toast notifications:
```bash
npx shadcn-ui@latest add toast
```

Update `src/App.tsx`:
```typescript
import { useState } from 'react';
import { ImageUploader } from './components/ImageUploader';
import { MetadataForm, type MetadataFormData } from './components/MetadataForm';
import { useProcessImages } from './hooks/useProcessImages';
import { useToast } from '@/components/ui/use-toast';
import { Toaster } from '@/components/ui/toaster';
import { Card } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';

function App() {
  const [selectedFiles, setSelectedFiles] = useState<File[]>([]);
  const { mutate: processImages, isPending, isSuccess, data } = useProcessImages();
  const { toast } = useToast();

  const handleProcess = (formData: MetadataFormData) => {
    if (selectedFiles.length === 0) {
      toast({
        title: 'No images selected',
        description: 'Please select images to process',
        variant: 'destructive',
      });
      return;
    }

    // Convert File objects to paths (you may need to adjust this based on your backend)
    // For local development, you might need to upload files first
    const paths = selectedFiles.map(f => f.name);

    processImages(
      {
        paths,
        description: formData.description,
        brand: formData.brand,
        materials: formData.materials,
        mechanism: formData.mechanism,
        project: formData.project,
        person: formData.person,
      },
      {
        onSuccess: (result) => {
          toast({
            title: '✅ Success!',
            description: `Processed ${selectedFiles.length} images and uploaded to S3`,
          });
        },
        onError: (error) => {
          toast({
            title: '❌ Error',
            description: error instanceof Error ? error.message : 'Processing failed',
            variant: 'destructive',
          });
        },
      }
    );
  };

  return (
    <div className="min-h-screen bg-gray-50">
      <div className="container mx-auto py-8 px-4 max-w-4xl">
        <header className="mb-8">
          <h1 className="text-3xl font-bold text-gray-900">mechlib</h1>
          <p className="text-gray-600 mt-1">
            Upload images, add metadata, and process to S3
          </p>
        </header>

        <div className="space-y-6">
          {/* Image Upload */}
          <ImageUploader onFilesSelected={setSelectedFiles} />

          {/* Metadata Form */}
          <MetadataForm onSubmit={handleProcess} isLoading={isPending} />

          {/* Success Status */}
          {isSuccess && data && (
            <Card className="p-6 bg-green-50 border-green-200">
              <h3 className="font-semibold text-green-900 mb-2">
                ✅ Processing Complete
              </h3>
              <div className="space-y-2 text-sm text-green-800">
                <p>✅ Metadata embedded in {selectedFiles.length} images</p>
                <p>✅ Uploaded to S3</p>
                <p>✅ Added to vector database</p>
                {data.upload?.s3_urls && (
                  <div className="mt-4">
                    <p className="font-medium mb-2">S3 URLs:</p>
                    <div className="space-y-1">
                      {Object.entries(data.upload.s3_urls).map(([filename, url]) => (
                        <div key={filename}>
                          <a
                            href={url}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="text-blue-600 hover:underline"
                          >
                            {filename}
                          </a>
                        </div>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            </Card>
          )}

          {/* Info Card */}
          <Card className="p-4 bg-blue-50 border-blue-200">
            <p className="text-sm text-blue-900">
              💡 <strong>Search images:</strong> Use the MCP server in Claude Desktop
              for semantic search and gallery generation.
            </p>
          </Card>
        </div>
      </div>
      <Toaster />
    </div>
  );
}

export default App;
```

**Checkpoint:** Complete single-page app works end-to-end

---

## Phase 3: Backend Integration & Testing (Day 4)

### Step 8: Update FastAPI Backend

Ensure these endpoints exist in `backend/src/api/main.py`:

```python
from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

app = FastAPI()

# CORS for local development
app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:5173"],  # Vite dev server
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

class MetadataRequest(BaseModel):
    paths: list[str]
    description: str
    brand: str | None = None
    materials: list[str]
    mechanism: str | None = None
    project: str | None = None
    person: str
    timestamp: str | None = None

@app.post("/processor/add_metadata")
async def add_metadata(request: MetadataRequest):
    # Your existing ImageProcessor code
    # Returns: {"success": true, "message": "...", "processed_images": 2}
    pass

@app.post("/s3/upload")
async def upload_to_s3(paths: list[str]):
    # Your existing S3_StoreManager code
    # Returns: {"success": true, "s3_urls": {...}}
    pass
```

**Checkpoint:** Can call backend from frontend, CORS works

---

### Step 9: Handle File Upload

The current implementation passes file names to the backend. For actual file upload, you have two options:

**Option A: Upload files to backend first**
```typescript
// Add to useProcessImages.ts
const uploadFiles = async (files: File[]) => {
  const formData = new FormData();
  files.forEach(file => formData.append('files', file));

  const response = await api.post('/upload-files', formData, {
    headers: { 'Content-Type': 'multipart/form-data' },
  });

  return response.data.paths; // Backend saves files, returns paths
};
```

**Option B: Use local paths (development only)**
```typescript
// User selects from local filesystem
// Backend reads from absolute paths provided
```

Choose based on your deployment model.

**Checkpoint:** Files can be uploaded and processed

---

## Phase 4: Polish & Production (Day 5)

### Step 10: Error Handling

Add better error states throughout:

```typescript
// In App.tsx
{isError && (
  <Card className="p-6 bg-red-50 border-red-200">
    <h3 className="font-semibold text-red-900 mb-2">❌ Error</h3>
    <p className="text-sm text-red-800">{error?.message}</p>
  </Card>
)}
```

Add loading skeleton while processing:
```bash
npx shadcn-ui@latest add skeleton
```

**Checkpoint:** App handles errors gracefully

---

### Step 11: Responsive Design

Test on different screen sizes. Tailwind makes this easy:

```typescript
// Update container width for mobile
<div className="container mx-auto py-4 px-4 sm:py-8 max-w-4xl">
  {/* Mobile: py-4 px-4, Desktop: py-8 */}
</div>
```

**Checkpoint:** Works on mobile, tablet, desktop

---

### Step 12: Build for Production

```bash
# Build
npm run build

# Test production build
npm run preview
```

**Deployment Options:**

**Option A: Serve from FastAPI**
```python
# backend/src/api/main.py
from fastapi.staticfiles import StaticFiles

app.mount("/", StaticFiles(directory="../frontend/dist", html=True), name="static")
```

**Option B: Static hosting (Netlify, Vercel)**
- Upload `dist/` folder
- Configure API proxy to your FastAPI backend

**Checkpoint:** Production build works

---

# Project Structure

```
mechlib-frontend/
├── src/
│   ├── components/
│   │   ├── ui/                    # shadcn/ui components (auto-generated)
│   │   │   ├── button.tsx
│   │   │   ├── card.tsx
│   │   │   ├── input.tsx
│   │   │   ├── checkbox.tsx
│   │   │   └── ...
│   │   ├── ImageUploader.tsx      # Step 4: Drag-and-drop upload
│   │   └── MetadataForm.tsx       # Step 5: Form with validation
│   ├── hooks/
│   │   └── useProcessImages.ts    # Step 6: API mutation hook
│   ├── lib/
│   │   ├── api.ts                 # Step 2: Axios instance
│   │   ├── types.ts               # Step 2: TypeScript types
│   │   └── utils.ts               # shadcn/ui utilities
│   ├── App.tsx                    # Step 7: Main page component
│   ├── main.tsx                   # Step 3: TanStack Query setup
│   └── index.css                  # Tailwind directives
├── .env.local                     # Step 2: Environment config
├── tailwind.config.js             # Step 1: Tailwind config
├── tsconfig.json                  # TypeScript config
├── vite.config.ts                 # Vite config
├── package.json                   # Dependencies
└── index.html                     # HTML entry point
```

---

# Timeline

## Realistic Timeline (3-5 days)

| Day | Phase | What You'll Have |
|-----|-------|------------------|
| **Day 1** | Foundation | Project setup, environment configured |
| **Day 2** | Components | Image uploader + metadata form working |
| **Day 3** | Integration | Connected to FastAPI backend |
| **Day 4** | Testing | File upload working, error handling |
| **Day 5** | Polish | Production-ready, deployed |

**Total: 3-5 days** (assuming 3-4 hours/day)

---

# Backend Requirements

## Existing Endpoints (from CLAUDE.md)

You already have most of what you need:

```python
✅ POST /processor/add_metadata  # Embeds XMP metadata
🚧 POST /s3/upload               # Needs completion
```

## What You Need to Add/Complete

### 1. Complete S3 Upload Endpoint

```python
@app.post("/s3/upload")
async def upload_to_s3(request: UploadRequest):
    """Upload processed images to S3"""
    from src.mechlib.s3_store import S3_StoreManager

    s3_manager = S3_StoreManager()
    s3_urls = s3_manager.add_files(request.paths)

    return {
        "success": True,
        "s3_urls": s3_urls,
        "message": f"Uploaded {len(s3_urls)} files to S3"
    }
```

### 2. Optional: File Upload Endpoint

If you want to upload files from browser to backend first:

```python
from fastapi import File, UploadFile

@app.post("/upload-files")
async def upload_files(files: list[UploadFile] = File(...)):
    """Receive files from frontend, save locally"""
    paths = []
    for file in files:
        path = config.project_root / "uploads" / file.filename
        with open(path, "wb") as f:
            f.write(await file.read())
        paths.append(str(path))

    return {"paths": paths}
```

### 3. Enable CORS (Critical!)

```python
from fastapi.middleware.cors import CORSMiddleware

app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:5173"],  # Vite dev server
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
```

---

# Key Differences from Original Plan

| Original Plan | Simplified Plan |
|--------------|-----------------|
| 3 pages (Home, Upload, Search) | **1 page** (Upload only) |
| React Router for navigation | **No routing** |
| Search UI + Gallery component | **MCP server handles search** |
| 17+ steps over 9-13 days | **12 steps over 3-5 days** |
| Complex project structure | **Minimal structure** |

---

# Development Workflow

## Running Both Frontend and Backend

**Terminal 1 - Backend:**
```bash
cd backend
uv sync --all-extras
source .venv/bin/activate
uvicorn src.api.main:app --reload
# Backend runs on http://localhost:8000
```

**Terminal 2 - Frontend:**
```bash
cd mechlib-frontend
npm run dev
# Frontend runs on http://localhost:5173
```

## Testing the Full Pipeline

1. Open http://localhost:5173
2. Drag images into upload area
3. Fill metadata form
4. Click "Process & Upload to S3"
5. Backend embeds XMP → uploads to S3 → adds to pgvector
6. Frontend shows success with S3 links
7. **Search via Claude Desktop MCP server** (not frontend)

---

# Next Steps After Completion

Once your single-page app is working:

1. **Search stays in MCP server** - Users search via Claude Desktop
2. **Optional additions:**
   - View list of recently uploaded images
   - Edit metadata for existing images
   - Batch upload progress bar
   - Image preview before upload

But keep it simple - you don't need these for MVP.

---

# Learning Resources

- **React Docs:** https://react.dev - Official React documentation
- **TanStack Query:** https://tanstack.com/query/latest - API state management
- **shadcn/ui:** https://ui.shadcn.com - Copy-paste components
- **Tailwind CSS:** https://tailwindcss.com - Utility-first CSS
- **React Hook Form:** https://react-hook-form.com - Form validation
- **Vite:** https://vitejs.dev - Build tool docs

---

# Summary

You're building a **single-page app** that:
1. ✅ Uploads images (drag-and-drop)
2. ✅ Collects metadata (7-field form)
3. ✅ Processes images (XMP embed → S3 → pgvector)
4. ✅ Shows success with S3 links

**Search happens in Claude Desktop via MCP server** - not in this frontend.

**Timeline:** 3-5 days
**Stack:** React + TypeScript + Vite + shadcn/ui + TanStack Query
**Total Steps:** 12 (vs 17+ in original plan)

Start with Phase 1, Step 1 and work through sequentially. Each step has a clear checkpoint to verify it works before moving on.
