# Typical React Frontend Structure
## (What Most React Developers Would Build)

This is the **standard React pattern** without OOP service classes.

---

## Directory Structure

```
frontend/
├── src/
│   ├── lib/
│   │   ├── api.ts              # Axios instance + API functions
│   │   ├── types.ts            # TypeScript interfaces (not classes)
│   │   ├── config.ts           # Constants/config (not singleton)
│   │   └── utils.ts            # Helper functions
│   ├── hooks/
│   │   └── useProcessing.ts    # All processing logic
│   ├── components/
│   │   ├── ui/                 # shadcn components
│   │   ├── ImageUploader.tsx
│   │   └── MetadataForm.tsx
│   ├── App.tsx
│   ├── main.tsx
│   └── index.css
├── .env.local
└── package.json
```

---

## Implementation

### 1. Config (Simple constants, not singleton)

**`src/lib/config.ts`**
```typescript
// Simple constants export (no class needed)
export const API_BASE_URL = import.meta.env.VITE_API_BASE_URL || 'http://localhost:8000';
export const API_TIMEOUT = 30000;

export const UPLOAD_CONFIG = {
  maxFileSize: 10 * 1024 * 1024, // 10MB
  allowedTypes: ['image/jpeg', 'image/png', 'image/webp'],
  maxConcurrent: 5,
} as const;

export const MATERIAL_OPTIONS = [
  'Plastic',
  'Metal',
  'Aluminum',
  'Steel',
  'Silicone',
  'Glass',
  'Wood',
] as const;
```

---

### 2. Types (Interfaces, not classes)

**`src/lib/types.ts`**
```typescript
// Plain TypeScript interfaces (matching backend Pydantic models)
export interface Metadata {
  filename: string;
  description: string;
  brand?: string;
  materials: string[];
  mechanism?: string;
  project?: string;
  person: string;
  timestamp?: string;
  s3_url?: string;
}

export interface UploadFilesResponse {
  paths: string[];
}

export interface AddMetadataResponse {
  success: boolean;
  message: string;
  processed_images: number;
}

export interface UploadToS3Response {
  success: boolean;
  message: string;
  uploaded_files?: string[];
  s3_urls?: Record<string, string>;
}

export interface ProcessingResult {
  success: boolean;
  message: string;
  s3_urls?: Record<string, string>;
}
```

---

### 3. API Client (Simple axios + functions)

**`src/lib/api.ts`**
```typescript
import axios from 'axios';
import { API_BASE_URL, API_TIMEOUT } from './config';
import type {
  UploadFilesResponse,
  AddMetadataResponse,
  UploadToS3Response,
  Metadata,
} from './types';

// Simple axios instance (no class)
export const api = axios.create({
  baseURL: API_BASE_URL,
  timeout: API_TIMEOUT,
  headers: {
    'Content-Type': 'application/json',
  },
});

// Add response interceptor for error handling
api.interceptors.response.use(
  (response) => response,
  (error) => {
    const message = error.response?.data?.message || error.message;
    throw new Error(message);
  }
);

// API functions (not methods on a class)
export async function uploadFiles(files: File[]): Promise<UploadFilesResponse> {
  const formData = new FormData();
  files.forEach((file) => formData.append('files', file));

  const response = await api.post<UploadFilesResponse>('/upload-files', formData, {
    headers: { 'Content-Type': 'multipart/form-data' },
  });

  return response.data;
}

export async function addMetadata(
  paths: string[],
  metadata: Omit<Metadata, 'filename' | 's3_url'>
): Promise<AddMetadataResponse> {
  const response = await api.post<AddMetadataResponse>('/processor/add_metadata', {
    paths,
    ...metadata,
  });

  return response.data;
}

export async function uploadToS3(paths: string[]): Promise<UploadToS3Response> {
  const response = await api.post<UploadToS3Response>('/s3/upload', { paths });
  return response.data;
}
```

---

### 4. Validation Utilities (Pure functions)

**`src/lib/utils.ts`**
```typescript
import { UPLOAD_CONFIG } from './config';
import type { Metadata } from './types';

// File validation
export function validateFiles(files: File[]): { valid: boolean; errors: string[] } {
  const errors: string[] = [];

  for (const file of files) {
    if (!UPLOAD_CONFIG.allowedTypes.includes(file.type as any)) {
      errors.push(`${file.name}: Invalid file type`);
    }

    if (file.size > UPLOAD_CONFIG.maxFileSize) {
      errors.push(
        `${file.name}: File too large (max ${UPLOAD_CONFIG.maxFileSize / (1024 * 1024)}MB)`
      );
    }
  }

  return { valid: errors.length === 0, errors };
}

// Metadata validation
export function validateMetadata(
  metadata: Omit<Metadata, 'filename' | 's3_url'>
): { valid: boolean; errors: string[] } {
  const errors: string[] = [];

  if (!metadata.description?.trim()) {
    errors.push('Description is required');
  }

  if (!metadata.person?.trim()) {
    errors.push('Person is required');
  }

  if (metadata.materials.length === 0) {
    errors.push('At least one material is required');
  }

  return { valid: errors.length === 0, errors };
}

// Format file size
export function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
```

---

### 5. Processing Hook (All logic in one place)

