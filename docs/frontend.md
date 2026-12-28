# Frontend Stack & Implementation Plan

This document explains the frontend architecture choices for mechlib and provides a step-by-step implementation plan.

## Table of Contents
- [Understanding the Frontend Landscape](#understanding-the-frontend-landscape)
- [Recommended Stack](#recommended-stack)
- [Implementation Plan](#implementation-plan)
- [Timeline & Resources](#timeline--resources)

---

# Understanding the Frontend Landscape

## The Big Picture: What You're Building

Your app needs to:
- Upload images (like sending files to your server)
- Fill out forms (brand, materials, etc.)
- Display search results (like a Google Images gallery)
- Talk to your FastAPI backend

Think of the frontend stack as layers, like your backend has different components (FastAPI, S3, Pinecone).

---

## Layer 1: The Foundation - React vs Alternatives

### What is React?
A JavaScript library for building user interfaces. It's component-based (like Python classes that return HTML).

```javascript
// A React component is like a Python function that returns HTML
function ImageCard({ image }) {
  return <div>{image.filename}</div>;  // JSX = HTML in JavaScript
}
```

### Alternatives & Why React Wins Here:

| Framework | What It Is | When To Use | Why Not For You |
|-----------|-----------|-------------|-----------------|
| **React** ✅ | UI library, most popular | Most jobs, huge ecosystem, flexible | **Perfect fit** - mature, lots of help available |
| **Vue** | Similar to React, easier learning curve | Smaller projects, solo devs | Smaller ecosystem, fewer TypeScript resources |
| **Svelte** | "Disappears" at build time, very fast | Performance-critical apps | Smaller community, fewer libraries |
| **Angular** | Full framework from Google | Large enterprise apps | Overkill for your use case, steep learning curve |

**Why React for you:**
- Huge community = easier to find help as a beginner
- Most libraries support React first
- Your app is medium complexity - perfect for React
- Easy to hire React devs later if needed

---

## Layer 2: Build Tool - Vite vs Alternatives

### What is a build tool?
Like a compiler for web apps. Converts your TypeScript/React code into optimized JavaScript that browsers understand.

### Alternatives:

| Tool | Speed | Complexity | Status |
|------|-------|-----------|---------|
| **Vite** ✅ | ⚡⚡⚡ Very fast | Simple | Modern, actively developed |
| **Create React App (CRA)** | 🐌 Slow | Simple | **Deprecated** - don't use |
| **Webpack** | 🐌 Slow | Complex | Powerful but requires expert config |
| **Parcel** | ⚡ Fast | Very simple | Less popular, fewer plugins |

**Why Vite:**
- 10-100x faster than older tools (like switching from Python 2 to Rust)
- Hot reload = see changes instantly without full refresh
- Simple config, works out of the box
- Industry standard for new projects in 2024-2025

---

## Layer 3: Styling - Tailwind + shadcn/ui vs Alternatives

### What is styling?
How you make your app look good (colors, layouts, spacing).

### The Options:

**Component Libraries (Pre-built UI):**
| Library | Style | Bundle Size | Customization |
|---------|-------|-------------|---------------|
| **Material-UI (MUI)** | Google Material Design | Large (~400kb) | Hard to customize |
| **Ant Design** | Corporate/admin style | Large | Hard to customize |
| **Chakra UI** | Clean, modern | Medium | Easier to customize |
| **shadcn/ui** ✅ | Unstyled, you own it | Small (only what you use) | Full control |

**Styling Approaches:**
| Approach | How It Works | Learning Curve |
|----------|--------------|----------------|
| **Tailwind CSS** ✅ | Utility classes in HTML | Easy for beginners |
| **CSS Modules** | Scoped CSS files | Easy but verbose |
| **Styled Components** | CSS in JavaScript | Medium |
| **Plain CSS** | Traditional CSS | Easy but messy at scale |

**Why Tailwind + shadcn/ui:**
```jsx
// Tailwind - utility classes (like Bootstrap but better)
<button className="bg-blue-500 hover:bg-blue-700 text-white px-4 py-2 rounded">
  Upload Image
</button>

// shadcn/ui - copy/paste components you own
// No npm package dependency - just copies code into your project
// Easy to modify because it's YOUR code
```

**Analogy:**
- MUI = buying a pre-built PC (good but locked in)
- shadcn/ui + Tailwind = building your own PC from parts (more control)

---

## Layer 4: Server State - TanStack Query vs Alternatives

### What is server state management?
Handling data from your FastAPI backend - fetching, caching, updating.

### Alternatives:

| Tool | What It Does | Why Not For You |
|------|--------------|-----------------|
| **TanStack Query** ✅ | Manages API calls, caching, loading states | **Perfect fit** - API-heavy app |
| **Redux** | Global state management | Overkill, too complex for beginners |
| **Zustand** | Simple global state | For UI state, not server data |
| **useState + fetch** | Manual state management | You'd reinvent TanStack Query poorly |

**Why TanStack Query:**
```typescript
// Without TanStack Query (you have to manage everything):
const [data, setData] = useState(null);
const [loading, setLoading] = useState(false);
const [error, setError] = useState(null);

useEffect(() => {
  setLoading(true);
  fetch('/api/images')
    .then(res => res.json())
    .then(data => { setData(data); setLoading(false); })
    .catch(err => { setError(err); setLoading(false); });
}, []);

// With TanStack Query (handles everything):
const { data, isLoading, error } = useQuery({
  queryKey: ['images'],
  queryFn: () => fetch('/api/images').then(res => res.json())
});
```

**Analogy:** TanStack Query is like an ORM for API calls - handles all the boilerplate.

---

## Layer 5: Forms - React Hook Form vs Alternatives

### What is form management?
Handling user input (your metadata form: brand, materials, description).

### Alternatives:

| Library | Performance | Validation | Complexity |
|---------|------------|------------|------------|
| **React Hook Form** ✅ | Excellent | Built-in (Zod) | Simple |
| **Formik** | Good | Manual | More complex |
| **Manual (useState)** | Poor | Manual | Simple but buggy |

**Why React Hook Form:**
```typescript
// Matches your MetadataRequest model perfectly
const { register, handleSubmit } = useForm<MetadataRequest>();

<form onSubmit={handleSubmit(onSubmit)}>
  <input {...register("brand")} />
  <input {...register("description")} />
  <select multiple {...register("materials")}>
    <option>Plastic</option>
    <option>Metal</option>
  </select>
</form>
```

**Your metadata form has 7+ fields** - managing this manually would be painful.

---

## Layer 6: TypeScript vs JavaScript

### What is TypeScript?
JavaScript with types - catches errors before runtime (like Python type hints but enforced).

```typescript
// JavaScript - this will crash at runtime
const result = user.name.toUpperCase();  // If user.name is undefined = crash

// TypeScript - catches error while coding
type User = { name?: string };
const result = user.name?.toUpperCase();  // Editor warns you to check if name exists
```

### Why TypeScript for you:
- Your FastAPI backend uses Pydantic (typed models)
- You can **generate TypeScript types from FastAPI automatically**
- Prevents bugs when calling your API (wrong field names, missing fields)

```typescript
// Generated from your FastAPI MetadataRequest
interface MetadataRequest {
  paths: string[];
  description: string;
  brand?: string;
  materials: string[];
  person: string;
}

// TypeScript prevents this bug:
api.post('/processor/add_metadata', {
  descripton: "typo!",  // ❌ TypeScript error: did you mean "description"?
});
```

---

## Putting It All Together: Your Stack

```
┌─────────────────────────────────────┐
│  React Components (UI)              │  ← What user sees
│  - ImageUploader, MetadataForm      │
└─────────────────────────────────────┘
          ↓
┌─────────────────────────────────────┐
│  TanStack Query (API calls)         │  ← Talks to your FastAPI backend
│  - Fetching, caching, errors        │
└─────────────────────────────────────┘
          ↓
┌─────────────────────────────────────┐
│  FastAPI Backend (main.py)          │  ← Your existing backend
│  - /processor/add_metadata          │
│  - /s3/upload                        │
└─────────────────────────────────────┘
```

---

## Alternative Stacks (For Comparison)

### Stack 2: "Simple Beginner Stack"
```
React + Create React App + Material-UI + axios + Formik
```
**Why not:** CRA is deprecated, MUI is harder to customize, missing TanStack Query benefits

### Stack 3: "Full Framework Stack"
```
Next.js + Prisma + tRPC
```
**Why not:** Next.js is overkill (you don't need server-side rendering), locks you into Vercel patterns

### Stack 4: "Minimal Stack"
```
Plain HTML + Vanilla JS + Fetch API
```
**Why not:** You'd spend months building what React + libraries give you for free

---

## Summary: Why This Stack For Your App

| Your Need | Solution | Why |
|-----------|----------|-----|
| Upload images | react-dropzone | Drag-and-drop, previews out-of-the-box |
| 7-field metadata form | React Hook Form | Validation, error handling automated |
| Call FastAPI endpoints | TanStack Query | Caching, loading states, error handling |
| Display image gallery | Custom component | You already have `gallery.html` template |
| Look professional | Tailwind + shadcn/ui | Modern, customizable, beginner-friendly |
| Prevent bugs | TypeScript | Type safety with your FastAPI models |
| Fast development | Vite | Instant feedback, modern tooling |

**Your app is API-heavy with forms and file uploads** - this stack is optimized exactly for that.

---

# Recommended Stack

## Core Technology
```
React 18 + TypeScript + Vite
├── shadcn/ui + Tailwind CSS (UI components & styling)
├── TanStack Query v5 (Server state & API calls)
├── React Hook Form + Zod (Form handling & validation)
├── React Router v6 (Routing)
└── axios (HTTP client)
```

## Key Libraries

**File Upload & Image Handling:**
- `react-dropzone` - Drag-and-drop image upload
- `sharp` or browser-native for image previews
- Progress tracking for S3 uploads

**Search & Display:**
- Custom gallery component (reuse existing `templates/gallery.html` template)
- `react-lazy-load-image-component` - Lazy load S3 images
- `framer-motion` - Smooth transitions for search results

**Type Safety:**
- Generate TypeScript types from FastAPI using `openapi-typescript-codegen`
- Share Pydantic model types with frontend

---

# Implementation Plan

## Overview: 4 Phases, ~15-20 Steps

You'll build progressively - each phase adds functionality on top of the previous one.

---

## Phase 1: Foundation (Days 1-2)
*Get the project running with basic routing*

### 1. Project Setup
```bash
# Create Vite project
npm create vite@latest mechlib-frontend -- --template react-ts
cd mechlib-frontend
npm install

# Install core dependencies
npm install react-router-dom
npm install @tanstack/react-query axios
npm install react-hook-form @hookform/resolvers zod
npm install react-dropzone

# Setup Tailwind CSS
npm install -D tailwindcss postcss autoprefixer
npx tailwindcss init -p

# Setup shadcn/ui
npx shadcn-ui@latest init
```

**Checkpoint:** `npm run dev` works, you see Vite welcome page

---

### 2. Configure TypeScript & API Client
Create these files:
- `.env.local` - API endpoint configuration
- `src/lib/api.ts` - axios instance pointing to FastAPI
- `src/lib/types.ts` - TypeScript types matching your Pydantic models

**Checkpoint:** Can import API client, TypeScript compiles

---

### 3. Setup Routing
Create basic page structure:
- `src/pages/HomePage.tsx` - Landing page with nav
- `src/pages/UploadPage.tsx` - Image upload workflow
- `src/pages/SearchPage.tsx` - Semantic search
- `src/App.tsx` - Router configuration

**Checkpoint:** Can navigate between pages, URLs change

---

## Phase 2: Upload Workflow (Days 3-5)
*Build the core upload → metadata → S3 flow*

### 4. Image Selection Component
Build `src/components/ImageUploader.tsx`:
- react-dropzone integration
- File validation (jpg, png, webp only)
- Image preview thumbnails
- List of selected files

**Checkpoint:** Can drag-and-drop images, see previews

---

### 5. Metadata Form Component
Build `src/components/MetadataForm.tsx`:
- React Hook Form setup
- Fields matching your `MetadataRequest`:
  - Description (textarea)
  - Brand (text input)
  - Materials (checkbox: Plastic, Metal, Aluminum, Steel, Silicone)
  - Mechanism (text input)
  - Project (text input)
  - Person (text input - required)
- Zod validation schema
- Error messages

**Checkpoint:** Form validates, shows errors, can submit

---

### 6. Connect to FastAPI - Metadata Endpoint
Create `src/hooks/useAddMetadata.ts`:
- TanStack Query mutation
- Calls `POST /processor/add_metadata`
- Loading states, error handling
- Success notification

**Checkpoint:** Submitting form calls your FastAPI backend, metadata gets embedded in images

---

### 7. S3 Upload Integration
Create `src/hooks/useUploadToS3.ts`:
- Calls `POST /s3/upload` (you'll need to complete this endpoint)
- Progress tracking for uploads
- Handle multiple files

**Checkpoint:** Images upload to S3, you get S3 URIs back

---

### 8. Upload Flow - Put It Together
Wire up `UploadPage.tsx`:
1. User selects images → ImageUploader
2. User fills metadata → MetadataForm
3. Submit → metadata embedded → S3 upload
4. Show success → display uploaded image URLs

**Checkpoint:** Complete end-to-end upload workflow works

---

## Phase 3: Search & Display (Days 6-8)
*Semantic search and gallery*

### 9. Add Search Endpoint to FastAPI
You'll need to add this to your backend:
```python
# src/api/main.py
@app.get("/search")
async def search_images(query: str, k: int = 3, score_threshold: float = 0.7):
    # Call your VectorStoreManager.search()
    # Return results with presigned URLs
```

**Checkpoint:** Can call search endpoint from curl/Postman

---

### 10. Search Bar Component
Build `src/components/SearchBar.tsx`:
- Text input for semantic search
- Search button
- Query state management

**Checkpoint:** Can type and submit searches

---

### 11. Search Hook
Create `src/hooks/useSearchImages.ts`:
- TanStack Query for search
- Debouncing (wait for user to stop typing)
- Loading/error states

**Checkpoint:** Typing in search bar calls FastAPI search endpoint

---

### 12. Gallery Component
Build `src/components/Gallery.tsx`:
- Grid layout for images
- Display metadata (brand, materials, description)
- Load images from presigned S3 URLs
- Lazy loading for performance
- Based on your existing `templates/gallery.html` logic

**Checkpoint:** Search results display as image gallery

---

### 13. Search Page - Put It Together
Wire up `SearchPage.tsx`:
1. SearchBar component
2. Loading spinner while searching
3. Gallery component with results
4. Empty state (no results found)

**Checkpoint:** Complete search workflow works

---

## Phase 4: Polish & Production (Days 9-10)
*Make it production-ready*

### 14. Add shadcn/ui Components
Replace basic HTML with shadcn components:
```bash
npx shadcn-ui@latest add button
npx shadcn-ui@latest add form
npx shadcn-ui@latest add input
npx shadcn-ui@latest add select
npx shadcn-ui@latest add card
npx shadcn-ui@latest add toast
```

Update your components to use these

**Checkpoint:** UI looks professional and consistent

---

### 15. Error Handling & Loading States
Add throughout app:
- Loading skeletons
- Error boundaries
- Toast notifications (success/error)
- Form validation errors

**Checkpoint:** App handles errors gracefully

---

### 16. Responsive Design
Test and fix:
- Mobile layout (Tailwind responsive classes)
- Tablet layout
- Desktop layout

**Checkpoint:** Works on all screen sizes

---

### 17. Build & Deploy
```bash
# Build for production
npm run build

# Test production build
npm run preview
```

Choose deployment:
- **Option A:** Static hosting (Netlify, Vercel, S3 + CloudFront)
- **Option B:** FastAPI serves it (add static file serving to main.py)

**Checkpoint:** Production build deploys successfully

---

## Phase 5 (Optional): Advanced Features

### 18. Type Generation from FastAPI
```bash
# Generate TypeScript types from OpenAPI schema
npx openapi-typescript-codegen --input http://localhost:8000/openapi.json --output ./src/lib/generated
```

Replace manual types with generated ones

---

### 19. Bulk Upload
- Upload multiple images at once
- Different metadata for each image
- Progress tracking

---

### 20. Search Filters
- Filter by brand
- Filter by materials
- Filter by date range

---

## Final Project Structure

```
mechlib-frontend/
├── src/
│   ├── components/
│   │   ├── ui/                    # shadcn/ui components
│   │   │   ├── button.tsx
│   │   │   ├── form.tsx
│   │   │   └── input.tsx
│   │   ├── ImageUploader.tsx      # Phase 2, Step 4
│   │   ├── MetadataForm.tsx       # Phase 2, Step 5
│   │   ├── SearchBar.tsx          # Phase 3, Step 10
│   │   └── Gallery.tsx            # Phase 3, Step 12
│   ├── pages/
│   │   ├── HomePage.tsx           # Phase 1, Step 3
│   │   ├── UploadPage.tsx         # Phase 2, Step 8
│   │   └── SearchPage.tsx         # Phase 3, Step 13
│   ├── hooks/
│   │   ├── useAddMetadata.ts      # Phase 2, Step 6
│   │   ├── useUploadToS3.ts       # Phase 2, Step 7
│   │   └── useSearchImages.ts     # Phase 3, Step 11
│   ├── lib/
│   │   ├── api.ts                 # Phase 1, Step 2
│   │   └── types.ts               # Phase 1, Step 2
│   ├── App.tsx                    # Phase 1, Step 3
│   └── main.tsx
├── .env.local                     # Phase 1, Step 2
├── tailwind.config.js             # Phase 1, Step 1
├── tsconfig.json
├── vite.config.ts
└── package.json
```

---

# Timeline & Resources

## Timeline Estimate

| Phase | Time | What You'll Have |
|-------|------|------------------|
| **Phase 1** | 1-2 days | Empty pages, routing works |
| **Phase 2** | 3-4 days | Full upload workflow |
| **Phase 3** | 3-4 days | Search and gallery working |
| **Phase 4** | 2-3 days | Production-ready app |
| **Total** | **9-13 days** | Complete frontend |

*Assumes 3-4 hours/day of focused work*

---

## Backend Changes Needed

You'll need to add/complete these FastAPI endpoints:

```python
# Already exists (partial)
POST /processor/add_metadata  ✅
POST /s3/upload               🚧 (needs completion)

# Need to add
GET  /search                  ❌ (new - calls VectorStoreManager)
GET  /images/presigned-url    ❌ (new - generates presigned URLs)
```

---

## Learning Resources

As you go through each phase:
- **React:** [react.dev](https://react.dev) - Official React documentation
- **TanStack Query:** [tanstack.com/query](https://tanstack.com/query/latest) - React Query docs
- **Tailwind CSS:** [tailwindcss.com](https://tailwindcss.com) - Utility-first CSS framework
- **shadcn/ui:** [ui.shadcn.com](https://ui.shadcn.com) - Component library documentation
- **React Hook Form:** [react-hook-form.com](https://react-hook-form.com) - Form handling
- **TypeScript:** [typescriptlang.org](https://www.typescriptlang.org/docs/) - TypeScript handbook
- **Vite:** [vitejs.dev](https://vitejs.dev) - Build tool documentation

---

## API Integration Strategy

### Type Generation from FastAPI

Generate TypeScript types from your OpenAPI schema:
```bash
npx openapi-typescript-codegen --input http://localhost:8000/openapi.json --output ./src/lib/api
```

### TanStack Query Setup

Match your FastAPI endpoints from CLAUDE.md:
```typescript
// Hook for adding metadata
const useAddMetadata = () => {
  return useMutation({
    mutationFn: (data: MetadataRequest) =>
      api.post('/processor/add_metadata', data),
  });
};

// Hook for searching images
const useSearchImages = (query: string) => {
  return useQuery({
    queryKey: ['search', query],
    queryFn: () => api.get('/search', { params: { query } }),
  });
};
```

### Workflow Mapping to UI

**Upload Flow (matches your CLI workflow):**
1. **Page: Image Selection** → `ImageUploader` component with react-dropzone
2. **Page: Metadata Form** → `MetadataForm` with React Hook Form (brand, materials, description, etc.)
3. **Action: Embed & Upload** → Call `POST /processor/add_metadata` → `POST /s3/upload`
4. **Result: Confirmation** → Show uploaded images with S3 URLs

**Search Flow:**
1. **Component: SearchBar** → Semantic search input
2. **Action: Query** → MCP server or new FastAPI endpoint
3. **Component: Gallery** → Display results with presigned URLs (reuse your `gallery.html` template logic)

---

## Environment Configuration

Create `.env.local` in your frontend project:
```bash
VITE_API_BASE_URL=http://localhost:8000
VITE_S3_BUCKET_URL=https://your-bucket.s3.amazonaws.com
```

Access in code:
```typescript
const API_BASE_URL = import.meta.env.VITE_API_BASE_URL;
```

---

## Key Implementation Notes

1. **Metadata Form:** Map exactly to your `MetadataRequest` model with materials checkbox (Plastic, Metal, etc.)

2. **S3 Upload:** Frontend gets presigned URL from backend, uploads directly to S3 (avoids backend bottleneck)

3. **Gallery Display:** Reuse your existing `templates/gallery.html` logic in React component

4. **Search:** Can call your MCP server via FastAPI proxy endpoint (MCP isn't browser-compatible)

5. **Deployment:** Static build outputs to `dist/`, can be served by FastAPI or separate CDN
