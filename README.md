# LangGraph Agent API

Run LangGraph workflows through a self-hosted REST API, with PostgreSQL checkpoints for conversations that must survive a restart.

[mwaeckerlin/langgraph-agent] uses [LangGraph] as a Python library. It loads graph modules at startup, accepts stateless runs and stores thread state in PostgreSQL. HTTP clients and n8n workflows use the same API. The runtime image is built on [mwaeckerlin/python], with [mwaeckerlin/python-build] for the build stage, and runs as an unprivileged user with no shell.

- [API](#api) for clients that run graphs and read thread state.
- [Administration](#administration) for installation, authentication and model configuration.
- [Development](#development) for graph modules, builds and tests.
- [Scope](#scope) for the differences from a managed LangGraph platform.

## API

The service listens on port `8000` inside its container. The sample stack publishes it at `http://localhost:8583`, with interactive documentation at `http://localhost:8583/docs`.

| Method | Path | Result |
| --- | --- | --- |
| `GET` | `/ok` | Health response `{"status": "ok"}`, without authentication |
| `GET` | `/graphs` | Loaded graph names and descriptions |
| `POST` | `/runs` | Output of a stateless graph run |
| `POST` | `/threads` | A new conversation thread ID |
| `POST` | `/threads/{thread_id}/runs` | Output of a graph run with checkpoint persistence |
| `GET` | `/threads/{thread_id}/state` | Stored thread state |

When an API key is configured, graph and thread requests require `Authorization: Bearer <key>`. The local stack uses the demonstration value `local_langgraph_api_key`; replace it before exposing the service.

### n8n workflow

The sample stack includes PostgreSQL, n8n and the agent. Once an administrator has started it:

1. Open n8n at `http://localhost:5678`.
2. Open the `...` menu, choose `Import from file…` and select [n8n-sample-workflow.json](n8n-sample-workflow.json).
3. Open `LangGraph Agent Gateway` and click `Publish`.
4. Use the published endpoints below. The `/webhook-test/...` paths apply only while testing in the n8n editor.

Create a thread:

```bash
curl -i -X POST http://localhost:5678/webhook/langgraph/create-thread
```

Run the sample graph without persistence:

```bash
curl -i -X POST http://localhost:5678/webhook/langgraph/run -H 'Content-Type: application/json' -d '{"graph_name":"echo","input":{"message":"hello stateless"},"config":{}}'
```

Run it on the thread returned by the first request, replacing `<THREAD_ID>`:

```bash
curl -i -X POST http://localhost:5678/webhook/langgraph/thread-run -H 'Content-Type: application/json' -d '{"thread_id":"<THREAD_ID>","graph_name":"echo","input":{"message":"hello thread"},"config":{}}'
```

The sample `echo` graph returns `"[local-echo] <message>"` when `OPENAI_API_KEY` is empty. With a key, it calls the model configured by `LLM_MODEL` at `OPENAI_BASE_URL`.

## Administration

### Installation

The [Compose stack](docker-compose.yml) reads its settings from `.env`. Start with [.env.example](.env.example), set the database password, n8n encryption key and agent API key, then start the stack:

```bash
cp .env.example .env
npm start
```

`.env` is ignored by Git. Keep credentials there or in Docker secrets; commit only the example file. The supplied local credentials are demonstration values.

`npm start` runs in the foreground. Use `npm run start:daemon` for the background service. Stop the foreground run with `Ctrl+C`, or the background service with `npm stop`.

Check the service and its loaded graphs:

```bash
curl -i http://localhost:8583/ok
curl -i -H 'Authorization: Bearer local_langgraph_api_key' http://localhost:8583/graphs
```

### Configuration

| Variable | Default | Purpose |
| --- | --- | --- |
| `DATABASE_URI` | Empty in the application | PostgreSQL connection string; required unless the database password secret supplies the connection |
| `LANGGRAPH_DB_PASSWORD` | Empty | Database password when `DATABASE_URI` is empty and the `langgraph_db_password` secret file is absent; uses user and database `langgraph` on `db:5432` |
| `LANGGRAPH_API_KEY` | Empty in the application; `local_langgraph_api_key` in Compose | Bearer token for graph and thread endpoints |
| `OPENAI_BASE_URL` | `https://openrouter.ai/api/v1` in Compose | OpenAI-compatible model endpoint, such as [LiteLLM] |
| `OPENAI_API_KEY` | Empty | Key for that model endpoint |
| `LITELLM_MASTER_KEY` | Empty | Fallback when the `litellm_master_key` secret file is absent; supplies `OPENAI_API_KEY` only when that variable is absent |
| `GRAPHS_DIR` | `/app/graphs` | Directory scanned for Python graph modules at startup |
| `LLM_MODEL` | `gpt-4o-mini` | Model requested by the sample graph |

The API requires PostgreSQL and fails to start without a connection setting. The Compose stack supplies its URI using `POSTGRES_DB`, `POSTGRES_USER` and `POSTGRES_PASSWORD`.

Without an agent API key, every client that reaches the service can use the graph and thread endpoints, including runs that charge the configured LLM account. Set a key wherever other clients can reach the service.

### Docker secrets

| Secret | Effect |
| --- | --- |
| `langgraph_api_key` | Supplies the agent's Bearer token and takes precedence over `LANGGRAPH_API_KEY` |
| `litellm_master_key` | Supplies `OPENAI_API_KEY` when that environment variable is absent |
| `langgraph_db_password` | When `DATABASE_URI` is empty, constructs a connection for user `langgraph`, database `langgraph` and host `db:5432` |

The service reads these files below `/run/secrets/`. The `langgraph_db_password` and `litellm_master_key` files take precedence over `LANGGRAPH_DB_PASSWORD` and `LITELLM_MASTER_KEY`, respectively. An explicitly present `OPENAI_API_KEY`, including an empty value, takes precedence over both the model key secret and `LITELLM_MASTER_KEY`.

### Model access

For real model output, configure the endpoint, its matching key and a model the endpoint provides. An OpenRouter example is:

```dotenv
POSTGRES_DB=n8n
POSTGRES_USER=n8n
POSTGRES_PASSWORD=local_db_password
N8N_ENCRYPTION_KEY=local_n8n_encryption_key
LANGGRAPH_API_KEY=local_langgraph_api_key
OPENAI_BASE_URL=https://openrouter.ai/api/v1
OPENAI_API_KEY=sk-or-v1-xxxxxxxx
LLM_MODEL=openai/gpt-4o-mini
```

Replace the demonstration secrets with your own values. An OpenRouter key belongs to `https://openrouter.ai/api/v1`; an OpenAI key belongs to `https://api.openai.com/v1`. A key for another endpoint can cause HTTP 401 responses.

After changing the settings, recreate the stack:

```bash
npm stop
npm run build
npm start
```

### Standalone container

The following example assumes PostgreSQL is reachable as `db`. Replace the demonstration database credentials and API key:

```bash
docker run -it --rm --name agent -p 8583:8000 -e DATABASE_URI=postgresql://user:password@db:5432/langgraph -e LANGGRAPH_API_KEY=my-key mwaeckerlin/langgraph-agent
```

`http://localhost:8583/ok` returns `{"status": "ok"}` after startup.

### Data and restarts

The sample stack keeps PostgreSQL data in the named volume `db_data` and n8n data in `n8n_data`. Thread checkpoints live in PostgreSQL. `npm stop` removes the stack's containers and network while preserving its named volumes; retain those volumes and database backups when recreating or upgrading the deployment.

## Development

### Graph modules

Place Python modules in `GRAPHS_DIR`, using the deployment's graph volume or a derived image. The loader imports them when the service starts. A module must export its compiled LangGraph as `graph` to be registered. The optional string `name` defaults to the module's filename without `.py`; the optional `description` defaults to an empty string. Use distinct names: a later module with the same name replaces the earlier registration. See [graphs/echo.py](graphs/echo.py).

### Builds and tests

```bash
npm run build
npm test
```

`npm run build` builds the normal product image. `npm test` runs the documentation contract, runner ownership checks, headless image contract and E2E suite, in that order. [FEATURES.md](FEATURES.md) lists the API functions; [TESTS.md](TESTS.md) maps their checks. The E2E suite uses PostgreSQL and a local OpenAI-compatible endpoint. It covers authentication from the environment and a secret, operation without a key, persistence across an agent restart and refusal to start without a database.

### Test ownership

The E2E runner builds private application, graph-fixture and client images for its checkout and uses its own Compose project. A checkout lock covers the stack through cleanup. The state volume preserves test data across the application's restart within a run; final cleanup removes that test volume, the network and private image tags.

Before cleanup, the helper requires successful container discovery and both project-label and exact project-prefix discovery for volumes and networks. A foreign or missing owner label, mixed ownership or failed discovery preserves the resources and fails the run. Names that merely contain the project name are excluded from prefix results. A cleanup failure fails an otherwise successful run; a previous failure keeps its status.

The image contract separately builds the current Dockerfile under a private checkout tag and checks that image. Its cleanup is registered before the build and removes labelled probes by checked container IDs, including after interruption. A second INT or TERM during cleanup is ignored, so the removal ends and the lock is released only after it. The normal product build remains separate.

`npm run test:ownership` checks these runner paths with controlled Docker responses and rendered Compose configurations. It also checks failed JSON measurements and the user configuration: an explicit Compose `user:` takes precedence, and a helper without one needs a non-root user in its final Dockerfile stage. These controls complement the real image and API suites.

### Dependency audit

```bash
npm run test:audit
```

The audit checks `requirements.txt` and every Python package of the image built from this checkout with pip-audit in an unprivileged container, and keeps both JSON reports, their messages and exit statuses in `build/audit/`. It runs apart from `npm test` and needs `jq` on the host. A reported vulnerability or a package pip-audit skipped fails it.

### Publishing

The reusable workflow of [mwaeckerlin/scratch](https://github.com/mwaeckerlin/scratch#publishing-on-docker-hub) builds and publishes the image for `linux/amd64` and `linux/arm64`.

## Scope

This image provides a self-hosted runtime for the open-source LangGraph library. It needs no LangGraph platform registration or commercial runtime licence. Its API covers graph execution and thread persistence for local deployments, on-premises deployments, n8n and custom HTTP clients.

It does not implement the control-plane or tenancy APIs of `langchain/langgraph-api`, managed orchestration and queue policies, a full observability stack, hosted operations or managed deployment and version governance.

[LangGraph]: https://github.com/langchain-ai/langgraph "LangGraph on GitHub"
[LiteLLM]: https://github.com/BerriAI/litellm "LiteLLM on GitHub"
[mwaeckerlin/langgraph-agent]: https://hub.docker.com/r/mwaeckerlin/langgraph-agent "get the image from Docker Hub"
[mwaeckerlin/python]: https://hub.docker.com/r/mwaeckerlin/python "Python runtime image"
[mwaeckerlin/python-build]: https://hub.docker.com/r/mwaeckerlin/python-build "Python build image"
