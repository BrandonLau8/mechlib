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
  cd /home/brandonlau/Documents/mechlib
  uv sync --extra mcp
  ```

### 3. Environment Variables
Ensure your `.env` file contains:
```env
# Pinecone Vector Database
PINECONE_API_KEY=<your-key>
PINECONE_INDEX_NAME=mechlib-embeddings
PINECONE_REGION=us-east-1

# AWS S3
AWS_S3_BUCKET=<bucket-name>
AWS_PROFILE=<profile-name>
AWS_REGION=us-east-1

# Embedding Configuration
EMBEDDING_PROVIDER=ollama
EMBEDDING_MODEL=nomic-embed-text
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

```json
{
  "mcpServers": {
    "mechlib": {
      "command": "python",
      "args": [
        "/home/brandonlau/Documents/mechlib/backend/mcp_server.py"
      ],
      "env": {
        "PYTHONPATH": "/home/brandonlau/Documents/mechlib"
      }
    }
  }
}
```

**Important Notes:**
- Use absolute paths (not `~` or relative paths)
- On Windows, use forward slashes or escaped backslashes: `C:/Users/...` or `C:\\Users\\...`
- If you have multiple MCP servers, add them as additional entries in `mcpServers`

### Step 3: Using Virtual Environment (Recommended)

If you're using a virtual environment, modify the configuration to use the venv Python:

**macOS/Linux:**
```json
{
  "mcpServers": {
    "mechlib": {
      "command": "/home/brandonlau/Documents/mechlib/backend/.venv/bin/python",
      "args": [
        "/home/brandonlau/Documents/mechlib/backend/mcp_server.py"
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

### Step 4: Restart Claude Desktop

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
/home/brandonlau/Documents/mechlib/gallery.html
```

Open it in your browser:
```bash
# macOS
open /home/brandonlau/Documents/mechlib/gallery.html

# Linux
xdg-open /home/brandonlau/Documents/mechlib/gallery.html

# Windows
start gallery.html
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
Search for "plastic components" with a score threshold of 0.5
(Lower threshold = more permissive results)
```

## Tool Parameters

The `search_images` tool accepts:

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `query` | string | required | Natural language search query |
| `k` | integer | 3 | Number of results to return |
| `score_threshold` | float | 0.7 | Minimum similarity score (0.0-1.0) |

**Score Threshold Guide:**
- `0.9-1.0`: Very strict, only near-exact matches
- `0.7-0.8`: Good balance (recommended)
- `0.5-0.6`: More permissive, broader results
- `0.0-0.4`: Very permissive, may include irrelevant results

## Troubleshooting

### MCP Server Not Showing Up

**Check the logs:**
```bash
tail -f /tmp/mechlib_mcp.log
```

**Common issues:**
- Incorrect file paths (must be absolute)
- Missing dependencies (run `uv sync --extra mcp`)
- Python version mismatch (need 3.12+)
- Environment variables not set

### "No Module Named X" Error

Install MCP dependencies:
```bash
cd /home/brandonlau/Documents/mechlib
uv sync --extra mcp
```

### Connection Refused / Server Crash

1. Check environment variables in `.env`
2. Verify Pinecone API key is valid
3. Verify AWS credentials are configured:
   ```bash
   aws configure --profile mechlib-dev
   ```

### Search Returns No Results

**If score threshold is too high:**
- Try lowering `score_threshold` to 0.5 or 0.6
- The MCP server will tell you if results were filtered out

**If no images in database:**
- Run the main workflow to add images first:
  ```bash
  python backend/main.py
  ```

### Permission Denied

Make sure the MCP server script is readable:
```bash
chmod +x /home/brandonlau/Documents/mechlib/backend/mcp_server.py
```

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

Edit `backend/mcp_server.py` line 17 to change log location:
```python
filename='/your/custom/path/mechlib_mcp.log',
```

### Environment-Specific Configuration

You can set different environment variables per MCP server:

```json
{
  "mcpServers": {
    "mechlib-dev": {
      "command": "python",
      "args": ["/path/to/mcp_server.py"],
      "env": {
        "PYTHONPATH": "/path/to/mechlib",
        "PINECONE_INDEX_NAME": "mechlib-dev",
        "AWS_PROFILE": "mechlib-dev"
      }
    },
    "mechlib-prod": {
      "command": "python",
      "args": ["/path/to/mcp_server.py"],
      "env": {
        "PYTHONPATH": "/path/to/mechlib",
        "PINECONE_INDEX_NAME": "mechlib-prod",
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
- **Project Documentation**: See `backend/CLAUDE.md` for full system details

## Support

If you encounter issues:

1. Check logs at `/tmp/mechlib_mcp.log`
2. Verify all prerequisites are met
3. Test the MCP server manually:
   ```bash
   cd /home/brandonlau/Documents/mechlib
   python backend/mcp_server.py
   ```
4. Check that your vector database has images indexed

## Next Steps

After setup:

1. **Add Images**: Use `python backend/main.py` to process and index images
2. **Search Images**: Ask Claude Desktop to search your database
3. **Adjust Thresholds**: Experiment with different score thresholds for better results
4. **View Galleries**: Open generated HTML files to see search results

Enjoy semantic image search with Claude Desktop!
