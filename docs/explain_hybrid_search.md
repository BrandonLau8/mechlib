# Hybrid Search Explanation

This document explains how hybrid search works in mechlib, combining semantic (vector) search with keyword (full-text) search.

## Overview

**Hybrid search combines two search methods:**
1. **Semantic search** - Vector similarity (understands concepts)
2. **Keyword search** - PostgreSQL full-text search (exact word matching)

**Goal:** Boost semantic results that also contain keyword matches

## Part 1: Database Setup (Full-Text Search Index)

### What gets indexed for keyword search

Location: `vector_store.py:86-93`

```sql
to_tsvector('english',
    description || ' ' ||
    brand || ' ' ||
    person || ' ' ||
    project || ' ' ||
    materials || ' ' ||
    process || ' ' ||
    mechanism
)
```

### PostgreSQL automatically:
- Stems words ("running" → "run", "switches" → "switch")
- Removes stop words ("the", "a", "and")
- Creates GIN index for fast searching

### Database Schema

When documents are inserted/updated, a PostgreSQL trigger automatically creates a `search_vector` column:

```sql
-- Trigger function (lines 82-98)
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

-- GIN index for fast searching (lines 126-129)
CREATE INDEX mechlib_images_search_idx
ON mechlib_images USING GIN(search_vector);
```

---

## Part 2: Hybrid Search Algorithm (Step-by-Step)

Location: `vector_store.py:163-228`

### Example Query: `"aluminum threaded connector"`

### Step 1: Fetch More Results (line 179)

```python
fetch_k = k * 3  # If k=10, fetch 30 results from each search
```

**Why?** Ensures good coverage when combining two different ranking systems.

### Step 2: Semantic Search (line 182)

```python
semantic_results = self.vector_store.similarity_search_with_score(query, k=30)
```

**Returns:**
```python
[
    (doc1, 0.25),  # "Aluminum threaded fastener" - close match
    (doc2, 0.42),  # "Steel threaded connector" - similar concept
    (doc3, 0.51),  # "Brass compression fitting" - somewhat related
    (doc4, 0.68),  # "Plastic bayonet mount" - different but mechanical
    ...
]
```

**Build semantic map** (lines 185-189):
```python
semantic_map = {
    'fastener.jpg': (doc1, rank=1, distance=0.25),
    'connector.jpg': (doc2, rank=2, distance=0.42),
    'fitting.jpg': (doc3, rank=3, distance=0.51),
    'mount.jpg': (doc4, rank=4, distance=0.68),
    ...
}
```

### Step 3: Keyword Search (line 192)

```python
keyword_filenames = self._keyword_search(query, k=30)
```

**SQL Query** (`vector_store.py:239-244`):
```sql
SELECT langchain_metadata->>'filename',
       ts_rank(search_vector, plainto_tsquery('english', 'aluminum threaded connector'))
FROM mechlib_images
WHERE search_vector @@ plainto_tsquery('english', 'aluminum threaded connector')
ORDER BY rank DESC
LIMIT 30;
```

**Returns (ordered by keyword relevance):**
```python
[
    'fastener.jpg',      # Has "aluminum" + "threaded" in metadata
    'connector.jpg',     # Has "threaded" + "connector"
    'aluminum_part.jpg', # Has "aluminum"
    ...
]
```

### Step 4: Combine Results with Boosting (lines 200-212)

**For each semantic result:**

```python
# Example: 'fastener.jpg' (semantic distance=0.25)
if 'fastener.jpg' in keyword_results:  # ✅ It is! (rank 1 in keyword results)
    keyword_rank = 1
    keyword_boost = 0.3 * (1 / 1) = 0.3  # Maximum boost
    final_distance = max(0.0, 0.25 - 0.3) = 0.0  # ← Best possible score!

# Example: 'connector.jpg' (semantic distance=0.42)
if 'connector.jpg' in keyword_results:  # ✅ It is! (rank 2)
    keyword_rank = 2
    keyword_boost = 0.3 * (1 / 2) = 0.15
    final_distance = max(0.0, 0.42 - 0.15) = 0.27

# Example: 'fitting.jpg' (semantic distance=0.51)
if 'fitting.jpg' in keyword_results:  # ❌ Not in keyword results
    final_distance = 0.51  # No boost
```

**Boost Formula:**
```
keyword_boost = 0.3 * (1 / keyword_rank)

rank 1: boost = 0.30 (strong boost)
rank 2: boost = 0.15 (medium boost)
rank 3: boost = 0.10 (small boost)
rank 10: boost = 0.03 (tiny boost)
```

### Step 5: Sort and Return (lines 222-228)

```python
sorted_results = sorted(hybrid_scores.values(), key=lambda x: x['distance'])
return sorted_results[:k]  # Return top k results
```

