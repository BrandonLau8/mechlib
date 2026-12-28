# Frontend Architecture - OOP Structure

## Directory Structure

```
frontend/
├── src/
│   ├── config/
│   │   └── config.ts                 # Centralized configuration (like backend/config.py)
│   ├── lib/
│   │   ├── types.ts                  # TypeScript interfaces/types
│   │   └── utils.ts                  # Utility functions
│   ├── services/                     # Business logic classes (OOP)
│   │   ├── ApiService.ts             # HTTP client wrapper
│   │   ├── MetadataService.ts        # Metadata processing
│   │   ├── UploadService.ts          # File upload handling
│   │   └── ProcessingService.ts      # Full pipeline orchestration
│   ├── models/
│   │   └── Metadata.ts               # Metadata class (mirrors backend)
│   ├── hooks/                        # React hooks (UI layer)
│   │   ├── useImageUpload.ts
│   │   ├── useMetadataForm.ts
│   │   └── useProcessingPipeline.ts
│   ├── components/
│   │   ├── ui/                       # shadcn/ui components
│   │   ├── ImageUploader.tsx
│   │   └── MetadataForm.tsx
│   ├── App.tsx
│   ├── main.tsx
│   └── index.css
├── .env.local
└── package.json
```

## Architecture Layers

```
┌─────────────────────────────────────────────┐
│  Components (UI Layer)                      │
│  - ImageUploader, MetadataForm              │
└─────────────────┬───────────────────────────┘
                  │
┌─────────────────▼───────────────────────────┐
│  React Hooks (Adapter Layer)                │
│  - useProcessingPipeline                    │
│  - Connects UI to Services                  │
└─────────────────┬───────────────────────────┘
                  │
┌─────────────────▼───────────────────────────┐
│  Services (Business Logic - OOP)            │
│  - ProcessingService                        │
│  - MetadataService                          │
│  - UploadService                            │
│  - ApiService                               │
└─────────────────┬───────────────────────────┘
                  │
┌─────────────────▼───────────────────────────┐
│  Models (Data Classes)                      │
│  - Metadata                                 │
└─────────────────┬───────────────────────────┘
                  │
┌─────────────────▼───────────────────────────┐
│  Config (Environment)                       │
│  - API base URL, constants                  │
└─────────────────────────────────────────────┘
```

---

## Implementation Guide

### 1. Config (Centralized Configuration)

**`src/config/config.ts`** - Mirrors `backend/config.py`

```typescript
/**
 * Centralized configuration singleton
 * Similar to backend/config.py
 */
class Config {
  private static instance: Config;

  // API Configuration
  readonly apiBaseUrl: string;
  readonly apiTimeout: number;

  // Upload Configuration
  readonly maxFileSize: number; // in bytes
  readonly allowedFileTypes: readonly string[];
  readonly maxConcurrentUploads: number;

  // UI Configuration
  readonly presignedUrlExpiry: number; // in seconds

  private constructor() {
    // Load from environment variables
    this.apiBaseUrl = import.meta.env.VITE_API_BASE_URL || 'http://localhost:8000';
    this.apiTimeout = parseInt(import.meta.env.VITE_API_TIMEOUT || '30000');

    // Upload constraints
    this.maxFileSize = 10 * 1024 * 1024; // 10MB
    this.allowedFileTypes = ['image/jpeg', 'image/png', 'image/webp'];
    this.maxConcurrentUploads = 5;

    // Presigned URLs expire in 1 hour (matching backend)
    this.presignedUrlExpiry = 3600;
  }

  static getInstance(): Config {
    if (!Config.instance) {
      Config.instance = new Config();
    }
    return Config.instance;
  }

  // Validation helpers
  isValidFileType(type: string): boolean {
    return this.allowedFileTypes.includes(type);
  }

  isValidFileSize(size: number): boolean {
    return size <= this.maxFileSize;
  }

  // Environment checks
  get isDevelopment(): boolean {
    return import.meta.env.DEV;
  }

  get isProduction(): boolean {
    return import.meta.env.PROD;
  }
}

// Export singleton instance (like backend does)
export const config = Config.getInstance();
```

---

### 2. Models (Data Classes)

**`src/models/Metadata.ts`** - Mirrors `backend/src/mechlib/metadata_fetcher.py`

