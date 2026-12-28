# Google OAuth Authentication Setup Guide

This guide walks you through implementing Google OAuth authentication for mechlib, enabling users to log in with their Google accounts for uploading and managing images.

## Table of Contents

- [Overview](#overview)
- [Prerequisites](#prerequisites)
- [Part 1: Google Cloud Console Setup](#part-1-google-cloud-console-setup)
- [Part 2: Backend Implementation](#part-2-backend-implementation)
- [Part 3: Frontend Implementation](#part-3-frontend-implementation)
- [Part 4: Configuration](#part-4-configuration)
- [Part 5: Testing](#part-5-testing)
- [Troubleshooting](#troubleshooting)
- [Security Considerations](#security-considerations)
- [Resources & Links](#resources--links)

---

## Overview

**What this adds:**
- Users must log in with Google accounts to upload/process images
- JWT-based session management (stateless, scalable)
- Automatic user tracking (person field auto-filled)
- Protected API endpoints

**What doesn't change:**
- Search can remain public or be protected (your choice)
- MCP server still uses read-only database access
- No additional infrastructure costs (Google OAuth is free)

**Architecture Flow:**
```
User → Google Sign-In → Frontend gets ID token → Backend validates with Google →
Backend returns JWT → Frontend includes JWT in API requests → Backend validates JWT
```

---

## Prerequisites

**Required:**
- Google account (for creating OAuth client)
- Existing mechlib installation (backend + frontend)
- Internet access (to reach Google OAuth servers)

**Permissions needed:**
- Google Cloud Console access (free tier is sufficient)
- Ability to create OAuth 2.0 credentials

---

## Part 1: Google Cloud Console Setup

### Step 1.1: Create Google Cloud Project

1. Go to [Google Cloud Console](https://console.cloud.google.com/)
2. Click **Select a project** → **New Project**
3. Enter project name: `mechlib-auth` (or your preference)
4. Click **Create**
5. Wait for project creation, then select it from the dropdown

### Step 1.2: Configure OAuth Consent Screen

1. Go to **APIs & Services** → **OAuth consent screen**
2. Select **Internal** (if using Google Workspace) or **External** (for personal Google accounts)
   - **Internal**: Only users in your Google Workspace organization can log in (recommended for companies)
   - **External**: Anyone with a Google account can log in (requires verification for production)
3. Click **Create**

**Fill in the form:**
- **App name**: `MechLib`
- **User support email**: Your email address
- **App logo**: (optional) Upload your logo
- **Application home page**: `http://YOUR_OFFICE_IP:5173` (or localhost for testing)
- **Authorized domains**: Leave empty for development, add your domain for production
- **Developer contact information**: Your email address

4. Click **Save and Continue**
5. **Scopes**: Click **Add or Remove Scopes**
   - Select: `./auth/userinfo.email`
   - Select: `./auth/userinfo.profile`
   - Select: `openid`
6. Click **Update** → **Save and Continue**
7. **Test users** (External only): Add email addresses of users who can test during development
8. Click **Save and Continue** → **Back to Dashboard**

### Step 1.3: Create OAuth 2.0 Client ID

1. Go to **APIs & Services** → **Credentials**
2. Click **+ Create Credentials** → **OAuth client ID**
3. **Application type**: Select **Web application**
4. **Name**: `MechLib Web Client`

**Authorized JavaScript origins** (add both for development):
```
http://localhost:5173
http://127.0.0.1:5173
```

For production, add:
```
http://YOUR_OFFICE_IP:5173
```

**Authorized redirect URIs**: Leave empty (not needed for frontend OAuth)

5. Click **Create**
6. **Save the Client ID!** You'll see a dialog with:
   - **Client ID**: `xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx.apps.googleusercontent.com`
   - **Client secret**: (you don't need this for frontend-only OAuth)

**IMPORTANT**: Copy the Client ID and save it securely. You'll need it for configuration.

### Step 1.4: Set Publishing Status (External only)

If you selected **External** in Step 1.2:
1. Go to **OAuth consent screen**
2. Click **Publish App** (for testing) or submit for verification (for production >100 users)
3. For development/internal use, testing mode is sufficient

---

## Part 2: Backend Implementation

### Step 2.1: Install Dependencies

```bash
cd backend

# Add OAuth and JWT dependencies
uv add PyJWT cryptography google-auth python-multipart
```

**Dependencies added:**
- `PyJWT`: JWT token creation and validation (actively maintained)
- `cryptography`: Required for PyJWT RSA/ECDSA algorithms
- `google-auth`: Google OAuth ID token verification
- `python-multipart`: Required for FastAPI form parsing

### Step 2.2: Create Auth Module

Create `backend/src/api/auth.py`:

```python
from datetime import datetime, timedelta, timezone
from typing import Optional

import jwt
from jwt.exceptions import InvalidTokenError

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from google.auth.transport import requests
from google.oauth2 import id_token

from config import config

# Security scheme for bearer token
security = HTTPBearer()

# JWT Configuration (loaded from environment)
JWT_SECRET_KEY = config.jwt_secret_key
JWT_ALGORITHM = config.jwt_algorithm
JWT_EXPIRATION_HOURS = config.jwt_expiration_hours
GOOGLE_CLIENT_ID = config.google_client_id


def verify_google_token(token: str) -> dict:
    """
    Verify Google OAuth ID token and return user info.

    Args:
        token: Google ID token from frontend

    Returns:
        dict with user info: { 'email': '...', 'name': '...', 'picture': '...' }

    Raises:
        HTTPException: If token is invalid
    """
    try:
        # Verify token with Google
        idinfo = id_token.verify_oauth2_token(
            token,
            requests.Request(),
            GOOGLE_CLIENT_ID
        )

        # Verify issuer
        if idinfo['iss'] not in ['accounts.google.com', 'https://accounts.google.com']:
            raise ValueError('Invalid issuer')

        # Extract user info
        return {
            'email': idinfo['email'],
            'name': idinfo.get('name', ''),
            'picture': idinfo.get('picture', ''),
            'email_verified': idinfo.get('email_verified', False)
        }

    except ValueError as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Invalid Google token: {str(e)}"
        )


def create_access_token(email: str, name: str) -> str:
    """
    Create JWT access token for authenticated user.

    Args:
        email: User's email address
        name: User's display name

    Returns:
        JWT token string
    """
    # Token expiration time (timezone-aware)
    now = datetime.now(timezone.utc)
    expire = now + timedelta(hours=JWT_EXPIRATION_HOURS)

    # Token payload
    to_encode = {
        'sub': email,  # Subject (user identifier)
        'name': name,
        'exp': expire,
        'iat': now  # Issued at
    }

    # Create JWT
    encoded_jwt = jwt.encode(to_encode, JWT_SECRET_KEY, algorithm=JWT_ALGORITHM)
    return encoded_jwt


def get_current_user(credentials: HTTPAuthorizationCredentials = Depends(security)) -> dict:
    """
    Dependency to validate JWT and get current user.

    Usage in FastAPI endpoints:
        @app.get("/protected")
        def protected_route(user: dict = Depends(get_current_user)):
            return {"email": user["email"]}

    Args:
        credentials: HTTP Authorization header (Bearer token)

    Returns:
        dict with user info: { 'email': '...', 'name': '...' }

    Raises:
        HTTPException: If token is invalid or expired
    """
    token = credentials.credentials

    try:
        # Decode JWT
        payload = jwt.decode(token, JWT_SECRET_KEY, algorithms=[JWT_ALGORITHM])
        email: str = payload.get("sub")
        name: str = payload.get("name", "")

        if email is None:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid authentication token"
            )

        return {"email": email, "name": name}

    except InvalidTokenError as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Invalid authentication token: {str(e)}"
        )
```

### Step 2.3: Update Configuration

Edit `backend/config.py` to add JWT and Google OAuth settings:

```python
# Add these imports at the top
import os
from dotenv import load_dotenv

load_dotenv()

# Add these properties to the Config class:

@property
def google_client_id(self) -> str:
    """Google OAuth Client ID"""
    return os.getenv("GOOGLE_CLIENT_ID", "")

@property
def jwt_secret_key(self) -> str:
    """JWT secret key for signing tokens"""
    return os.getenv("JWT_SECRET_KEY", "")

@property
def jwt_algorithm(self) -> str:
    """JWT algorithm"""
    return os.getenv("JWT_ALGORITHM", "HS256")

@property
def jwt_expiration_hours(self) -> int:
    """JWT token expiration in hours"""
    return int(os.getenv("JWT_EXPIRATION_HOURS", "24"))
```

### Step 2.4: Add Auth Endpoints

Edit `backend/src/api/main.py`:

**Add imports at the top:**
```python
from pydantic import BaseModel
from src.api.auth import verify_google_token, create_access_token, get_current_user
```

**Add request/response models after existing models:**
```python
class GoogleAuthRequest(BaseModel):
    """Request for Google OAuth authentication"""
    id_token: str  # Google ID token from frontend

class GoogleAuthResponse(BaseModel):
    """Response for Google OAuth authentication"""
    access_token: str
    token_type: str = "bearer"
    email: str
    name: str
    picture: str

class UserInfoResponse(BaseModel):
    """Response for user info endpoint"""
    email: str
    name: str
```

**Add auth endpoints before existing endpoints:**
```python
@app.post("/auth/google", response_model=GoogleAuthResponse)
def google_auth(request: GoogleAuthRequest):
    """
    Authenticate user with Google OAuth ID token.

    Frontend flow:
    1. User clicks "Sign in with Google"
    2. Frontend receives Google ID token
    3. Frontend sends token to this endpoint
    4. Backend validates token with Google
    5. Backend returns JWT for subsequent requests

    Args:
        request: GoogleAuthRequest with id_token

    Returns:
        GoogleAuthResponse with JWT access token
    """
    # Verify Google token and get user info
    user_info = verify_google_token(request.id_token)

    # Create JWT access token
    access_token = create_access_token(
        email=user_info['email'],
        name=user_info['name']
    )

    return GoogleAuthResponse(
        access_token=access_token,
        email=user_info['email'],
        name=user_info['name'],
        picture=user_info['picture']
    )


@app.get("/auth/me", response_model=UserInfoResponse)
def get_user_info(user: dict = Depends(get_current_user)):
    """
    Get current authenticated user info.

    Requires: Authorization header with Bearer token

    Returns:
        UserInfoResponse with user email and name
    """
    return UserInfoResponse(
        email=user['email'],
        name=user['name']
    )
```

### Step 2.5: Protect Existing Endpoints

**Option A: Protect /upload and /process only (recommended)**

```python
# Update /upload endpoint signature
@app.post("/upload", response_model=ImageDiscoveryResponse)
async def upload_images(
    files: list[UploadFile] = File(...),
    directory: Optional[str] = None,
    user: dict = Depends(get_current_user)  # ADD THIS
):
    # ... existing code unchanged

# Update /process endpoint signature
@app.post("/process", response_model=ProcessResponse)
def process_images(
    request: ProcessRequest,
    user: dict = Depends(get_current_user)  # ADD THIS
):
    # Auto-fill person field with authenticated user
    # Add this after line 226 (where you validate paths):

    # Override person field with authenticated user email
    request.person = user['email']

    # ... rest of existing code unchanged
```

**Option B: Protect all endpoints (stricter)**

Add `user: dict = Depends(get_current_user)` to:
- `/upload`
- `/process`
- `/search`
- `/update-metadata`
- `/delete-image`

### Step 2.6: Update CORS Configuration

In `backend/src/api/main.py`, replace the CORS middleware configuration (around line 19):

```python
# Configure CORS - BEFORE (insecure):
# app.add_middleware(
#     CORSMiddleware,
#     allow_origins=["*"],
#     allow_credentials=False,
#     ...
# )

# Configure CORS - AFTER (secure):
app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:5173",  # Vite dev server
        "http://127.0.0.1:5173",  # Alternative localhost
        # Add your office IP for production:
        # "http://YOUR_OFFICE_IP:5173",
    ],
    allow_credentials=True,  # Required for Authorization headers
    allow_methods=["*"],
    allow_headers=["*"],
)
```

---

## Part 3: Frontend Implementation

### Step 3.1: Install Dependencies

```bash
cd frontend

# Add Google OAuth library
npm install @react-oauth/google
```

### Step 3.2: Create Auth Context

Create `frontend/src/contexts/AuthContext.tsx`:

**Note:** This implementation exports `AuthProvider` as default and `useAuth` as a named export.

```typescript
import { createContext, useContext, useState, useEffect, type ReactNode } from 'react'

interface User {
  email: string
  name: string
  picture: string
}

interface AuthContextType {
  user: User | null
  isAuthenticated: boolean
  login: (googleToken: string) => Promise<void>
  logout: () => void
  getAuthHeaders: () => Record<string, string>
}

const AuthContext = createContext<AuthContextType | undefined>(undefined)

const API_URL = import.meta.env.VITE_API_BASE_URL || 'http://localhost:8000'

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null)
  const [accessToken, setAccessToken] = useState<string | null>(null)

  // Load user from localStorage on mount
  useEffect(() => {
    const storedToken = localStorage.getItem('access_token')
    const storedUser = localStorage.getItem('user')

    if (storedToken && storedUser) {
      setAccessToken(storedToken)
      setUser(JSON.parse(storedUser))
    }
  }, [])

  const login = async (googleToken: string) => {
    try {
      // Send Google token to backend
      const response = await fetch(`${API_URL}/auth/google`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ id_token: googleToken }),
      })

      if (!response.ok) {
        throw new Error('Authentication failed')
      }

      const data = await response.json()

      // Store token and user info
      setAccessToken(data.access_token)
      setUser({
        email: data.email,
        name: data.name,
        picture: data.picture,
      })

      // Persist to localStorage
      localStorage.setItem('access_token', data.access_token)
      localStorage.setItem('user', JSON.stringify({
        email: data.email,
        name: data.name,
        picture: data.picture,
      }))

    } catch (error) {
      console.error('Login error:', error)
      throw error
    }
  }

  const logout = () => {
    setAccessToken(null)
    setUser(null)
    localStorage.removeItem('access_token')
    localStorage.removeItem('user')
  }

  const getAuthHeaders = () => {
    if (!accessToken) {
      return {}
    }
    return {
      'Authorization': `Bearer ${accessToken}`
    }
  }

  return (
    <AuthContext.Provider
      value={{
        user,
        isAuthenticated: !!user,
        login,
        logout,
        getAuthHeaders,
      }}
    >
      {children}
    </AuthContext.Provider>
  )
}

export default AuthProvider

export function useAuth() {
  const context = useContext(AuthContext)
  if (context === undefined) {
    throw new Error('useAuth must be used within AuthProvider')
  }
  return context
}
```

### Step 3.3: Create Login Component

Create `frontend/src/components/Login.tsx`:

```typescript
import { GoogleLogin, type CredentialResponse } from '@react-oauth/google'
import { useAuth } from '@/contexts/AuthContext'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { useState } from 'react'

export function Login() {
  const { login } = useAuth()
  const [error, setError] = useState<string | null>(null)
  const [isLoading, setIsLoading] = useState(false)

  const handleSuccess = async (credentialResponse: CredentialResponse) => {
    if (!credentialResponse.credential) {
      setError('No credential received from Google')
      return
    }

    setIsLoading(true)
    setError(null)

    try {
      await login(credentialResponse.credential)
      // AuthContext will update and App will re-render
    } catch (err) {
      setError('Failed to authenticate. Please try again.')
      console.error('Login failed:', err)
    } finally {
      setIsLoading(false)
    }
  }

  const handleError = () => {
    setError('Google Sign-In failed. Please try again.')
  }

  return (
    <div className="min-h-screen flex items-center justify-center bg-background">
      <Card className="w-full max-w-md mx-4">
        <CardHeader className="text-center">
          <CardTitle className="text-2xl">Welcome to MechLib</CardTitle>
          <CardDescription>
            Sign in with your Google account to upload and manage images
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {error && (
            <div className="bg-destructive/10 border border-destructive text-destructive px-4 py-3 rounded">
              {error}
            </div>
          )}

          <div className="flex justify-center">
            {isLoading ? (
              <div className="text-muted-foreground">Signing in...</div>
            ) : (
              <GoogleLogin
                onSuccess={handleSuccess}
                onError={handleError}
                useOneTap
                theme="filled_blue"
                size="large"
                text="signin_with"
              />
            )}
          </div>

          <div className="text-xs text-muted-foreground text-center">
            By signing in, you agree to use this application for authorized image management only.
          </div>
        </CardContent>
      </Card>
    </div>
  )
}
```

### Step 3.4: Update App.tsx

Replace the entire `frontend/src/App.tsx` content:

```typescript
import './App.css'
import { ImageUploader } from "./components/ImageUploader"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs.tsx"
import { Processor } from "@/components/Processor.tsx"
import { useState } from "react"
import { ThemeProvider } from "@/components/theme-provider.tsx"
import { SearchComponent } from "@/components/SearchComponent.tsx"
import { type GalleryImage } from "@/components/Gallery.tsx"
import { GoogleOAuthProvider } from '@react-oauth/google'
import AuthProvider, { useAuth } from '@/contexts/AuthContext'
import { Login } from '@/components/Login'
import { Button } from '@/components/ui/button'
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar'
import { LogOut } from 'lucide-react'

const GOOGLE_CLIENT_ID = import.meta.env.VITE_GOOGLE_CLIENT_ID || ''

// Separate component that uses useAuth (must be inside AuthProvider)
function AppContent() {
  const { isAuthenticated, user, logout } = useAuth()
  const [files, setFiles] = useState<File[]>([])
  const [activeTab, setActiveTab] = useState("upload")

  // Form state - persists across tab switches
  const [description, setDescription] = useState("")
  const [brand, setBrand] = useState("")
  const [materials, setMaterials] = useState<string[]>([])
  const [process, setProcess] = useState<string[]>([])
  const [mechanism, setMechanism] = useState("")
  const [project, setProject] = useState("")
  const [person, setPerson] = useState("")

  // Search state - persists across tab switches
  const [searchQuery, setSearchQuery] = useState("")
  const [searchK, setSearchK] = useState(10)
  const [searchScoreThreshold, setSearchScoreThreshold] = useState(1.0)
  const [searchResults, setSearchResults] = useState<GalleryImage[]>([])
  const [searchMessage, setSearchMessage] = useState<string | null>(null)
  const [searchTotalCount, setSearchTotalCount] = useState(0)
  const [searchFilteredCount, setSearchFilteredCount] = useState(0)

  const clearFiles = () => {
    setFiles([])
    setActiveTab("upload")
  }

  const clearForm = () => {
    setDescription("")
    setBrand("")
    setMaterials([])
    setProcess([])
    setMechanism("")
    setProject("")
    setPerson("")
  }

  // Show login page if not authenticated
  if (!isAuthenticated) {
    return <Login />
  }

  return (
    <div>
      {/* User info header - sticky with blur effect */}
      <header className="sticky top-0 z-50 w-full border-b bg-background/95 backdrop-blur supports-[backdrop-filter]:bg-background/60">
        <div className="container flex h-16 items-center justify-between px-6">
          <div className="flex items-center gap-4">
            <h1 className="text-xl font-semibold tracking-tight">MechLib</h1>
          </div>

          <div className="flex items-center gap-4">
            <div className="flex items-center gap-3">
              <Avatar className="h-9 w-9 ring-2 ring-border">
                <AvatarImage src={user?.picture} alt={user?.name} />
                <AvatarFallback className="bg-primary/10 text-primary font-medium">
                  {user?.name?.charAt(0).toUpperCase()}
                </AvatarFallback>
              </Avatar>
              <div className="hidden sm:block">
                <div className="text-sm font-medium leading-none">{user?.name}</div>
                <div className="text-xs text-muted-foreground mt-1">{user?.email}</div>
              </div>
            </div>
            <Button
              variant="outline"
              size="sm"
              onClick={logout}
              className="gap-2"
            >
              <LogOut className="h-4 w-4" />
              Sign Out
            </Button>
          </div>
        </div>
      </header>

      {/* Main content with tabs */}
      <Tabs value={activeTab} onValueChange={setActiveTab} className="container px-6 pt-6">
        <TabsList>
          <TabsTrigger value="upload">Upload</TabsTrigger>
          <TabsTrigger value="process">Process ({files.length})</TabsTrigger>
          <TabsTrigger value="search">Search</TabsTrigger>
        </TabsList>
        <TabsContent value="upload">
          <ImageUploader files={files} setFiles={setFiles} />
        </TabsContent>
        <TabsContent value="process">
          <Processor
            files={files}
            onSuccess={clearFiles}
            description={description}
            setDescription={setDescription}
            brand={brand}
            setBrand={setBrand}
            materials={materials}
            setMaterials={setMaterials}
            process={process}
            setProcess={setProcess}
            mechanism={mechanism}
            setMechanism={setMechanism}
            project={project}
            setProject={setProject}
            person={person}
            setPerson={setPerson}
            onFormClear={clearForm}
          />
        </TabsContent>
        <TabsContent value="search">
          <SearchComponent
            query={searchQuery}
            setQuery={setSearchQuery}
            k={searchK}
            setK={setSearchK}
            scoreThreshold={searchScoreThreshold}
            setScoreThreshold={setSearchScoreThreshold}
            results={searchResults}
            setResults={setSearchResults}
            searchMessage={searchMessage}
            setSearchMessage={setSearchMessage}
            totalCount={searchTotalCount}
            setTotalCount={setSearchTotalCount}
            filteredCount={searchFilteredCount}
            setFilteredCount={setSearchFilteredCount}
          />
        </TabsContent>
      </Tabs>
    </div>
  )
}

function App() {
  return (
    <GoogleOAuthProvider clientId={GOOGLE_CLIENT_ID}>
      <AuthProvider>
        <ThemeProvider defaultTheme="dark" storageKey="vite-ui-theme">
          <AppContent />
        </ThemeProvider>
      </AuthProvider>
    </GoogleOAuthProvider>
  )
}

export default App
```

**UI Improvements in this implementation:**
- ✅ **Sticky header** with backdrop blur effect for modern glass-morphism look
- ✅ **Avatar component** with fallback (shows first letter if no profile picture)
- ✅ **Responsive design** - hides user name/email on small screens (sm:block)
- ✅ **LogOut icon** from lucide-react for better visual clarity
- ✅ **Container and padding** for consistent spacing throughout the app
- ✅ **Ring border** on avatar for visual polish
- ✅ **Default search score threshold** set to 1.0 (less strict filtering)

**Note:** This implementation uses shadcn/ui's Avatar component. If you haven't installed it:
```bash
npx shadcn@latest add avatar
```

### Step 3.5: Update Processor Component

Edit `frontend/src/components/Processor.tsx`:

**Add import at the top:**
```typescript
import { useAuth } from '@/contexts/AuthContext'
```

**Inside the Processor function, add after the useState declarations (around line 54):**
```typescript
const { getAuthHeaders } = useAuth()
```

**Update the fetch calls to include auth headers:**

In the `/upload` fetch (around line 93):
```typescript
const uploadResponse = await fetch(`${apiUrl}/upload`, {
    method: 'POST',
    body: formData,
    headers: {
        ...getAuthHeaders(),  // ADD THIS LINE
    },
    signal: controller.signal,
})
```

In the `/process` fetch (around line 121):
```typescript
const processResponse = await fetch(`${apiUrl}/process`, {
    method: 'POST',
    headers: {
        'Content-Type': 'application/json',
        ...getAuthHeaders(),  // ADD THIS LINE
    },
    body: JSON.stringify(processPayload),
    signal: controller.signal,
})
```

### Step 3.6: Update Search Component (Optional)

If you want to protect search endpoints, edit `frontend/src/components/SearchComponent.tsx`:

**Add import:**
```typescript
import { useAuth } from '@/contexts/AuthContext'
```

**Add auth headers to search fetch calls the same way as Processor.tsx**

---

## Part 4: Configuration

### Step 4.1: Backend Environment Variables

Edit `backend/.env`:

```bash
# Add these new variables:

# Google OAuth
GOOGLE_CLIENT_ID=xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx.apps.googleusercontent.com

# JWT Configuration
JWT_SECRET_KEY=your-secret-key-here-generate-with-openssl-rand-hex-32
JWT_ALGORITHM=HS256
JWT_EXPIRATION_HOURS=24
```

**Generate secure JWT secret:**
```bash
# Run this command to generate a secure random key:
openssl rand -hex 32

# Copy the output and paste as JWT_SECRET_KEY value
```

**IMPORTANT**:
- Replace `GOOGLE_CLIENT_ID` with your actual Client ID from Part 1
- Never commit `.env` to git (verify it's in `.gitignore`)

### Step 4.2: Frontend Environment Variables

Create or edit `frontend/.env.local`:

```bash
# API endpoint
VITE_API_BASE_URL=http://localhost:8000

# Google OAuth Client ID (same as backend)
VITE_GOOGLE_CLIENT_ID=xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx.apps.googleusercontent.com
```

**For production** (running on office computer):
```bash
VITE_API_BASE_URL=http://YOUR_OFFICE_IP:8000
VITE_GOOGLE_CLIENT_ID=xxxxxxxxxxxx-xxxxxxxxxxxxxxxxxxxxxxxx.apps.googleusercontent.com
```

**IMPORTANT**: Replace with your actual Client ID from Part 1

---

## Part 5: Testing

### Step 5.1: Start Backend

```bash
cd backend
source .venv/bin/activate

# Verify environment variables are loaded
python -c "from config import config; print(f'Google Client ID: {config.google_client_id[:20]}...')"

# Start FastAPI server
uvicorn src.api.main:app --host 0.0.0.0 --port 8000 --reload
```

**Expected output:**
```
INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
INFO:     Started reloader process
```

### Step 5.2: Start Frontend

```bash
cd frontend

# Verify environment variable
echo $VITE_GOOGLE_CLIENT_ID

# Start Vite dev server
npm run dev
```

**Expected output:**
```
  VITE v7.x.x  ready in xxx ms

  ➜  Local:   http://localhost:5173/
  ➜  Network: http://YOUR_IP:5173/
```

### Step 5.3: Test Authentication Flow

1. **Open browser**: Navigate to `http://localhost:5173`
2. **Login page**: You should see the Google Sign-In button
3. **Click "Sign in with Google"**: Google popup appears
4. **Select account**: Choose your Google account
5. **Grant permissions**: Allow access to email and profile
6. **Redirect**: You should be logged in and see the main app with user info header
7. **Verify user info**: Your name and email should appear in the top-right

### Step 5.4: Test Protected Endpoints

**Test upload (requires auth):**
1. Go to **Upload** tab
2. Drag and drop an image
3. Switch to **Process** tab
4. Fill in metadata (description is required)
5. Notice: **Person field is auto-filled with your email** (backend behavior)
6. Click **Process Images**
7. Should succeed if authentication is working

**Test without auth (should fail):**
1. Open browser DevTools → Console
2. Logout by clicking "Sign Out"
3. Try to upload using direct API call:
   ```javascript
   fetch('http://localhost:8000/upload', {
     method: 'POST',
     body: new FormData()
   }).then(r => r.json()).then(console.log)
   ```
4. **Expected error**: `401 Unauthorized` or authentication error

**Test with auth (should succeed):**
1. Login again
2. Open DevTools → Application → Local Storage
3. Verify `access_token` exists
4. Try the same fetch call with token:
   ```javascript
   const token = localStorage.getItem('access_token')
   fetch('http://localhost:8000/upload', {
     method: 'POST',
     headers: { 'Authorization': `Bearer ${token}` },
     body: new FormData()
   }).then(r => r.json()).then(console.log)
   ```
5. **Expected**: Different error (400 bad request due to empty FormData, but NOT 401)

### Step 5.5: Test Backend Endpoints Directly

**Test /auth/google endpoint:**
```bash
# This will fail because you need a real Google ID token
# Just verify the endpoint exists:
curl -X POST http://localhost:8000/auth/google \
  -H "Content-Type: application/json" \
  -d '{"id_token": "fake-token"}'

# Expected: 401 error with "Invalid Google token" message
```

**Test /auth/me endpoint:**
```bash
# Get token from frontend (DevTools → Local Storage → access_token)
export TOKEN="your-jwt-token-here"

curl http://localhost:8000/auth/me \
  -H "Authorization: Bearer $TOKEN"

# Expected: {"email": "your-email@gmail.com", "name": "Your Name"}
```

### Step 5.6: Verify Auto-fill Person Field

1. Login to frontend
2. Upload an image
3. Go to Process tab
4. Fill in metadata
5. **Check**: Person field should be pre-filled with your email (you can't change it in the UI, but backend will override it)
6. Process images
7. Search for the image in Search tab
8. **Verify**: Person field in results matches your authenticated email

---

## Troubleshooting

### Issue: "Google Sign-In button not appearing"

**Possible causes:**
1. `VITE_GOOGLE_CLIENT_ID` not set in `frontend/.env.local`
2. Google Client ID is invalid
3. Authorized JavaScript origins not configured correctly

**Solution:**
```bash
# Verify environment variable
cd frontend
cat .env.local | grep VITE_GOOGLE_CLIENT_ID

# Restart frontend after changing .env.local
npm run dev
```

### Issue: "Invalid Google token" error after login

**Possible causes:**
1. Backend `GOOGLE_CLIENT_ID` doesn't match frontend
2. Network issues reaching Google servers
3. OAuth consent screen not properly configured

**Solution:**
```bash
# Verify backend and frontend use same Client ID
cd backend && grep GOOGLE_CLIENT_ID .env
cd frontend && grep VITE_GOOGLE_CLIENT_ID .env.local

# Verify OAuth consent screen is configured in Google Cloud Console
# (see Part 1, Step 1.2)
```

### Issue: "401 Unauthorized" when uploading images

**Possible causes:**
1. JWT token expired (default: 24 hours)
2. JWT secret key mismatch
3. Token not included in request headers

**Solution:**
```bash
# Check token in browser DevTools:
# Application → Local Storage → access_token

# If expired, logout and login again

# Verify auth headers are added in Processor.tsx (see Part 3.5)
```

### Issue: "CORS error" in browser console

**Possible causes:**
1. Frontend origin not in `allow_origins` list (backend)
2. `allow_credentials=True` not set

**Solution:**
Edit `backend/src/api/main.py`:
```python
allow_origins=[
    "http://localhost:5173",
    "http://127.0.0.1:5173",
    # Add your IP if accessing from network
],
allow_credentials=True,  # Must be True for auth
```

### Issue: "Person field not auto-filling"

**Possible causes:**
1. Backend not overriding `request.person` field
2. User email not in JWT payload

**Solution:**
Check `backend/src/api/main.py` in `/process` endpoint:
```python
def process_images(
    request: ProcessRequest,
    user: dict = Depends(get_current_user)
):
    # ... validate paths ...

    # ADD THIS LINE:
    request.person = user['email']

    # ... rest of code ...
```

### Issue: Frontend shows login page even after successful authentication

**Possible causes:**
1. `localStorage` not persisting
2. `AuthContext` not loading saved token

**Solution:**
1. Check browser DevTools → Application → Local Storage
2. Verify `access_token` and `user` keys exist
3. Try hard refresh: Ctrl+Shift+R (Windows/Linux) or Cmd+Shift+R (Mac)
4. Check `AuthContext.tsx` useEffect is loading from localStorage

### Issue: "Module not found" errors in backend

**Possible causes:**
1. Dependencies not installed
2. Virtual environment not activated

**Solution:**
```bash
cd backend
source .venv/bin/activate
uv sync  # Re-install dependencies
```

### Issue: Testing mode shows "This app isn't verified" warning

**This is normal for development!**

**Solutions:**
- **For development**: Click "Advanced" → "Go to MechLib (unsafe)"
- **For production**:
  - Use "Internal" OAuth consent screen (Google Workspace only)
  - Or submit app for verification (requires domain ownership)

---

## Security Considerations

### What This Implementation Provides

✅ **Authentication**: Users must prove identity via Google
✅ **Session Management**: JWT tokens expire after 24 hours
✅ **Protected Endpoints**: Only authenticated users can upload/process
✅ **User Tracking**: Automatic logging of who uploaded what
✅ **Stateless**: No server-side session storage needed

### What This Doesn't Provide

❌ **Authorization**: All authenticated users have same permissions (no admin role)
❌ **Multi-tenancy**: Users can see all images in search (no user-specific filtering)
❌ **Rate limiting**: No protection against abuse
❌ **Refresh tokens**: Users must re-login after 24 hours
❌ **MCP authentication**: MCP server still uses read-only DB access

### Security Best Practices

**DO:**
- ✅ Use HTTPS in production (configure reverse proxy)
- ✅ Keep `JWT_SECRET_KEY` secure and never commit to git
- ✅ Set short JWT expiration (24 hours or less)
- ✅ Use "Internal" OAuth consent screen if using Google Workspace
- ✅ Regularly rotate JWT secret key (requires all users to re-login)
- ✅ Monitor Google Cloud Console for suspicious activity

**DON'T:**
- ❌ Don't set `allow_origins=["*"]` in production
- ❌ Don't share JWT tokens between users
- ❌ Don't log JWT tokens or Google tokens
- ❌ Don't use Google Client Secret in frontend (not needed for ID token flow)
- ❌ Don't disable `email_verified` check in production

### Production Deployment Checklist

Before deploying to production:

- [ ] Change `allow_origins` to specific IPs/domains (not `["*"]`)
- [ ] Generate new JWT secret with `openssl rand -hex 32`
- [ ] Verify `.env` and `.env.local` are in `.gitignore`
- [ ] Set OAuth consent screen to "Internal" (Google Workspace) or submit for verification
- [ ] Update authorized JavaScript origins in Google Cloud Console
- [ ] Test logout/login flow
- [ ] Set up HTTPS with reverse proxy (nginx/caddy)
- [ ] Configure JWT expiration based on your security requirements
- [ ] Document which Google accounts should have access

---

## Additional Features (Optional)

### Feature 1: Remember Me (Longer Sessions)

Increase JWT expiration for convenience:

```bash
# In backend/.env
JWT_EXPIRATION_HOURS=168  # 7 days
```

**Trade-off**: Longer sessions = less security

### Feature 2: Admin Role

Add role-based access control:

1. Create `backend/users.json`:
   ```json
   {
     "admins": ["admin@example.com"],
     "users": ["*"]
   }
   ```

2. Update `get_current_user` dependency:
   ```python
   def get_current_admin(user: dict = Depends(get_current_user)):
       if user['email'] not in load_admins():
           raise HTTPException(403, "Admin access required")
       return user
   ```

3. Protect `/delete-image` and `/update-metadata`:
   ```python
   @app.delete("/delete-image")
   def delete_image(request: DeleteImageRequest, user: dict = Depends(get_current_admin)):
       ...
   ```

### Feature 3: User Filtering in Search

Show "My Images" filter:

1. Add checkbox in `SearchComponent.tsx`:
   ```typescript
   const [myImagesOnly, setMyImagesOnly] = useState(false)
   ```

2. Filter results client-side:
   ```typescript
   const filteredResults = myImagesOnly
     ? results.filter(r => r.person === user?.email)
     : results
   ```

Or add backend filtering:
```python
@app.post("/search")
def search_images(
    request: SearchRequest,
    user: dict = Depends(get_current_user),
    my_images_only: bool = False
):
    # ... perform search ...

    if my_images_only:
        filtered_results = [
            (doc, score) for doc, score in results
            if doc.metadata.get('person') == user['email']
        ]
    # ...
```

### Feature 4: Refresh Tokens

Implement automatic token refresh:

1. Backend: Issue refresh token on login (longer expiration)
2. Frontend: Store refresh token securely
3. Frontend: When access token expires, use refresh token to get new access token
4. Backend: Add `/auth/refresh` endpoint

**Implementation guide**: See [JWT with FastAPI docs](https://fastapi.tiangolo.com/tutorial/security/oauth2-jwt/)

---

## Resources & Links

### Official Documentation

**Google Cloud & OAuth:**
- [Google Cloud Console](https://console.cloud.google.com/) - Create OAuth credentials and manage projects
- [Google Identity Services (GIS)](https://developers.google.com/identity/gsi/web) - Official Google Sign-In documentation
- [Google OAuth 2.0 Guide](https://developers.google.com/identity/protocols/oauth2) - Understanding OAuth flow
- [Google Identity Platform](https://cloud.google.com/identity-platform/docs) - Identity and access management

**Backend Libraries:**
- [FastAPI Security Tutorial](https://fastapi.tiangolo.com/tutorial/security/) - Security patterns and OAuth2
- [FastAPI OAuth2 with JWT](https://fastapi.tiangolo.com/tutorial/security/oauth2-jwt/) - JWT implementation guide
- [PyJWT Documentation](https://pyjwt.readthedocs.io/) - JWT library for Python (actively maintained)
- [google-auth Python Library](https://google-auth.readthedocs.io/) - Google authentication library

**Frontend Libraries:**
- [@react-oauth/google](https://www.npmjs.com/package/@react-oauth/google) - React Google OAuth library (npm)
- [@react-oauth/google GitHub](https://github.com/MomenSherif/react-oauth) - Source code and examples
- [React Context API](https://react.dev/reference/react/createContext) - State management pattern used

### Tools & Utilities

**Security:**
- [JWT.io](https://jwt.io/) - Decode and inspect JWT tokens
- [OpenSSL](https://www.openssl.org/) - Generate secure keys (`openssl rand -hex 32`)

**Testing:**
- [Postman](https://www.postman.com/) - API testing tool
- [curl Documentation](https://curl.se/docs/) - Command-line HTTP client

### Additional Resources

**Google OAuth Setup:**
- [OAuth 2.0 Scopes](https://developers.google.com/identity/protocols/oauth2/scopes) - Available permission scopes
- [OAuth Consent Screen](https://support.google.com/cloud/answer/10311615) - Configuration guide
- [Authorized Domains](https://support.google.com/cloud/answer/6158849) - Domain verification

**Security Best Practices:**
- [OWASP Authentication Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html)
- [JWT Best Practices](https://datatracker.ietf.org/doc/html/rfc8725) - RFC 8725

---

## Next Steps

After completing this guide:

1. **Test thoroughly**: Try all workflows (upload, process, search)
2. **Document for team**: Share Google account requirements with users
3. **Plan rollout**: Decide on Internal vs External OAuth consent screen
4. **Monitor usage**: Check Google Cloud Console for API usage
5. **Consider enhancements**: Role-based access, user filtering, etc.

**Questions or issues?**
- Check [Troubleshooting](#troubleshooting) section
- Review Google OAuth docs: https://developers.google.com/identity/gsi/web
- Review FastAPI security: https://fastapi.tiangolo.com/tutorial/security/

---

**Cost Impact**: $0/month (Google OAuth is free, JWT is server-side only)

**Maintenance**: Minimal (Google handles identity, JWT is stateless)

**User Experience**: One-click login, automatic user tracking, secure access control
