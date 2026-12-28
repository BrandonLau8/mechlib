# Architecture

How mechlib's pieces fit together and how upload, search, and login work.
As of 2026-12-28 (`3197101`). Paths are relative to the repo root.

## Components

The API and the MCP server are two separate entry points to the same database
and image bucket. Both import the core library in `backend/src/mechlib/`, so
search works the same way from either one.

```mermaid
flowchart LR
  subgraph machine["user's machine"]
    fe["Frontend<br/>frontend/src/App.tsx"]
    mcp["MCP server<br/>backend/mcp_server.py"]
  end
  subgraph compose["Docker Compose"]
    api["API<br/>backend/src/api/main.py"]
    pgb["pgbouncer"]
    pg[("PostgreSQL")]
  end
  s3[("S3")]
  emb["Embedding provider"]
  google["Google sign-in"]
  fe -->|"JWT"| api
  fe -->|"presigned URLs"| s3
  fe --> google
  api --> google
  api --> pgb
  mcp --> pgb
  pgb --> pg
  api --> s3
  mcp --> s3
  api --> emb
  mcp --> emb
```

- **Frontend**: React app with Upload, Process, and Search tabs (`frontend/src/App.tsx:99`)
- **API**: FastAPI app; mounts the login and image routes (`backend/src/api/main.py:35`)
- **MCP server**: exposes one tool, `search_images`, to Claude (`backend/mcp_server.py:50`)
- **pgbouncer**: pools database connections; the only database port published to the host (`docker/compose.yaml:31`)
- **PostgreSQL**: one table, `mechlib_images`, holding vectors, metadata, and the keyword index
- **S3**: the image files
- **Embedding provider**: OpenAI, Gemini, or Ollama, picked by `EMBEDDING_PROVIDER` (`backend/config.py:92`)
- **Google sign-in**: issues the ID token that the API checks at login

The core library, used by both entry points:

- `img_processor.py`: writes metadata into image files with ExifTool, and builds the documents to embed
- `s3_store.py`: uploads images and creates presigned URLs
- `vector_store.py`: creates the table and its keyword index, stores documents, and runs hybrid search
- `metadata_fetcher.py`: the `Metadata` object passed between them

Other top-level folders:

- `docker/`: Compose file for the API, pgbouncer, and PostgreSQL
- `terraform/`: EC2 instance, S3 buckets, IAM roles, security group, and secrets
- `backend/.ExifTool_config`: defines the custom XMP tags

## One upload, end to end

An image becomes searchable only after its file is in S3 and its row is in
PostgreSQL. The steps are not one transaction: a failure partway leaves the
earlier steps in place.

```mermaid
sequenceDiagram
  participant F as Frontend
  participant A as API
  participant S as S3
  participant E as Embedding provider
  participant P as PostgreSQL
  F->>A: POST /upload (files)
  A-->>F: temp file paths
  F->>A: POST /process (paths + metadata)
  A->>A: write XMP tags with ExifTool
  A->>S: upload tagged files
  A->>E: embed description + tags
  E-->>A: vectors
  A->>P: insert rows (via pgbouncer)
  A->>A: delete temp files
  A-->>F: S3 URIs
```

- **Two requests**: `Processor` sends the files first, then sends the returned paths with the form values (`frontend/src/components/Processor.tsx:94`, `:126`).
- **Temp storage**: uploads are saved under `/tmp/mechlib_uploads` by their original filename, with any folder part dropped, so two uploads with the same name share a path (`backend/src/api/routers/image.py:158`).
- **Tagging**: ExifTool runs once per file; a non-zero exit is logged, but the file continues to S3 untagged (`backend/src/mechlib/img_processor.py:95`).
- **S3 key**: the filename, or `directory/filename` when a directory is given; the same key overwrites the earlier image (`backend/src/mechlib/s3_store.py:53`).
- **Embedding text**: the description followed by every metadata field (`backend/src/mechlib/img_processor.py:144`).

## Invariants

- **Every image route needs a valid JWT**
  - enforced by: `get_current_user` on each route in `backend/src/api/routers/image.py`
  - why: these routes write to or delete from S3 and PostgreSQL
- **`/process` only touches files saved by `/upload`**
  - enforced by: `backend/src/api/routers/image.py:203`
  - why: it uploads the file and then deletes it, so any other path would expose server files
- **The API won't start with an empty or sample JWT key**
  - enforced by: `backend/src/api/routers/auth.py:42`
  - why: anyone could forge a login signed with a known key