```typescript
/**
 * Metadata class matching backend MetadataFetcher
 * Represents image metadata structure
 */
export class Metadata {
  filename: string;
  description: string;
  brand?: string;
  materials: string[];
  mechanism?: string;
  project?: string;
  person: string;
  timestamp?: string;
  s3_url?: string;

  constructor(data: Partial<Metadata> = {}) {
    this.filename = data.filename || '';
    this.description = data.description || '';
    this.brand = data.brand;
    this.materials = data.materials || [];
    this.mechanism = data.mechanism;
    this.project = data.project;
    this.person = data.person || '';
    this.timestamp = data.timestamp;
    this.s3_url = data.s3_url;
  }

  /**
   * Create from plain object (like backend from_dict)
   */
  static fromDict(data: Record<string, any>): Metadata {
    return new Metadata({
      filename: data.filename,
      description: data.description,
      brand: data.brand,
      materials: Array.isArray(data.materials) ? data.materials : [],
      mechanism: data.mechanism,
      project: data.project,
      person: data.person,
      timestamp: data.timestamp,
      s3_url: data.s3_url,
    });
  }

  /**
   * Convert to plain object for API requests (like backend to_dict)
   */
  toDict(): Record<string, any> {
    return {
      filename: this.filename,
      description: this.description,
      brand: this.brand,
      materials: this.materials,
      mechanism: this.mechanism,
      project: this.project,
      person: this.person,
      timestamp: this.timestamp,
      s3_url: this.s3_url,
    };
  }

  /**
   * Validate required fields
   */
  isValid(): boolean {
    return !!(
      this.filename &&
      this.description &&
      this.person &&
      this.materials.length > 0
    );
  }

  /**
   * Get validation errors
   */
  getValidationErrors(): string[] {
    const errors: string[] = [];
    if (!this.filename) errors.push('Filename is required');
    if (!this.description) errors.push('Description is required');
    if (!this.person) errors.push('Person is required');
    if (this.materials.length === 0) errors.push('At least one material is required');
    return errors;
  }
}
```

---

### 3. Services (Business Logic)

**`src/services/ApiService.ts`** - HTTP client wrapper

```typescript
import axios, { AxiosInstance, AxiosError } from 'axios';
import { config } from '@/config/config';

/**
 * Centralized API service for all HTTP requests
 * Handles error formatting and response transformation
 */
export class ApiService {
  private static instance: ApiService;
  private client: AxiosInstance;

  private constructor() {
    this.client = axios.create({
      baseURL: config.apiBaseUrl,
      timeout: config.apiTimeout,
      headers: {
        'Content-Type': 'application/json',
      },
    });

    // Request interceptor (could add auth tokens here)
    this.client.interceptors.request.use(
      (config) => {
        if (import.meta.env.DEV) {
          console.log(`[API] ${config.method?.toUpperCase()} ${config.url}`);
        }
        return config;
      },
      (error) => Promise.reject(error)
    );

    // Response interceptor (standardize errors)
    this.client.interceptors.response.use(
      (response) => response,
      (error: AxiosError) => {
        const formattedError = this.formatError(error);
        return Promise.reject(formattedError);
      }
    );
  }

  static getInstance(): ApiService {
    if (!ApiService.instance) {
      ApiService.instance = new ApiService();
    }
    return ApiService.instance;
  }

  private formatError(error: AxiosError): Error {
    if (error.response) {
      // Server responded with error
      const message = (error.response.data as any)?.message || error.message;
      return new Error(`API Error: ${message}`);
    } else if (error.request) {
      // Request made but no response
      return new Error('Network Error: No response from server');
    } else {
      // Request setup error
      return new Error(`Request Error: ${error.message}`);
    }
  }

  // HTTP methods
  async get<T>(url: string, params?: Record<string, any>): Promise<T> {
    const response = await this.client.get<T>(url, { params });
    return response.data;
  }

  async post<T>(url: string, data?: any): Promise<T> {
    const response = await this.client.post<T>(url, data);
    return response.data;
  }

  async put<T>(url: string, data?: any): Promise<T> {
    const response = await this.client.put<T>(url, data);
    return response.data;
  }

  async delete<T>(url: string): Promise<T> {
    const response = await this.client.delete<T>(url);
    return response.data;
  }

  // Multipart form data (for file uploads)
  async postFormData<T>(url: string, formData: FormData): Promise<T> {
    const response = await this.client.post<T>(url, formData, {
      headers: {
        'Content-Type': 'multipart/form-data',
      },
    });
    return response.data;
  }
}

// Export singleton instance
export const apiService = ApiService.getInstance();
```

