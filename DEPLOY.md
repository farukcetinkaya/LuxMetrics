# LuxMetrics - Deployment Guide

This guide covers deploying Plausible Analytics on a fresh machine.

## Prerequisites

- **Docker** & **Docker Compose** (recommended)
- **Elixir 1.17+** and **Erlang 27+** (for local dev)
- **PostgreSQL 15+**
- **ClickHouse 24.11+**
- **Node.js 20+** (for asset compilation)

## Quick Start with Docker

```bash
# Clone the repository
git clone <repo-url>
cd plausible-analytics

# Copy environment template
cp .env.example .env

# Edit .env with your settings (see Environment Variables below)
nano .env

# Start services
docker compose up -d

# Run migrations
docker compose exec plausible mix ecto.migrate

# Access at http://localhost:8000
```

## Environment Variables

| Variable | Required | Description |
|----------|----------|-------------|
| `SECRET_KEY_BASE` | Yes | Generate with `mix phx.gen.secret` |
| `DATABASE_URL` | Yes | PostgreSQL connection string |
| `CLICKHOUSE_DATABASE_URL` | Yes | ClickHouse connection string |
| `BASE_URL` | Yes | Public URL (e.g., `https://analytics.example.com`) |
| `SMTP_HOST_ADDR` | No | Email server host |
| `INSIGHTS_ENABLED` | No | Enable AI insights (`true`/`false`) |
| `INSIGHTS_LLM_PROVIDER` | No | `openai` or `anthropic` |
| `INSIGHTS_LLM_API_KEY` | No | API key for LLM provider |

## Local Development

```bash
# Install dependencies
make install

# Start databases (Docker)
make postgres
make clickhouse

# Start development server
make server
```

## Health Checks

Use these endpoints for container orchestration:

- `GET /api/health` - Basic readiness check
- `GET /api/system/health/live` - Liveness probe
- `GET /api/system/health/ready` - Readiness probe (includes DB check)

## Running Tests

```bash
# All tests
mix test

# Insights tests only
mix test test/plausible/insights/
```

## Production Build

```bash
# Build Docker image
docker build -t plausible:latest .

# Or use the official image
docker pull plausible/analytics:latest
```

## Security Checklist

- [ ] Set strong `SECRET_KEY_BASE`
- [ ] Enable HTTPS via reverse proxy (nginx, Caddy)
- [ ] Configure firewall (only expose 80/443)
- [ ] Set LLM budget limits if using AI Insights
- [ ] Review `.env` for sensitive values
