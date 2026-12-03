---
name: scrapegraphai
description: LLM-powered, graph-based web and document scraping using ScrapeGraphAI (SmartScraperGraph, SearchGraph, OmniScraperGraph, and scrapegraph-py / scrapegraph-js cloud SDKs). Use when extracting structured JSON/Markdown from websites, local files (HTML, XML, JSON, Markdown), or search results without brittle CSS/XPath selectors.
---

# ScrapeGraphAI — LLM Graph Scraping Skill

**Repository:** `ScrapeGraphAI/Scrapegraph-ai` (MIT License)  
**Homepage:** [https://scrapegraphai.com](https://scrapegraphai.com)  
**Install (Local):** `pip install scrapegraphai`  
**Install (Cloud SDKs):** `pip install scrapegraph-py` | `npm install scrapegraph-js`

---

## Core Graph Pipelines

| Pipeline | Use Case | Input |
| :--- | :--- | :--- |
| **`SmartScraperGraph`** | Single-page or local-document extraction | Target URL or local file (`HTML`, `XML`, `JSON`, `Markdown`) + natural-language prompt |
| **`SearchGraph`** | Multi-page search-and-aggregate scraping | Search query + extraction prompt (queries search engine, scrapes top-$n$ results) |
| **`OmniScraperGraph`** | Multimodal page extraction (text + images) | Target URL + prompt using vision-capable LLMs (e.g., GPT-4o, Gemini) |
| **`SpeechGraph`** | Audio narration / summary from scraped web pages | Target URL + prompt + TTS configuration |

---

## Supported LLM Backends
- **Cloud:** OpenAI, Groq, Google Gemini, Anthropic, Azure OpenAI
- **Local:** Ollama (privacy-preserving / local-first pipelines)

---

## Standard Local Usage (`SmartScraperGraph`)

```python
from scrapegraphai.graphs import SmartScraperGraph

graph_config = {
    "llm": {
        "api_key": "YOUR_API_KEY",  # Load from env, never hardcode
        "model": "openai/gpt-4o-mini",
    },
    "verbose": True,
    "headless": True,
}

smart_scraper = SmartScraperGraph(
    prompt="Extract all product names, prices, and availability as structured JSON.",
    source="https://example.com/products",
    config=graph_config,
)

result = smart_scraper.run()
```

### Local-First Ollama Configuration
```python
graph_config = {
    "llm": {
        "model": "ollama/llama3.2",
        "base_url": "http://localhost:11434",
    },
    "embeddings": {
        "model": "ollama/nomic-embed-text",
        "base_url": "http://localhost:11434",
    },
}
```

---

## Managed Cloud SDK (`scrapegraph-py`)
Use `scrapegraph-py` in production or serverless environments where running local Playwright/headless browsers is undesirable:

```python
from scrapegraph_py import Client

client = Client(api_key="YOUR_SGAI_API_KEY")
response = client.smartscraper(
    website_url="https://example.com",
    user_prompt="Extract key company facts and pricing tiers."
)
```

---

## Best Practices
1. **Schema-First Prompts:** Specify exact JSON keys and types in the `prompt` (or pass a Pydantic `schema`) so downstream data pipelines remain deterministic.
2. **Never Hardcode Secrets:** Always read `OPENAI_API_KEY`, `GROQ_API_KEY`, `GEMINI_API_KEY`, or `SGAI_API_KEY` from environment variables.
3. **Choose Local vs. Cloud Deliberately:** Use `scrapegraphai` + Ollama for local-first/private document pipelines; use `scrapegraph-py` / `scrapegraph-js` for scalable, JS-heavy web targets without managing Playwright browsers.