**Final Ranking:**
```python
[
    ('fastener.jpg', 0.0),       # Had both semantic + keyword (rank 1)
    ('connector.jpg', 0.27),     # Had both semantic + keyword (rank 2)
    ('aluminum_part.jpg', 0.35), # Good keyword, okay semantic
    ('fitting.jpg', 0.51),       # Semantic only (no keyword match)
    ...
]
```

---

## Part 3: Visual Example

### Query: `"red aluminum switch"`

**Semantic Search Alone:**
```
1. Red plastic switch      (0.20) ← Similar concept, wrong material
2. Blue aluminum switch    (0.25) ← Similar concept, wrong color
3. Red aluminum connector  (0.30) ← Right material+color, wrong part
4. Red aluminum switch     (0.35) ← EXACT match but ranked 4th!
```

**Hybrid Search (Semantic + Keyword):**
```
1. Red aluminum switch     (0.05) ← BOOSTED (has all keywords!)
2. Blue aluminum switch    (0.18) ← BOOSTED (has "aluminum" + "switch")
3. Red plastic switch      (0.20) ← No boost (missing "aluminum")
4. Red aluminum connector  (0.30) ← No boost (missing "switch")
```

---

## Part 4: API Integration

Location: `src/api/main.py:390-477`

### Search Request Parameters

```python
class SearchRequest(BaseModel):
    query: str
    k: int = 3                      # Number of results
    score_threshold: float = 0.5    # Distance filter (lower = stricter)
    use_hybrid: bool = True         # Toggle hybrid vs semantic-only
    keyword_weight: float = 0.5     # NOT IMPLEMENTED (currently ignored)
```

### Search Endpoint Logic

```python
if request.use_hybrid:
    # HYBRID SEARCH: Keyword + Semantic (weighted combination)
    results_with_scores = vector_manager.hybrid_search(
        query=request.query,
        k=k,
        keyword_weight=request.keyword_weight  # Currently ignored
    )
else:
    # SEMANTIC SEARCH ONLY: Pure vector similarity
    results_with_scores = vector_manager.vector_store.similarity_search_with_score(
        query=request.query,
        k=k
    )

# Filter by distance threshold
filtered_results = []
for doc, score in results_with_scores:
    if score <= request.score_threshold:  # Keep only good matches
        filtered_results.append((doc, score))
```

### Understanding `score_threshold`

pgvector uses **cosine distance** for scoring:
- `0.0` = Identical vectors (perfect match)
- `1.0` = Orthogonal (unrelated)
- `2.0` = Opposite vectors

**Lower score = more similar**, so `score <= threshold` keeps good matches.

**Example:**
- `score_threshold=0.3` - Very strict (only near-perfect matches)
- `score_threshold=0.5` - Balanced (default)
- `score_threshold=0.8` - Lenient (includes loosely related items)

---

## Why This Approach Works

✅ **Semantic search** finds conceptually similar items (even with different words)
✅ **Keyword search** ensures exact term matches aren't buried
✅ **Boosting** combines both: semantic similarity + keyword relevance
✅ **Rank-based boost** gives stronger preference to top keyword matches

---

## Current Limitations

### `keyword_weight` Parameter Not Implemented

The `keyword_weight` parameter (0.0-1.0) is **accepted but not used**. The boost is hardcoded at `0.3`.

**Current code (line 207):**
```python
keyword_boost = 0.3 * (1 / keyword_rank)
```

**If implemented, it should be:**
```python
keyword_boost = keyword_weight * 0.3 * (1 / keyword_rank)
```

**This would allow:**
- `keyword_weight=1.0` → max boost (more keyword-driven, like traditional search)
- `keyword_weight=0.5` → balanced (current hardcoded behavior)
- `keyword_weight=0.0` → no boost (pure semantic search, same as `use_hybrid=false`)

---

## Parameter Status Summary

| Parameter | Status | Effect |
|-----------|--------|--------|
| `use_hybrid` | ✅ Working | Toggles keyword+semantic vs semantic-only |
| `score_threshold` | ✅ Working | Filters out low-quality matches |
| `k` | ✅ Working | Limits number of results returned |
| `keyword_weight` | ❌ Not used | Accepted but ignored in implementation |

---

## Code Reference

### Key Files
- `backend/src/mechlib/vector_store.py` - Hybrid search implementation
  - `hybrid_search()` - Main algorithm (lines 163-228)
  - `_keyword_search()` - PostgreSQL full-text search (lines 230-251)
  - `_init_fulltext_search()` - Database setup (lines 63-141)
- `backend/src/api/main.py` - REST API endpoint
  - `/search` endpoint (lines 390-477)
  - `SearchRequest` model (lines 83-89)

### Database Tables
- `mechlib_images` - Main table with vector embeddings
  - `langchain_embedding` - Vector column (dimension based on embedding provider)
  - `langchain_metadata` - JSONB column with image metadata
  - `search_vector` - tsvector column for full-text search (auto-populated via trigger)