**`src/services/MetadataService.ts`** - Metadata operations

```typescript
import { Metadata } from '@/models/Metadata';
import { apiService } from './ApiService';

interface AddMetadataResponse {
  success: boolean;
  message: string;
  processed_images: number;
}

/**
 * Service for metadata operations
 * Mirrors backend ImageProcessor metadata methods
 */
export class MetadataService {
  private static instance: MetadataService;

  private constructor() {}

  static getInstance(): MetadataService {
    if (!MetadataService.instance) {
      MetadataService.instance = new MetadataService();
    }
    return MetadataService.instance;
  }

  /**
   * Add metadata to images via backend ExifTool processing
   * Mirrors: backend ImageProcessor.metadata_to_imgs()
   */
  async addMetadata(
    paths: string[],
    metadata: Metadata
  ): Promise<AddMetadataResponse> {
    const payload = {
      paths,
      ...metadata.toDict(),
    };

    return apiService.post<AddMetadataResponse>(
      '/processor/add_metadata',
      payload
    );
  }

  /**
   * Validate metadata before sending to backend
   */
  validateMetadata(metadata: Metadata): { valid: boolean; errors: string[] } {
    const errors = metadata.getValidationErrors();
    return {
      valid: errors.length === 0,
      errors,
    };
  }

  /**
   * Create metadata from form data
   */
  createFromFormData(formData: Record<string, any>): Metadata {
    return Metadata.fromDict(formData);
  }
}

// Export singleton instance
export const metadataService = MetadataService.getInstance();
```

**`src/services/UploadService.ts`** - File upload handling

```typescript
import { config } from '@/config/config';
import { apiService } from './ApiService';

interface UploadResponse {
  success: boolean;
  message: string;
  uploaded_files?: string[];
  s3_urls?: Record<string, string>;
}

interface FileValidationResult {
  valid: boolean;
  errors: string[];
}

/**
 * Service for file upload operations
 * Handles validation and S3 upload orchestration
 */
export class UploadService {
  private static instance: UploadService;

  private constructor() {}

  static getInstance(): UploadService {
    if (!UploadService.instance) {
      UploadService.instance = new UploadService();
    }
    return UploadService.instance;
  }

  /**
   * Validate files before upload
   */
  validateFiles(files: File[]): FileValidationResult {
    const errors: string[] = [];

    for (const file of files) {
      // Check file type
      if (!config.isValidFileType(file.type)) {
        errors.push(
          `${file.name}: Invalid file type. Allowed: ${config.allowedFileTypes.join(', ')}`
        );
      }

      // Check file size
      if (!config.isValidFileSize(file.size)) {
        errors.push(
          `${file.name}: File too large. Max: ${config.maxFileSize / (1024 * 1024)}MB`
        );
      }
    }

    return {
      valid: errors.length === 0,
      errors,
    };
  }

  /**
   * Upload files to backend, then to S3
   * Mirrors: backend S3_StoreManager.add_files()
   */
  async uploadFiles(files: File[]): Promise<string[]> {
    // First, upload files to backend
    const formData = new FormData();
    files.forEach((file) => formData.append('files', file));

    const response = await apiService.postFormData<{ paths: string[] }>(
      '/upload-files',
      formData
    );

    return response.paths;
  }

  /**
   * Upload processed images to S3
   * Mirrors: backend S3_StoreManager.add_files()
   */
  async uploadToS3(paths: string[]): Promise<UploadResponse> {
    return apiService.post<UploadResponse>('/s3/upload', { paths });
  }

  /**
   * Get presigned URL for an image
   */
  async getPresignedUrl(filename: string): Promise<string> {
    const response = await apiService.get<{ url: string }>(
      `/s3/presigned-url/${filename}`
    );
    return response.url;
  }
}

// Export singleton instance
export const uploadService = UploadService.getInstance();
```

**`src/services/ProcessingService.ts`** - Full pipeline orchestration

