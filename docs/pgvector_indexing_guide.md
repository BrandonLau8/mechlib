# pgvector Indexing Guide

**Optimize search performance with HNSW and metadata indexes**

This guide walks you through adding database indexes to improve search performance as your image library grows. These changes are **non-destructive** - no data loss, no database recreation required.

---

## Table of Contents

1. [Overview](#overview)
2. [Application Features Required](#application-features-required)
3. [When to Add Indexes](#when-to-add-indexes)
4. [Index Types Explained](#index-types-explained)
5. [Pre-Migration Checklist](#pre-migration-checklist)
6. [Migration Steps](#migration-steps)
7. [Verification](#verification)
8. [Performance Testing](#performance-testing)
9. [Rollback Procedures](#rollback-procedures)
10. [Troubleshooting](#troubleshooting)

---

## Overview

### What Should You Add Now?

**Immediate (Current Features):**
1. **HNSW Index** - Speeds up semantic search (10-100x faster) ✅ **Add Now**
2. **search_vector GIN Index** - Already created automatically in code ✅

**Future (When You Build Filtering Features):**
3. **Metadata Indexes** - Would speed up filtering by brand, materials, etc. ❌ **Not Needed Yet**

### What Won't Change?

- ✅ Your data stays intact
- ✅ Database stays online during migration
- ✅ Existing queries still work
- ✅ No application code changes needed for HNSW index

### Expected Performance Improvements (Current Features)

**For semantic/hybrid search (what you use now):**

| Dataset Size | Before HNSW | After HNSW |
|--------------|-------------|------------|
| 1k images    | 20ms        | 10ms       |
| 10k images   | 100ms       | 15ms       |
| 50k images   | 500ms       | 30ms       |
| 100k images  | 1000ms      | 50ms       |

**Note:** Metadata indexes would provide additional 2-3x speedup for filtering queries, but only if you implement filtering features.

---

## Application Features Required

> **TL;DR:** You only need to add the HNSW index in init.sql. The keyword search GIN index is already created automatically by your code!

### Current Features (Already Working)

Your application currently supports:

1. **Semantic Search** - Uses HNSW index (needed ✅)
   ```python
   # /search endpoint
   results = vector_manager.similarity_search_with_score(query, k)
   ```

2. **Keyword Search** - Uses search_vector GIN index (created in code ✅)
   ```python
   # Used in hybrid_search()
   keyword_results = self._keyword_search(query, k)
   ```

**Required Indexes:**
- ✅ HNSW index on `embedding` column (add in init.sql)
- ✅ GIN index on `search_vector` column (auto-created by VectorStoreManager)

---

### What Your Code Does Automatically

**Your `VectorStoreManager._init_fulltext_search()` already creates the search_vector GIN index!**

When the vector store is initialized, this code runs automatically:

```python
# From backend/src/mechlib/vector_store.py (lines 70-176)

def _init_fulltext_search(self):
    """Add full-text search column and index for keyword search."""

    # Step 1: Add search_vector column
    cur.execute(f"""
        ALTER TABLE {self.TABLE_NAME}
        ADD COLUMN IF NOT EXISTS search_vector tsvector;
    """)

    # Step 2: Create trigger function that auto-updates search_vector
    cur.execute(f"""
        CREATE OR REPLACE FUNCTION mechlib_images_search_update()
        RETURNS trigger AS $$
        BEGIN
            NEW.search_vector := to_tsvector('english',
                COALESCE(NEW.langchain_metadata->>'description', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'brand', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'person', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'project', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'materials', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'process', '') || ' ' ||
                COALESCE(NEW.langchain_metadata->>'mechanism', '')
            );
            RETURN NEW;
        END;
        $$ LANGUAGE plpgsql;
    """)

    # Step 3: Create trigger to run on INSERT/UPDATE
    cur.execute(f"""
        CREATE TRIGGER mechlib_images_search_trigger
        BEFORE INSERT OR UPDATE ON mechlib_images
        FOR EACH ROW EXECUTE FUNCTION mechlib_images_search_update();
    """)

    # Step 4: Update existing rows
    cur.execute(f"""
        UPDATE mechlib_images
        SET search_vector = to_tsvector('english', ...)
        WHERE search_vector IS NULL;
    """)

    # Step 5: Create GIN index for fast keyword search
    cur.execute(f"""
        CREATE INDEX IF NOT EXISTS mechlib_images_search_idx
        ON mechlib_images USING GIN(search_vector);
    """)
```

**What this means for you:**
- ✅ You don't need to add search_vector GIN index in init.sql
- ✅ Keyword search already works (used in hybrid_search)
- ✅ Every new image automatically gets searchable keywords
- ✅ No manual maintenance required

**You only need to add the HNSW index for semantic search!**

---

### Index Status Summary

```
┌─────────────────────────────────────────────────────┐
│ INDEXES FOR CURRENT FEATURES                        │
├─────────────────────────────────────────────────────┤
│                                                     │
│ ✅ HNSW (embedding)                                 │
│    Status: Add in init.sql                          │
│    Purpose: Speeds up semantic search              │
│    Used by: similarity_search_with_score()         │
│                                                     │
│ ✅ GIN (search_vector)                              │
│    Status: Auto-created by VectorStoreManager      │
│    Purpose: Speeds up keyword search               │
│    Used by: _keyword_search() in hybrid_search()   │
│                                                     │
└─────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────┐
│ INDEXES FOR FUTURE FEATURES (Not Implemented Yet)  │
├─────────────────────────────────────────────────────┤
│                                                     │
│ ❌ B-Tree (brand, person, project, mechanism)       │
│    Status: Comment out in init.sql                  │
│    Purpose: Would speed up filtering queries       │
│    Used by: Not implemented (no filtering yet)     │
│                                                     │
│ ❌ GIN (materials, process arrays)                  │
│    Status: Comment out in init.sql                  │
│    Purpose: Would speed up array filtering         │
│    Used by: Not implemented (no filtering yet)     │
│                                                     │
└─────────────────────────────────────────────────────┘
```

---

### Future Features (Require Metadata Indexes)

**Metadata indexes are ONLY useful if you add filtering features to your API.**

#### Feature 1: Filter by Brand

**What to implement:**
```python
# Update SearchRequest schema (schemas.py)
class SearchRequest(BaseModel):
    query: str
    k: int = 3
    brand: Optional[str] = None  # ← New filter

# Update search endpoint (routers/image.py)
@router.post("/search")
def search_images(request: SearchRequest, ...):
    # Pre-filter by brand before vector search
    if request.brand:
        # This query uses idx_brand index
        filtered_docs = vector_manager.filter_by_metadata(
            filters={"brand": request.brand}
        )
        # Then semantic search only on filtered results
        results = vector_manager.similarity_search_with_score(
            query=request.query,
            k=request.k,
            filter={"brand": request.brand}  # langchain-postgres supports filters
        )
```

**Required Index:**
```sql
CREATE INDEX mechlib_images_idx_brand
ON mechlib_images ((langchain_metadata->>'brand'));
```

**Use Case:** "Find Cherry brand mechanical switches"

---

#### Feature 2: Filter by Materials

**What to implement:**
```python
# Update SearchRequest schema
class SearchRequest(BaseModel):
    query: str
    k: int = 3
    materials: Optional[List[str]] = None  # ← New filter

# Update search endpoint
@router.post("/search")
def search_images(request: SearchRequest, ...):
    if request.materials:
        # Use langchain-postgres filter syntax
        results = vector_manager.vector_store.similarity_search_with_score(
            query=request.query,
            k=request.k,
            filter={"materials": {"$contains": request.materials}}
        )
```

**Required Index:**
```sql
CREATE INDEX mechlib_images_idx_materials
ON mechlib_images USING gin ((langchain_metadata->'materials'));
```

**Use Case:** "Find all plastic parts"

---

#### Feature 3: Filter by Person/Project

**What to implement:**
```python
# Show only images uploaded by specific user
class SearchRequest(BaseModel):
    query: str
    k: int = 3
    person: Optional[str] = None  # ← New filter
    project: Optional[str] = None  # ← New filter

# In search endpoint
if request.person or request.project:
    filter_dict = {}
    if request.person:
        filter_dict["person"] = request.person
    if request.project:
        filter_dict["project"] = request.project

    results = vector_manager.vector_store.similarity_search_with_score(
        query=request.query,
        k=request.k,
        filter=filter_dict
    )
```

**Required Indexes:**
```sql
CREATE INDEX mechlib_images_idx_person
ON mechlib_images ((langchain_metadata->>'person'));

CREATE INDEX mechlib_images_idx_project
ON mechlib_images ((langchain_metadata->>'project'));
```

**Use Case:** "Find images I uploaded" or "Show Project X images only"

---

### Implementation Timeline

**Phase 1: Current (Minimal Indexes)**
```sql
-- Only add what you need NOW
CREATE INDEX mechlib_images_embedding_hnsw_idx ...  -- ✅ Using now
-- search_vector GIN index created in code  -- ✅ Using now
```

**Phase 2: Add Filtering Feature + Indexes (Future)**
```sql
-- Add when you implement filtering
CREATE INDEX mechlib_images_idx_brand ...      -- When adding brand filter
CREATE INDEX mechlib_images_idx_materials ...  -- When adding materials filter
CREATE INDEX mechlib_images_idx_person ...     -- When adding person filter
```

**Phase 3: Advanced Filtering (Optional)**
```sql
-- Add if you need complex queries
CREATE INDEX mechlib_images_idx_process ...    -- For process filtering
CREATE INDEX mechlib_images_idx_mechanism ...  -- For mechanism filtering
```

---

### YAGNI Principle: You Ain't Gonna Need It

**Don't add indexes for features you haven't built yet.**

**Why:**
- ✅ Simpler database
- ✅ No wasted storage
- ✅ Easier to understand
- ✅ Can add indexes in 5 seconds when needed (non-destructive)

**Add indexes RIGHT BEFORE or RIGHT AFTER deploying the feature that uses them.**

---

### Quick Reference: Do I Need This Index?

| Index | Do I Need It? | When to Add |
|-------|---------------|-------------|
| **HNSW (embedding)** | ✅ YES | Now (you have semantic search) |
| **GIN (search_vector)** | ✅ YES | Auto-created in code |
| **brand** | ❌ Not yet | When you add brand filtering to `/search` |
| **materials** | ❌ Not yet | When you add materials filtering to `/search` |
| **process** | ❌ Not yet | When you add process filtering to `/search` |
| **person** | ❌ Not yet | When you add "my uploads" feature |
| **project** | ❌ Not yet | When you add project filtering to `/search` |
| **mechanism** | ❌ Not yet | When you add mechanism filtering to `/search` |

---

## When to Add Indexes

### Immediate (Now)

**Add HNSW index right away:**
- ✅ You're using semantic search (already have the feature)
- ✅ Speeds up current `/search` endpoint
- ✅ Worth it even at 100 images

### After 1,000+ Images

**HNSW becomes essential:**
- HNSW build time scales with data size
- Noticeable at 1k+ images
- Critical at 10k+ images

### When You Add Filtering Features (Future)

**Add metadata indexes when you implement filtering:**
- ❌ Don't add now (no filtering features yet)
- ✅ Add when you deploy brand/materials/person filtering
- ✅ Takes 5 seconds, non-destructive

### Timeline Recommendation

```
Launch → Add HNSW index only (semantic search works)
When adding filtering → Add relevant metadata indexes
10,000+ images → Monitor and optimize
50,000+ images → Consider tuning parameters
```

---

## Index Types Explained

### 1. HNSW Index (Hierarchical Navigable Small World)

**What it does:** Creates a multi-layer graph for fast approximate vector search

**Analogy:**
```
Without HNSW: Check every book in library one by one
With HNSW:    Use Dewey Decimal System to jump to right section
```

**Technical details:**
- Algorithm: Approximate Nearest Neighbor search
- Trade-off: 95-99% accuracy for 10-100x speed
- Best for: 10k+ vectors

**Parameters:**
```sql
WITH (m = 16, ef_construction = 64)
```
- `m = 16`: Connections per layer (higher = better accuracy, more RAM)
- `ef_construction = 64`: Build quality (higher = better index, slower build)

### 2. Metadata Indexes (B-Tree and GIN)

**What they do:** Speed up filtering before vector search

**Example:**
```sql
-- Without index: Scan all 10,000 rows, check each JSON field
-- With index: Jump directly to 200 matching rows

SELECT * FROM images
WHERE metadata->>'brand' = 'Cherry'  -- Uses index ✅
  AND vector_similarity(...)
```

**Types we'll add:**
- **B-Tree**: For exact matches (brand, project, person)
- **GIN**: For array searches (materials: ["Plastic", "Metal"])

---

## Pre-Migration Checklist

### 1. Check Current Database State

```bash
# Connect to database
psql postgresql://mechlib_user:password@localhost:6432/mechlib

# Check table size and row count
SELECT
    pg_size_pretty(pg_total_relation_size('mechlib_images')) as total_size,
    COUNT(*) as row_count,
    pg_size_pretty(pg_total_relation_size('mechlib_images') / COUNT(*)) as avg_row_size
FROM mechlib_images;
```

**Expected output:**
```
 total_size | row_count | avg_row_size
------------+-----------+--------------
 80 MB      |     10000 | 8192 bytes
```

### 2. Check Existing Indexes

```sql
-- List current indexes
\d mechlib_images

-- Or more detailed view
SELECT indexname, indexdef
FROM pg_indexes
WHERE tablename = 'mechlib_images';
```

**You should see at minimum:**
```
mechlib_images_pkey (PRIMARY KEY)
```

### 3. Backup Database (Production Only)

```bash
# On EC2, create backup before migration
ssh your-ec2-ip
docker exec mechlib-postgres pg_dump -U mechlib_user mechlib > backup_before_indexes.sql

# Or use your existing backup script
./backup.sh
```

### 4. Estimate Index Build Time

| Vectors | HNSW Build Time | Metadata Indexes |
|---------|-----------------|------------------|
| 1k      | ~10 seconds     | < 1 second       |
| 10k     | ~2 minutes      | ~5 seconds       |
| 50k     | ~10 minutes     | ~20 seconds      |
| 100k    | ~30 minutes     | ~40 seconds      |

**Plan accordingly for production migrations!**

---

## Migration Steps

### Option A: Local Development (Docker Compose)

**Step 1: Connect to database**

```bash
cd docker
docker compose exec postgres psql -U mechlib_user -d mechlib
```

**Step 2: Run migration script**

```sql
-- Start transaction (can rollback if needed)
BEGIN;

-- Add HNSW index on vector embeddings
CREATE INDEX IF NOT EXISTS mechlib_images_hnsw_idx
ON mechlib_images
USING hnsw (embedding vector_cosine_ops)
WITH (m = 16, ef_construction = 64);

-- Add metadata indexes for common filters
CREATE INDEX IF NOT EXISTS idx_brand
ON mechlib_images ((langchain_metadata->>'brand'));

CREATE INDEX IF NOT EXISTS idx_project
ON mechlib_images ((langchain_metadata->>'project'));

CREATE INDEX IF NOT EXISTS idx_person
ON mechlib_images ((langchain_metadata->>'person'));

CREATE INDEX IF NOT EXISTS idx_mechanism
ON mechlib_images ((langchain_metadata->>'mechanism'));

-- GIN index for array fields (materials)
CREATE INDEX IF NOT EXISTS idx_materials
ON mechlib_images USING gin ((langchain_metadata->'materials'));

-- Commit changes
COMMIT;
```

**Step 3: Verify**

```sql
-- List all indexes
\di mechlib_images*
```

**Expected output:**
```
mechlib_images_hnsw_idx
idx_brand
idx_project
idx_person
idx_mechanism
idx_materials
```

---

### Option B: Production (EC2)

**Step 1: Create migration file**

```bash
# On your local machine
cat > migration_add_indexes.sql << 'EOF'
-- Migration: Add HNSW and metadata indexes
-- Date: 2025-01-XX
-- Safe to run: Yes (non-destructive)

BEGIN;

-- Log current state
SELECT
    'Before migration:' as status,
    pg_size_pretty(pg_total_relation_size('mechlib_images')) as total_size,
    COUNT(*) as row_count
FROM mechlib_images;

-- Add HNSW index
CREATE INDEX IF NOT EXISTS mechlib_images_hnsw_idx
ON mechlib_images
USING hnsw (embedding vector_cosine_ops)
WITH (m = 16, ef_construction = 64);

-- Add metadata indexes
CREATE INDEX IF NOT EXISTS idx_brand
ON mechlib_images ((langchain_metadata->>'brand'));

CREATE INDEX IF NOT EXISTS idx_project
ON mechlib_images ((langchain_metadata->>'project'));

CREATE INDEX IF NOT EXISTS idx_person
ON mechlib_images ((langchain_metadata->>'person'));

CREATE INDEX IF NOT EXISTS idx_mechanism
ON mechlib_images ((langchain_metadata->>'mechanism'));

CREATE INDEX IF NOT EXISTS idx_materials
ON mechlib_images USING gin ((langchain_metadata->'materials'));

-- Verify indexes were created
SELECT
    'After migration:' as status,
    indexname,
    indexdef
FROM pg_indexes
WHERE tablename = 'mechlib_images'
ORDER BY indexname;

COMMIT;
EOF
```

**Step 2: Upload to EC2**

```bash
scp migration_add_indexes.sql your-ec2-ip:/tmp/
```

**Step 3: Run migration (during off-hours recommended)**

```bash
# SSH to EC2
ssh your-ec2-ip

# Run migration
docker exec -i mechlib-postgres psql -U mechlib_user -d mechlib < /tmp/migration_add_indexes.sql

# Monitor progress (in another terminal)
docker exec mechlib-postgres psql -U mechlib_user -d mechlib -c "
SELECT
    now() - query_start AS duration,
    state,
    query
FROM pg_stat_activity
WHERE query LIKE '%CREATE INDEX%';
"
```

**What you'll see:**
```
Building index mechlib_images_hnsw_idx... (this takes time)
Building index idx_brand... (fast)
Building index idx_project... (fast)
...
Migration complete!
```

---

### Option C: Add to Docker Init Script (Fresh Installs Only)

If you're setting up a new database, add indexes to your init script:

```sql
-- docker/postgres/init.sql

-- (existing setup...)

-- Add pgvector extension
CREATE EXTENSION IF NOT EXISTS vector;

-- (table creation...)

-- Add indexes immediately
CREATE INDEX IF NOT EXISTS mechlib_images_hnsw_idx
ON mechlib_images
USING hnsw (embedding vector_cosine_ops)
WITH (m = 16, ef_construction = 64);

CREATE INDEX IF NOT EXISTS idx_brand
ON mechlib_images ((langchain_metadata->>'brand'));

CREATE INDEX IF NOT EXISTS idx_project
ON mechlib_images ((langchain_metadata->>'project'));

CREATE INDEX IF NOT EXISTS idx_person
ON mechlib_images ((langchain_metadata->>'person'));

CREATE INDEX IF NOT EXISTS idx_mechanism
ON mechlib_images ((langchain_metadata->>'mechanism'));

CREATE INDEX IF NOT EXISTS idx_materials
ON mechlib_images USING gin ((langchain_metadata->'materials'));
```

**Note:** This only works for new database volumes. Existing databases need manual migration.

---

## Verification

### 1. Check Indexes Exist

```sql
-- List all indexes on the table
SELECT
    indexname,
    pg_size_pretty(pg_relation_size(indexname::regclass)) as index_size
FROM pg_indexes
WHERE tablename = 'mechlib_images'
ORDER BY indexname;
```

**Expected output:**
```
          indexname           | index_size
------------------------------+------------
 idx_brand                    | 184 kB
 idx_materials                | 240 kB
 idx_mechanism                | 184 kB
 idx_person                   | 184 kB
 idx_project                  | 184 kB
 mechlib_images_hnsw  | 45 MB
 mechlib_images_pkey  | 472 kB
```

### 2. Test Index Usage

```sql
-- Enable query plan output
EXPLAIN ANALYZE
SELECT * FROM mechlib_images
WHERE langchain_metadata->>'brand' = 'Cherry'
LIMIT 10;
```

**Look for:**
```
Index Scan using idx_brand  ✅ GOOD (using index)
Seq Scan on langchain_pg... ❌ BAD (not using index)
```

### 3. Check Total Database Size

```sql
SELECT
    pg_size_pretty(pg_database_size('mechlib')) as total_db_size,
    pg_size_pretty(pg_total_relation_size('mechlib_images')) as table_with_indexes
;
```

**Expected increase:** +50-70% for HNSW index

---

## Performance Testing

### Before & After Comparison

**Test query:**
```sql
-- Save this query for comparison
SELECT
    langchain_metadata->>'filename',
    langchain_metadata->>'brand',
    1 - (embedding <=> '[0.1,0.2,...]'::vector) as similarity
FROM mechlib_images
WHERE langchain_metadata->>'brand' = 'Cherry'
ORDER BY embedding <=> '[0.1,0.2,...]'::vector
LIMIT 10;
```

**Measure performance:**
```sql
-- Enable timing
\timing on

-- Run test query 3 times, take average
-- Run 1: (warm up cache)
-- Run 2: (measure)
-- Run 3: (measure)
```

**Expected improvements:**
```
Before indexes:
  10k rows: ~100ms

After metadata indexes:
  10k rows: ~20ms (5x faster)

After HNSW + metadata:
  10k rows: ~5ms (20x faster)
```

### Real Search Test (Via MCP Server)

```bash
# Test actual search from Claude Desktop or MCP client
# Time how long queries take

# Before: ~200ms
# After:  ~50ms
```

---

## Rollback Procedures

### If Migration Fails Mid-Way

```sql
-- If you're still in the transaction and something failed:
ROLLBACK;

-- Your database is unchanged ✅
```

### If You Want to Remove Indexes

```sql
-- Drop all indexes (keeps data intact)
DROP INDEX IF EXISTS mechlib_images_hnsw_idx;
DROP INDEX IF EXISTS idx_brand;
DROP INDEX IF EXISTS idx_project;
DROP INDEX IF EXISTS idx_person;
DROP INDEX IF EXISTS idx_mechanism;
DROP INDEX IF EXISTS idx_materials;

-- Verify they're gone
\di mechlib_images*
```

### Restore from Backup (Nuclear Option)

```bash
# If something went catastrophically wrong (unlikely)
docker exec -i mechlib-postgres psql -U mechlib_user -d mechlib < backup_before_indexes.sql
```

---

## Troubleshooting

### Issue 1: Index Build Takes Too Long

**Symptoms:** HNSW index building for 30+ minutes on 10k vectors

**Solutions:**
```sql
-- Cancel the build
SELECT pg_cancel_backend(pid)
FROM pg_stat_activity
WHERE query LIKE '%CREATE INDEX%';

-- Try with lower quality settings (faster build)
CREATE INDEX mechlib_images_hnsw_idx
ON mechlib_images
USING hnsw (embedding vector_cosine_ops)
WITH (m = 8, ef_construction = 32);  -- Reduced from 16, 64
```

### Issue 2: Out of Memory During Build

**Symptoms:** `ERROR: out of memory`

**Solutions:**
```bash
# Increase PostgreSQL memory settings (docker-compose.yaml)
services:
  postgres:
    environment:
      - POSTGRES_SHARED_BUFFERS=512MB
      - POSTGRES_WORK_MEM=64MB
    shm_size: 1g  # Increase shared memory

# Or on EC2, upgrade instance temporarily
# t3.small → t3.medium for migration, then downgrade
```

### Issue 3: Index Not Being Used

**Symptoms:** Queries still slow after adding indexes

**Solutions:**
```sql
-- Update table statistics
ANALYZE mechlib_images;

-- Replan queries
DISCARD PLANS;

-- Force PostgreSQL to use index (testing only)
SET enable_seqscan = off;
-- Your query here
SET enable_seqscan = on;
```

### Issue 4: Disk Space Issues

**Symptoms:** `ERROR: could not extend file: No space left on device`

**Solutions:**
```bash
# Check disk usage
df -h

# Increase EBS volume on EC2 (can't shrink, only grow)
aws ec2 modify-volume --volume-id vol-xxx --size 30  # Increase from 20GB to 30GB

# Or clean up old data
docker system prune -a
```

---

## Monitoring Post-Migration

### 1. Check Index Health

```sql
-- Monthly maintenance
SELECT
    schemaname,
    tablename,
    indexname,
    idx_scan as times_used,
    pg_size_pretty(pg_relation_size(indexname::regclass)) as index_size
FROM pg_stat_user_indexes
WHERE tablename = 'mechlib_images'
ORDER BY idx_scan DESC;
```

### 2. Watch Query Performance

```sql
-- Enable slow query logging (postgresql.conf)
log_min_duration_statement = 100  # Log queries > 100ms

-- Or in Docker
docker exec mechlib-postgres psql -U mechlib_user -d mechlib -c "
ALTER DATABASE mechlib SET log_min_duration_statement = 100;
"
```

### 3. Vacuum Regularly

```sql
-- Clean up index bloat (run monthly)
VACUUM ANALYZE mechlib_images;
```

---

## Summary Checklist

**Pre-Migration:**
- [ ] Check current database size and row count
- [ ] List existing indexes
- [ ] Create backup (production)
- [ ] Plan migration during off-hours (production)

**Migration:**
- [ ] Run migration script
- [ ] Monitor build progress
- [ ] Verify indexes created

**Post-Migration:**
- [ ] Test query performance
- [ ] Check index usage
- [ ] Monitor disk space
- [ ] Update documentation

**Maintenance:**
- [ ] Monthly: `VACUUM ANALYZE`
- [ ] Quarterly: Review index usage stats
- [ ] As needed: Rebuild indexes if performance degrades

---

## Additional Resources

- **pgvector Documentation:** https://github.com/pgvector/pgvector
- **HNSW Paper:** https://arxiv.org/abs/1603.09320
- **PostgreSQL Indexes:** https://www.postgresql.org/docs/current/indexes.html
- **LangChain Postgres:** https://python.langchain.com/docs/integrations/vectorstores/pgvector

---

## Questions or Issues?

See troubleshooting section in `CLAUDE.md` or check PostgreSQL logs:

```bash
# Docker Compose
docker compose logs postgres

# Production EC2
ssh your-ec2-ip
docker logs mechlib-postgres
```
