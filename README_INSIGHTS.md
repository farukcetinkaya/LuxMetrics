# LuxMetrics AI Insights Engine 🧠

> **Enterprise-grade Intelligence for LuxMetrics**
> *Turn raw analytics data into actionable business strategies automatically.*

![License](https://img.shields.io/badge/license-AGPLv3-blue.svg)
![Status](https://img.shields.io/badge/status-production_ready-green.svg)
![Tech](https://img.shields.io/badge/tech-Elixir_|_ClickHouse_|_LLM-purple.svg)

## Overview

The **AI Insights Engine** is a powerful extension for Plausible Analytics (`v2.1+`) that uses Large Language Models (LLMs) to analyze traffic patterns, detect anomalies, and generate actionable growth recommendations.

Unlike standard dashboards, this engine actively **interprets** the data for you.

### Key Features

*   **🔍 Automated Anomaly Detection**: Statistical analysis to spot spikes or drops in traffic, conversions, and bounce rates.
*   **🤖 LLM-Powered Analysis**: Explains *why* changes happened (e.g., "Traffic spiked because of a referral from Hacker News").
*   **💡 Growth Actions**: Suggests concrete steps to capitalize on trends (e.g., "Double down on this high-converting keyword").
*   **💰 Budget Control**: Built-in per-tenant budget management to control LLM costs ($/mo limits).
*   **🛡️ PII Protection**: Automatic scrubbing of sensitive data before sending to LLMs.

---

## ✨ What's New vs Original Plausible

| Feature | Original Plausible | LuxMetrics |
|---------|-------------------|------------|
| AI-Powered Insights | ❌ | ✅ |
| Anomaly Detection | ❌ | ✅ |
| LLM Integration (OpenAI/Anthropic) | ❌ | ✅ |
| Per-Org Budget Limits | ❌ | ✅ |
| Funnel Analysis with AI | ❌ | ✅ |
| Attribution Analysis with AI | ❌ | ✅ |
| Short-Circuit Optimization | ❌ | ✅ |
| Input Validation (Ecto) | Basic | Enhanced |
| Audit Logging | Basic | Enhanced |

---

## Architecture & Compliance

This module is designed as a **commercial add-on** compatible with Plausible's AGPLv3 license.

*   **Source Code**: Fully open-source under AGPLv3.
*   **Data Privacy**: No user data is stored by the LLM provider (stateless analysis).
*   **Tenant Isolation**: Strict logical separation of data between organizations.

---

## Installation

### Prerequisites
*   Plausible Analytics Self-Hosted
*   PostgreSQL 14+
*   ClickHouse 22.8+
*   OpenAI API Key (or compatible LLM provider)

### Setup

1.  **Add to `mix.exs`** (if integrating source):
    ```elixir
    {:plausible_insights, path: "./lib/plausible/insights"}
    ```

2.  **Configure Environment Variables**:
    ```bash
    INSIGHTS_ENABLED=true
    INSIGHTS_LLM_PROVIDER=openai
    INSIGHTS_LLM_API_KEY=sk-...
    INSIGHTS_LLM_MODEL=gpt-4o
    ```

3.  **Run Migrations**:
    ```bash
    mix ecto.migrate
    ```

---

## Usage

### API Access

The Insights API is available at:
`GET /api/stats/{domain}/insights?period=7d`

**Response Example:**
```json
{
  "summary": "Traffic increased by 45% due to a viral post on Twitter...",
  "anomalies": [
    {
      "metric": "visitors",
      "change": "+45%",
      "confidence": "high"
    }
  ],
  "actions": [
    "Engage with the Twitter thread",
    "Create a follow-up blog post"
  ]
}
```

---

## Commercial Licensing

While the code is AGPLv3, we offer **Enterprise Support & Commercial Licensing** for organizations that need:
*   Indemnification
*   SLA-based Support
*   Custom LLM Integration (Bedrock, Azure, Local Llama)
*   Priority Roadmap Access

**Contact Sales:** [farukeniscetinkaya@gmail.com](mailto:farukeniscetinkaya@gmail.com)

---

## Disclaimer

This software is an independent extension and is not affiliated with Plausible Insights (the company). It is designed to work with the open-source version of Plausible Analytics.
