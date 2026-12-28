# MCP Server Setup Guide

This guide will help you set up the mechlib MCP (Model Context Protocol) server with Claude Desktop to enable semantic image search directly from your conversations with Claude.

## What You'll Get

Once configured, you can ask Claude Desktop to search your image database using natural language:
- "Search for images of mechanical keyboard switches"
- "Find images with aluminum materials"
- "Show me bayonet mechanism parts"

Claude will generate an HTML gallery with your search results.

## Prerequisites

### 1. Claude Desktop
- Download from: https://claude.ai/download
- Available for macOS and Windows
- Works with both free and Pro accounts

### 2. Python Environment
- Python 3.12+ installed
- Virtual environment set up with dependencies:
  ```bash
  cd /path/to/mechlib/backend
  uv sync
  ```

### 3. Environment Variables
The server reads `backend/.env.local` if it exists, otherwise `backend/.env`. It needs:
```env
# PostgreSQL, through pgbouncer. Use localhost because this server runs outside Docker.
PSQL_HOST=localhost
PSQL_PORT=6432
PSQL_DATABASE=mechlib
PSQL_USER=<username>
PSQL_PASSWORD=<password>

# AWS S3
AWS_S3_BUCKET=<bucket-name>
AWS_PROFILE=<profile-name>
AWS_REGION=us-east-1

# Embedding Configuration (must match the settings used to index the images)
EMBEDDING_PROVIDER=openai
EMBEDDING_MODEL=text-embedding-3-small
OPENAI_API_KEY=<your-key>
```

## Setup Steps

### Step 1: Locate Claude Desktop Config File

**macOS:**
```bash
~/Library/Application Support/Claude/claude_desktop_config.json
```

**Windows:**
```
%APPDATA%/Claude/claude_desktop_config.json
```

**Linux:**
```bash
~/.config/Claude/claude_desktop_config.json
```

### Step 2: Add MCP Server Configuration

Edit the config file and add the `mechlib` server:

**macOS/Linux:**
```json
{
  "mcpServers": {
    "mechlib": {
      "command": "/path/to/mechlib/backend/.venv/bin/python",
      "args": [
        "/path/to/mechlib/backend/mcp_server.py"
      ]
    }
  }
}
```

**Windows:**
```json
{
  "mcpServers": {
    "mechlib": {
      "command": "C:/Users/YourName/Documents/mechlib/backend/.venv/Scripts/python.exe",
      "args": [
        "C:/Users/YourName/Documents/mechlib/backend/mcp_server.py"
      ]
    }
  }
}
```

**Important Notes:**
- Use absolute paths (not `~` or relative paths)
- On Windows, use forward slashes or escaped backslashes: `C:/Users/...` or `C:\\Users\\...`
- If you have multiple MCP servers, add them as additional entries in `mcpServers`

### Step 3: Restart Claude Desktop

1. Quit Claude Desktop completely
2. Relaunch the application
3. The MCP server will automatically start in the background

## Verification

### Check Server Status

1. Open Claude Desktop
2. Look for an MCP icon or indicator (usually in the bottom or settings area)
3. You should see "mechlib" listed as an available server

### Test the Search Tool

Try asking Claude:
```
Can you search for images in my mechlib database? Look for "mechanical switches"
```

Claude should:
1. Recognize the `search_images` tool is available
2. Call it with your query
3. Return a path to the generated HTML gallery

### View Results

The search generates an HTML gallery at:
```
/tmp/mechlib_gallery.html
```

Open it in your browser (each search overwrites it):
```bash
# macOS
open /tmp/mechlib_gallery.html

# Linux
xdg-open /tmp/mechlib_gallery.html
```

## Usage Examples

### Basic Search
```
Search my mechlib images for "keyboard switches"
```

### Adjust Number of Results
```
Search for "aluminum parts" and return 10 results
```

### Adjust Similarity Threshold
```
Search for "plastic components" with a score threshold of 0.8
(Higher threshold = more permissive results)
```

## Tool Parameters