**`src/hooks/useProcessing.ts`**
```typescript
import { useMutation } from '@tanstack/react-query';
import { uploadFiles, addMetadata, uploadToS3 } from '@/lib/api';
import { validateFiles, validateMetadata } from '@/lib/utils';
import type { Metadata, ProcessingResult } from '@/lib/types';

interface ProcessingInput {
  files: File[];
  metadata: Omit<Metadata, 'filename' | 's3_url'>;
}

/**
 * Hook for full processing pipeline
 * Mirrors backend workflow: upload → metadata → S3
 */
export function useProcessing() {
  return useMutation<ProcessingResult, Error, ProcessingInput>({
    mutationFn: async ({ files, metadata }) => {
      // Step 1: Validate files
      const fileValidation = validateFiles(files);
      if (!fileValidation.valid) {
        throw new Error(`File validation failed:\n${fileValidation.errors.join('\n')}`);
      }

      // Step 2: Validate metadata
      const metadataValidation = validateMetadata(metadata);
      if (!metadataValidation.valid) {
        throw new Error(
          `Metadata validation failed:\n${metadataValidation.errors.join('\n')}`
        );
      }

      // Step 3: Upload files to backend
      const { paths } = await uploadFiles(files);

      // Step 4: Add metadata (XMP embedding)
      const metadataResponse = await addMetadata(paths, metadata);
      if (!metadataResponse.success) {
        throw new Error(metadataResponse.message);
      }

      // Step 5: Upload to S3
      const s3Response = await uploadToS3(paths);
      if (!s3Response.success) {
        throw new Error(s3Response.message);
      }

      // Step 6: Backend auto-adds to pgvector

      return {
        success: true,
        message: `Successfully processed ${files.length} images`,
        s3_urls: s3Response.s3_urls,
      };
    },
  });
}
```

---

### 6. App Component

**`src/App.tsx`**
```typescript
import { useState } from 'react';
import { ImageUploader } from './components/ImageUploader';
import { MetadataForm } from './components/MetadataForm';
import { useProcessing } from './hooks/useProcessing';
import { useToast } from '@/components/ui/use-toast';
import { Toaster } from '@/components/ui/toaster';
import { Card } from '@/components/ui/card';

function App() {
  const [selectedFiles, setSelectedFiles] = useState<File[]>([]);
  const { mutate: processImages, isPending, isSuccess, data } = useProcessing();
  const { toast } = useToast();

  const handleProcess = (formData: any) => {
    if (selectedFiles.length === 0) {
      toast({
        title: 'No images selected',
        description: 'Please select images to process',
        variant: 'destructive',
      });
      return;
    }

    processImages(
      {
        files: selectedFiles,
        metadata: formData,
      },
      {
        onSuccess: (result) => {
          toast({
            title: '✅ Success!',
            description: result.message,
          });
        },
        onError: (error) => {
          toast({
            title: '❌ Error',
            description: error.message,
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
          <ImageUploader onFilesSelected={setSelectedFiles} />
          <MetadataForm onSubmit={handleProcess} isLoading={isPending} />

          {isSuccess && data && (
            <Card className="p-6 bg-green-50 border-green-200">
              <h3 className="font-semibold text-green-900 mb-2">
                ✅ Processing Complete
              </h3>
              <div className="space-y-2 text-sm text-green-800">
                <p>{data.message}</p>
                {data.s3_urls && (
                  <div className="mt-4">
                    <p className="font-medium mb-2">S3 URLs:</p>
                    <div className="space-y-1">
                      {Object.entries(data.s3_urls).map(([filename, url]) => (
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

---

## Key Differences from Service-Based Approach

| Aspect | Service Classes | Typical React |
|--------|----------------|---------------|
| **Config** | Singleton class | Simple constants export |
| **Models** | `class Metadata` with methods | `interface Metadata` (no methods) |
| **API calls** | `apiService.post()` | Direct `api.post()` |
| **Business logic** | Service methods | Functions or hooks |
| **State** | Service instances | React hooks |

---

## Pros of Typical React Approach

1. **✅ Less boilerplate** - No class definitions, getInstance(), etc.
2. **✅ Idiomatic** - What most React devs expect
3. **✅ Simpler** - Fewer abstractions
4. **✅ Functional** - Aligns with React's functional paradigm
5. **✅ Smaller bundle** - Less code to ship

---

## Cons of Typical React Approach

1. **❌ Less structured** - No clear "layers"
2. **❌ Logic in hooks** - Harder to test without React
3. **❌ Less familiar to backend devs** - Different patterns
4. **❌ No shared state** - Each hook call is independent

---

## Which Should You Use?

### Use **Typical React** (this file) if:
- You're familiar with React patterns
- Your app is small/medium size
- You want less boilerplate
- Your team knows React but not OOP

### Use **Service Classes** (previous file) if:
- You're more comfortable with backend patterns
- You're building a large enterprise app
- You want clear separation of concerns
- Your team comes from Java/C#/Angular background

---

## Hybrid Approach (Best of Both?)

You can also mix patterns:

```typescript
// Use functions for simple operations
export async function uploadFiles(files: File[]) { /*...*/ }

// Use hooks for complex state
export function useProcessing() { /*...*/ }

// Use classes only when you need state/lifecycle
export class WebSocketManager {
  private static instance: WebSocketManager;
  // ... complex stateful logic
}
```

**For your mechlib project**, I'd recommend the **typical React approach** (this file) unless you specifically need the service layer structure.