```typescript
import { Metadata } from '@/models/Metadata';
import { metadataService } from './MetadataService';
import { uploadService } from './UploadService';

interface ProcessingResult {
  success: boolean;
  message: string;
  metadataResponse: any;
  uploadResponse: any;
}

/**
 * High-level service orchestrating the full processing pipeline
 * Mirrors: backend main.py workflow
 *
 * Pipeline:
 * 1. Validate files
 * 2. Upload files to backend
 * 3. Add metadata (XMP embedding via ExifTool)
 * 4. Upload to S3
 * 5. (Backend auto-adds to pgvector)
 */
export class ProcessingService {
  private static instance: ProcessingService;

  private constructor() {}

  static getInstance(): ProcessingService {
    if (!ProcessingService.instance) {
      ProcessingService.instance = new ProcessingService();
    }
    return ProcessingService.instance;
  }

  /**
   * Execute full processing pipeline
   * Mirrors: backend main() function flow
   */
  async processImages(
    files: File[],
    metadata: Metadata
  ): Promise<ProcessingResult> {
    try {
      // Step 1: Validate files
      const fileValidation = uploadService.validateFiles(files);
      if (!fileValidation.valid) {
        throw new Error(
          `File validation failed:\n${fileValidation.errors.join('\n')}`
        );
      }

      // Step 2: Validate metadata
      const metadataValidation = metadataService.validateMetadata(metadata);
      if (!metadataValidation.valid) {
        throw new Error(
          `Metadata validation failed:\n${metadataValidation.errors.join('\n')}`
        );
      }

      // Step 3: Upload files to backend (get local paths)
      const paths = await uploadService.uploadFiles(files);

      // Step 4: Add metadata (ExifTool XMP embedding)
      const metadataResponse = await metadataService.addMetadata(
        paths,
        metadata
      );

      if (!metadataResponse.success) {
        throw new Error(metadataResponse.message);
      }

      // Step 5: Upload to S3
      const uploadResponse = await uploadService.uploadToS3(paths);

      if (!uploadResponse.success) {
        throw new Error(uploadResponse.message);
      }

      // Step 6: Backend automatically adds to pgvector (no frontend action needed)

      return {
        success: true,
        message: `Successfully processed ${files.length} images`,
        metadataResponse,
        uploadResponse,
      };
    } catch (error) {
      return {
        success: false,
        message: error instanceof Error ? error.message : 'Processing failed',
        metadataResponse: null,
        uploadResponse: null,
      };
    }
  }

  /**
   * Process single image (convenience method)
   */
  async processSingleImage(
    file: File,
    metadata: Metadata
  ): Promise<ProcessingResult> {
    return this.processImages([file], metadata);
  }
}

// Export singleton instance
export const processingService = ProcessingService.getInstance();
```

---

### 4. React Hooks (Adapter Layer)

**`src/hooks/useProcessingPipeline.ts`** - React hook wrapping ProcessingService

```typescript
import { useMutation } from '@tanstack/react-query';
import { Metadata } from '@/models/Metadata';
import { processingService } from '@/services/ProcessingService';

interface ProcessingInput {
  files: File[];
  metadata: Metadata;
}

/**
 * React hook for processing pipeline
 * Bridges UI components to ProcessingService
 */
export function useProcessingPipeline() {
  return useMutation({
    mutationFn: async ({ files, metadata }: ProcessingInput) => {
      return processingService.processImages(files, metadata);
    },
    onSuccess: (result) => {
      if (result.success) {
        console.log('✅ Processing complete:', result);
      } else {
        console.error('❌ Processing failed:', result.message);
      }
    },
    onError: (error) => {
      console.error('❌ Processing error:', error);
    },
  });
}
```

---

### 5. Updated App Component

**`src/App.tsx`** - Using services and models