The `search_images` tool accepts:

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `query` | string | required | Natural language search query |
| `k` | integer | 3 | Number of results to return (max 50) |
| `score_threshold` | float | 0.5 | Maximum cosine distance (0.0-2.0); lower is stricter |
| `use_hybrid` | boolean | true | Boost results that also match keywords |
| `keyword_weight` | float | 0.5 | Accepted but has no effect |

**Score Threshold Guide:**
- `0.3-0.4`: Very strict, only near-identical matches
- `0.5`: Very relevant results (default)
- `0.6-0.7`: Relevant, with some flexibility
- `0.8`: Includes loosely related images
- `1.0+`: Very permissive

## Troubleshooting

### MCP Server Not Showing Up

**Check the logs:**
```bash
tail -f /tmp/mechlib_mcp.log
```

**Common issues:**
- Incorrect file paths (must be absolute)
- Missing dependencies (run `uv sync` in `backend/`)
- Python version mismatch (need 3.12+)
- Environment variables not set

### "No Module Named X" Error

Install the dependencies:
```bash
cd /path/to/mechlib/backend
uv sync
```

### Connection Refused / Server Crash

1. Check the variables listed in Prerequisites
2. Check that the database is running: `docker compose ps` in `docker/`
3. Verify AWS credentials are configured:
   ```bash
   aws configure --profile mechlib-dev
   ```

### Search Returns No Results

**If the score threshold is too low:**
- Try raising `score_threshold` to 0.7 or 0.8
- The MCP server will tell you if results were filtered out

**If no images in database:**
- Upload images through the frontend first (see Usage in the [README](../README.md#usage))

## Advanced Configuration

### Multiple MCP Servers

You can run multiple MCP servers simultaneously:

```json
{
  "mcpServers": {
    "mechlib": {
      "command": "/path/to/venv/python",
      "args": ["/path/to/mechlib/backend/mcp_server.py"]
    },
    "other-server": {
      "command": "node",
      "args": ["/path/to/other/server.js"]
    }
  }
}
```

### Custom Logging Location

Edit `backend/mcp_server.py` line 18 to change log location:
```python
filename='/your/custom/path/mechlib_mcp.log',
```

### Environment-Specific Configuration

You can set different environment variables per MCP server. They override the `.env` files:

```json
{
  "mcpServers": {
    "mechlib-dev": {
      "command": "/path/to/mechlib/backend/.venv/bin/python",
      "args": ["/path/to/mechlib/backend/mcp_server.py"],
      "env": {
        "PSQL_HOST": "localhost",
        "AWS_PROFILE": "mechlib-dev"
      }
    },
    "mechlib-prod": {
      "command": "/path/to/mechlib/backend/.venv/bin/python",
      "args": ["/path/to/mechlib/backend/mcp_server.py"],
      "env": {
        "PSQL_HOST": "your-ec2-ip",
        "PSQL_PASSWORD": "your-production-password",
        "AWS_PROFILE": "mechlib-prod"
      }
    }
  }
}
```

## Uninstalling

To remove the MCP server:

1. Open Claude Desktop config file
2. Remove the `mechlib` entry from `mcpServers`
3. Restart Claude Desktop

## Additional Resources

- **MCP Protocol Documentation**: https://modelcontextprotocol.io
- **FastMCP Documentation**: https://github.com/jlowin/fastmcp
- **Claude Desktop Download**: https://claude.ai/download
- **Project Documentation**: See [architecture.md](architecture.md) for how the system works

## Support

If you encounter issues:

1. Check logs at `/tmp/mechlib_mcp.log`
2. Verify all prerequisites are met
3. Test the MCP server manually:
   ```bash
   cd /path/to/mechlib/backend
   .venv/bin/python mcp_server.py
   ```
4. Check that your vector database has images indexed

## Next Steps

After setup:

1. **Add Images**: Upload and process images in the frontend
2. **Search Images**: Ask Claude Desktop to search your database
3. **Adjust Thresholds**: Experiment with different score thresholds for better results
4. **View Galleries**: Open generated HTML files to see search results

Enjoy semantic image search with Claude Desktop!