- **A new image's `person` is the signed-in user's email**
  - enforced by: `backend/src/api/routers/image.py:210`, which replaces the form value
  - why: it is the audit trail; `/update-metadata` can still change it later
- **`/upload` accepts only JPG, PNG, and WebP files**
  - enforced by: `backend/src/api/routers/image.py:151`, by file extension
  - why: the extension is all that is known before the file is saved
- **A search returns at most 50 results**
  - enforced by: `backend/src/api/routers/image.py:327`, `backend/mcp_server.py:69`
  - why: keeps queries fast

## Search

```mermaid
flowchart LR
  q["query"] --> v["vector search<br/>top 3 x k"]
  q --> kw["keyword search<br/>top 3 x k"]
  v --> r["re-rank<br/>vector results"]
  kw -->|"boost"| r
  r --> t["keep top k, then<br/>apply threshold"]
  t --> u["add presigned URLs"]
```

**In plain terms:** Searching "red switch" first finds images whose
descriptions mean something similar. Those that also contain the words "red"
and "switch" move up the list. An image that matches only on words, and isn't
among the similar ones, is not returned.

**In detail:**

- **Score**: cosine distance, where 0 is identical and 2 is opposite; lower is better.
- **Boost**: a keyword match lowers the distance by 0.3 divided by its keyword rank (`backend/src/mechlib/vector_store.py:256`).
- **Ignored setting**: `keyword_weight` is accepted by the API and MCP server but has no effect.
- **Keyword index**: a database trigger rebuilds `search_vector` on every insert or update (`backend/src/mechlib/vector_store.py:145`), with a GIN index over it (`:174`).
- **Keyword matching**: uses English word stems and needs every query word to match, across description, brand, person, project, materials, process, and mechanism (`backend/src/mechlib/vector_store.py:125`, `:294`).
- **Semantic only**: `use_hybrid: false` skips the keyword step (`backend/src/api/routers/image.py:333`).
- **Results**: the API returns JSON with presigned URLs that last one hour (`backend/src/mechlib/s3_store.py:45`). The MCP server writes an HTML gallery to `/tmp/mechlib_gallery.html` and returns its path (`backend/mcp_server.py:130`).

Background: [hybrid search explained](explain_hybrid_search.md).

## Login

- **Sign in**: the Frontend gets an ID token from Google sign-in and posts it to `/auth/google` (`frontend/src/contexts/AuthContext.tsx:39`).
- **Check**: the API verifies the token with Google's library, then issues its own JWT, valid for 24 hours by default (`backend/src/api/routers/auth.py:66`).
- **Later requests**: the Frontend keeps the JWT in `localStorage` and sends it as a Bearer token.
- **Who can sign in**: any Google account that the OAuth consent screen allows; the API keeps no allowlist.
- **MCP server**: does not use this login. It connects with its own database and AWS credentials.

## Edit and delete

- **Edit**: `/update-metadata` downloads the image from S3, rewrites its tags, uploads it to the same key, then deletes and re-adds the row so the embedding matches (`backend/src/api/routers/image.py:412`).
- **Delete**: `/delete-image` tries S3 and PostgreSQL independently and reports each result; it fails only if both fail (`backend/src/api/routers/image.py:643`).

## Where it runs

| Piece | Local | AWS (Terraform) |
|---|---|---|
| Frontend | Vite dev server, port 5173 | not deployed |
| API, pgbouncer, PostgreSQL | Docker Compose | same Compose file on one EC2 instance |
| MCP server | started by Claude over stdio | not defined |
| Images | S3 | S3 |
| Secrets | `.env` files | Secrets Manager, copied to `backend/.env` by `deploy.sh` |

- **Connection pooling**: pgbouncer accepts up to 100 clients over 20 PostgreSQL connections, in transaction mode (`docker/pgbouncer.ini`, not in git).
- **Data**: PostgreSQL data lives in the `mechlib_postgres_data` volume, which survives container restarts (`docker/compose.yaml:56`).
- **Code reload**: Compose mounts `backend/` into the API container, which reloads on changes (`docker/compose.yaml:51`).
- **Open ports on EC2**: SSH and pgbouncer only, so the API isn't reachable remotely (`terraform/security_groups.tf:11`).
- **Browser access**: the API accepts browser requests only from port 5173 on localhost (`backend/src/api/main.py:26`).