```typescript
import { useState } from 'react';
import { ImageUploader } from './components/ImageUploader';
import { MetadataForm } from './components/MetadataForm';
import { useProcessingPipeline } from './hooks/useProcessingPipeline';
import { Metadata } from './models/Metadata';
import { useToast } from '@/components/ui/use-toast';
import { Toaster } from '@/components/ui/toaster';
import { Card } from '@/components/ui/card';

function App() {
  const [selectedFiles, setSelectedFiles] = useState<File[]>([]);
  const { mutate: processImages, isPending, isSuccess, data } = useProcessingPipeline();
  const { toast } = useToast();

  const handleProcess = (formData: Record<string, any>) => {
    if (selectedFiles.length === 0) {
      toast({
        title: 'No images selected',
        description: 'Please select images to process',
        variant: 'destructive',
      });
      return;
    }

    // Create Metadata instance from form data
    const metadata = Metadata.fromDict({
      filename: selectedFiles[0].name, // Will be overwritten by backend
      ...formData,
    });

    // Execute processing pipeline
    processImages(
      { files: selectedFiles, metadata },
      {
        onSuccess: (result) => {
          if (result.success) {
            toast({
              title: '✅ Success!',
              description: result.message,
            });
          } else {
            toast({
              title: '❌ Error',
              description: result.message,
              variant: 'destructive',
            });
          }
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
          <ImageUploader onFilesSelected={setSelectedFiles} />
          <MetadataForm onSubmit={handleProcess} isLoading={isPending} />

          {isSuccess && data?.success && (
            <Card className="p-6 bg-green-50 border-green-200">
              <h3 className="font-semibold text-green-900 mb-2">
                ✅ Processing Complete
              </h3>
              <div className="space-y-2 text-sm text-green-800">
                <p>{data.message}</p>
                {data.uploadResponse?.s3_urls && (
                  <div className="mt-4">
                    <p className="font-medium mb-2">S3 URLs:</p>
                    <div className="space-y-1">
                      {Object.entries(data.uploadResponse.s3_urls).map(
                        ([filename, url]) => (
                          <div key={filename}>
                            <a
                              href={url as string}
                              target="_blank"
                              rel="noopener noreferrer"
                              className="text-blue-600 hover:underline"
                            >
                              {filename}
                            </a>
                          </div>
                        )
                      )}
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

## Key Architectural Principles

### 1. Separation of Concerns
- **Services**: Business logic (no React dependencies)
- **Hooks**: React adapter layer (bridges UI to services)
- **Components**: Pure UI (minimal logic)

### 2. Singleton Pattern
All services use singleton pattern (matching backend):
```typescript
export const processingService = ProcessingService.getInstance();
```

### 3. Type Safety
- `Metadata` class ensures type consistency
- Mirrors backend Pydantic models
- Validates at runtime and compile time

### 4. Testability
- Services are pure classes (easily testable)
- No React dependencies in services
- Can mock API calls in tests

### 5. Reusability
- Services can be used in any React component
- Easy to add new UI features without duplicating logic
- Can expose same services via REST API later

---

## Comparison to Backend

| Backend | Frontend | Purpose |
|---------|----------|---------|
| `config.py` | `config/config.ts` | Centralized configuration |
| `metadata_fetcher.py` (Metadata) | `models/Metadata.ts` | Data class |
| `img_processor.py` (ImageProcessor) | `services/MetadataService.ts` | Metadata operations |
| `s3_store.py` (S3_StoreManager) | `services/UploadService.ts` | S3 upload |
| `main.py` (CLI workflow) | `services/ProcessingService.ts` | Pipeline orchestration |
| N/A | `services/ApiService.ts` | HTTP client |
| N/A | `hooks/useProcessingPipeline.ts` | React adapter |

---

## Usage Example

```typescript
// Direct service usage (no React)
import { processingService } from '@/services/ProcessingService';
import { Metadata } from '@/models/Metadata';

const metadata = new Metadata({
  description: 'Cherry MX switch',
  brand: 'Cherry',
  materials: ['Plastic', 'Metal'],
  person: 'brandon',
});

const result = await processingService.processImages(files, metadata);

// React hook usage (in components)
import { useProcessingPipeline } from '@/hooks/useProcessingPipeline';

const { mutate: processImages } = useProcessingPipeline();
processImages({ files, metadata });
```

---

## Next Steps

1. **Create the structure**: Set up directories and files
2. **Implement core services**: Start with `ApiService` → `MetadataService` → `UploadService` → `ProcessingService`
3. **Create React hooks**: Wrap services in React hooks
4. **Update components**: Use hooks instead of direct API calls
5. **Add tests**: Test services independently of React

This architecture gives you:
- ✅ Clear separation of concerns (like backend)
- ✅ Testable business logic
- ✅ Reusable services
- ✅ Type-safe operations
- ✅ Singleton pattern matching backend
